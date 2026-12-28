<?php

namespace App\Services\Chat;

use App\Enums\ClientApp;
use App\Exceptions\ApiException;
use App\Models\Conversation;
use App\Models\ConversationParticipant;
use App\Models\Message;
use App\Models\Order;
use App\Models\User;
use App\Notifications\AppNotification;
use App\Services\Realtime\Realtime;
use App\Services\Storage\StorageSigner;
use Carbon\CarbonInterface;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\ModelNotFoundException;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/**
 * In-app chat (spec 03 "Chat", spec 09/10/11 "Chat", ADR 0004).
 *
 * Who takes part follows from the order, never from the client: the order's customer, the
 * members of its store, and the rider assigned to it; support chats are between one person and
 * WeGoDeliva's admins. Each request says which side it speaks for (the app it came from), so a
 * person who is both a customer and a store member sees each chat from the right side.
 *
 * Order chats stay open from the order being placed (the rider's from assignment) until 24 h
 * after the order ends, then turn read-only. Messages are stored here, then broadcast on the
 * chat's private Realtime channel and pushed to the other side.
 */
class Chat
{
    public const CUSTOMER = 'customer';

    public const VENDOR = 'vendor';

    public const RIDER = 'rider';

    public const SUPPORT = 'support';

    public function __construct(private readonly Realtime $realtime, private readonly StorageSigner $signer) {}

    /**
     * The chats one side of the conversation can see, newest activity first.
     *
     * @return Builder<Conversation>
     */
    public function visibleTo(User $user, string $as): Builder
    {
        $query = Conversation::query();

        return match ($as) {
            self::CUSTOMER => $query->where(fn (Builder $q) => $q
                ->where(fn (Builder $s) => $s->where('kind', Conversation::SUPPORT)->where('user_id', $user->id))
                ->orWhere(fn (Builder $o) => $o->whereIn('kind', [Conversation::VENDOR, Conversation::RIDER])
                    ->whereHas('order', fn (Builder $order) => $order->where('customer_id', $user->id)))),
            self::VENDOR => $query->where('kind', Conversation::VENDOR)
                ->whereHas('order', fn (Builder $order) => $order->whereIn('vendor_id', $user->vendors()->select('vendors.id'))),
            self::RIDER => $query->where('kind', Conversation::RIDER)->where('rider_id', $user->id),
            self::SUPPORT => $query->where('kind', Conversation::SUPPORT),
            default => $query->whereRaw('false'),
        };
    }

    /** The chat, if this side may see it; anyone else's answers 404 (spec 14 §14.1). */
    public function find(User $user, string $as, string $uuid): Conversation
    {
        return $this->visibleTo($user, $as)->where('uuid', $uuid)->first()
            ?? throw (new ModelNotFoundException)->setModel(Conversation::class);
    }

    /**
     * The chat about an order with the other side, opened on first use. Customers choose the
     * store or the rider; the store and the rider always chat with the customer.
     */
    public function openForOrder(User $user, string $as, string $orderCode, ?string $with): Conversation
    {
        $order = Order::query()->where('code', strtoupper($orderCode))->first();
        $kind = match (true) {
            $as === self::CUSTOMER && $with === self::VENDOR, $as === self::VENDOR => Conversation::VENDOR,
            $as === self::CUSTOMER && $with === self::RIDER, $as === self::RIDER => Conversation::RIDER,
            default => throw new ApiException('validation_failed', 400, ['with' => ['Choose the store or the rider.']]),
        };
        $mine = $order !== null && match ($as) {
            self::CUSTOMER => $order->customer_id === $user->id,
            self::VENDOR => $user->vendors()->whereKey($order->vendor_id)->exists(),
            self::RIDER => $order->rider_id === $user->id,
        };
        if (! $mine) {
            throw (new ModelNotFoundException)->setModel(Order::class);
        }
        if ($kind === Conversation::RIDER && $order->rider_id === null) {
            throw new ApiException('chat_no_rider', 409);
        }
        if ($this->orderChatEnded($order)) {
            throw new ApiException('chat_closed', 409);
        }

        return DB::transaction(function () use ($order, $kind) {
            Order::query()->whereKey($order->id)->lockForUpdate()->first();
            $existing = Conversation::query()->where('order_id', $order->id)->where('kind', $kind)
                ->when($kind === Conversation::RIDER, fn (Builder $q) => $q->where('rider_id', $order->rider_id))
                ->first();
            if ($existing !== null) {
                return $existing;
            }
            $conversation = new Conversation;
            $conversation->forceFill([
                'kind' => $kind,
                'order_id' => $order->id,
                'rider_id' => $kind === Conversation::RIDER ? $order->rider_id : null,
            ])->save();

            return $conversation->refresh();
        });
    }

    /** The person's open support chat, or a new one (one at a time). */
    public function openSupport(User $user): Conversation
    {
        return DB::transaction(function () use ($user) {
            User::query()->whereKey($user->id)->lockForUpdate()->first();
            $open = Conversation::query()->where('kind', Conversation::SUPPORT)->where('user_id', $user->id)
                ->where('status', 'open')->latest('id')->first();
            if ($open !== null) {
                return $open;
            }
            $conversation = new Conversation;
            $conversation->forceFill(['kind' => Conversation::SUPPORT, 'user_id' => $user->id])->save();

            return $conversation->refresh();
        });
    }

    /** Whether new messages can be sent: open, and for order chats within the time allowed. */
    public function canSend(Conversation $conversation): bool
    {
        if ($conversation->status !== 'open') {
            return false;
        }
        if ($conversation->kind === Conversation::SUPPORT) {
            return true;
        }
        $order = $conversation->order;
        if ($order === null || $this->orderChatEnded($order)) {
            return false;
        }

        // A rider who was taken off the order can no longer chat about it.
        return $conversation->kind !== Conversation::RIDER || $order->rider_id === $conversation->rider_id;
    }

    /** When the order's chats turn read-only: 24 h after it ended, if it has. */
    public function closesAt(Conversation $conversation): ?CarbonInterface
    {
        $order = $conversation->order;
        if ($order === null || ! $order->status->isFinal()) {
            return null;
        }

        return $this->endedAt($order)->addHours((int) config('wegodeliva.chat.close_after_hours'));
    }

    /**
     * Stores a message, then tells the other side: live on the chat's channel and by push.
     */
    public function send(Conversation $conversation, User $sender, string $as, ?string $body, ?string $attachmentPath): Message
    {
        if (! $this->canSend($conversation)) {
            throw new ApiException('chat_closed', 409);
        }
        $body = $body === null ? null : trim($body);
        if (($body === null || $body === '') && $attachmentPath === null) {
            throw new ApiException('validation_failed', 400, ['body' => ['Write a message or add a photo.']]);
        }

        $message = DB::transaction(function () use ($conversation, $sender, $as, $body, $attachmentPath) {
            $message = new Message;
            $message->forceFill([
                'conversation_id' => $conversation->id,
                'sender_user_id' => $sender->id,
                'sender_role' => $as,
                'body' => $body === '' ? null : $body,
                'attachment_path' => $attachmentPath,
                'flagged' => $body !== null && self::needsReview($body),
                'created_at' => now(),
            ])->save();
            $conversation->forceFill(['last_message_at' => $message->created_at])->save();
            $this->participant($conversation, $sender, $as)->forceFill(['last_read_at' => $message->created_at])->save();

            return $message;
        });
        $message->setRelation('sender', $sender);

        $this->realtime->broadcast($conversation->topic(), 'message', $this->present($message, $conversation));
        $this->notifyOthers($conversation, $message);

        return $message;
    }

    /** Marks everything up to now as read by this person and tells the other side. */
    public function markRead(Conversation $conversation, User $user, string $as): Carbon
    {
        $at = now();
        $this->participant($conversation, $user, $as)->forceFill(['last_read_at' => $at])->save();
        $this->realtime->broadcast($conversation->topic(), 'read', ['role' => $as, 'at' => $at->toIso8601String()]);

        return $at;
    }

    /** How many messages from the other side this person has not read. */
    public function unreadCount(Conversation $conversation, User $user, string $as): int
    {
        $readAt = $this->participantRow($conversation, $user)?->last_read_at;

        return $conversation->messages()->where('sender_role', '!=', $as)
            ->when($readAt, fn (Builder $q, Carbon $at) => $q->where('created_at', '>', $at->format('Y-m-d H:i:s.u')))
            ->count();
    }

    /** The latest time anyone on the other side read the chat (for "Seen"). */
    public function othersReadAt(Conversation $conversation, string $as): ?Carbon
    {
        $at = $conversation->participants()->where('role', '!=', $as)->max('last_read_at');

        return $at === null ? null : Carbon::parse($at);
    }

    /** The name the other side shows for this chat. */
    public function title(Conversation $conversation, string $as): string
    {
        $order = $conversation->order;

        return match (true) {
            $conversation->kind === Conversation::SUPPORT && $as === self::SUPPORT => $conversation->user->name ?? 'Customer',
            $conversation->kind === Conversation::SUPPORT => 'WeGoDeliva Support',
            $as !== self::CUSTOMER => self::firstName($order?->customer?->name) ?? 'Customer',
            $conversation->kind === Conversation::VENDOR => $order->vendor->name ?? 'Store',
            default => self::firstName($conversation->rider?->name) ?? 'Rider',
        };
    }

    /**
     * A message as the apps show it. `image_url` is a short-lived signed link.
     *
     * @return array<string, mixed>
     */
    public function present(Message $message, Conversation $conversation, ?string $imageUrl = null): array
    {
        $removed = $message->deleted_at !== null;

        return [
            'id' => $message->uuid,
            'conversation_id' => $conversation->uuid,
            'sender_role' => $message->sender_role,
            'sender_name' => $this->senderName($message, $conversation),
            'body' => $removed ? null : $message->body,
            'image_url' => $removed ? null : ($imageUrl ?? $this->signer->readUrl($message->attachment_path)),
            'removed' => $removed,
            'created_at' => $message->created_at->toIso8601String(),
        ];
    }

    /**
     * Signed links for the photos in a page of messages, by path.
     *
     * @param  Collection<int, Message>  $messages
     * @return array<string, string>
     */
    public function imageUrls(Collection $messages): array
    {
        return $this->signer->readUrls($messages->whereNull('deleted_at')->pluck('attachment_path')->filter()->values()->all());
    }

    private function senderName(Message $message, Conversation $conversation): string
    {
        return match ($message->sender_role) {
            self::SUPPORT => 'WeGoDeliva Support',
            self::VENDOR => $conversation->order->vendor->name ?? 'Store',
            default => self::firstName($message->sender->name ?? null) ?? ucfirst($message->sender_role),
        };
    }

    private function notifyOthers(Conversation $conversation, Message $message): void
    {
        $order = $conversation->order;
        $recipients = match (true) {
            $message->sender_role === self::CUSTOMER && $conversation->kind === Conversation::VENDOR => [ClientApp::Vendor, $order?->vendor?->members()->get() ?? collect()],
            $message->sender_role === self::CUSTOMER && $conversation->kind === Conversation::RIDER => [ClientApp::Rider, collect([$conversation->rider])->filter()],
            // Support sees new messages in the admin inbox.
            $message->sender_role === self::CUSTOMER => [null, collect()],
            $conversation->kind === Conversation::SUPPORT => [ClientApp::Customer, collect([$conversation->user])->filter()],
            default => [ClientApp::Customer, collect([$order?->customer])->filter()],
        };
        [$app, $users] = $recipients;
        if ($app === null) {
            return;
        }
        $key = $conversation->kind === Conversation::SUPPORT ? 'support_reply' : 'chat_message';
        $params = ['name' => $this->senderName($message, $conversation), 'code' => $order->code ?? ''];
        foreach ($users as $user) {
            if ($user instanceof User && $user->id !== $message->sender_user_id) {
                $user->notify(new AppNotification($app, "{$app->value}.{$key}", $params, ['conversation' => $conversation->uuid]));
            }
        }
    }

    private function participant(Conversation $conversation, User $user, string $as): ConversationParticipant
    {
        $row = $this->participantRow($conversation, $user);
        if ($row === null) {
            $row = new ConversationParticipant;
            $row->forceFill(['conversation_id' => $conversation->id, 'user_id' => $user->id, 'role' => $as]);
        }

        return $row;
    }

    private function participantRow(Conversation $conversation, User $user): ?ConversationParticipant
    {
        return ConversationParticipant::query()->where('conversation_id', $conversation->id)->where('user_id', $user->id)->first();
    }

    private function orderChatEnded(Order $order): bool
    {
        return $order->status->isFinal()
            && $this->endedAt($order)->addHours((int) config('wegodeliva.chat.close_after_hours'))->isPast();
    }

    private function endedAt(Order $order): CarbonInterface
    {
        return ($order->completed_at ?? $order->delivered_at ?? $order->cancelled_at ?? $order->updated_at)->copy();
    }

    /** Phone numbers and links are allowed but listed for moderation (spec 03). */
    public static function needsReview(string $body): bool
    {
        return (bool) preg_match('#(https?://|www\.)|(\+?\d[\d\s\-]{8,}\d)#i', $body);
    }

    private static function firstName(?string $name): ?string
    {
        $first = $name === null ? '' : Str::before(trim($name), ' ');

        return $first === '' ? null : $first;
    }
}
