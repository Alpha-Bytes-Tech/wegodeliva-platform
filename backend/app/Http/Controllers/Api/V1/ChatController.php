<?php

namespace App\Http\Controllers\Api\V1;

use App\Http\Controllers\Controller;
use App\Models\Conversation;
use App\Models\Message;
use App\Models\User;
use App\Services\Chat\Chat;
use App\Services\Realtime\Realtime;
use App\Support\UploadPaths;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Gate;

/**
 * Chat for every app (spec 14 "Chat"). Each route says which side it speaks for in its
 * `chat_as` default: customer (/me), vendor (/vendor), rider (/rider) or support (/admin).
 */
class ChatController extends Controller
{
    public function __construct(private readonly Chat $chat) {}

    public function index(Request $request): JsonResponse
    {
        [$user, $as] = $this->side($request);
        $filters = $request->validate(['status' => ['nullable', 'in:open,closed']]);
        $page = $this->chat->visibleTo($user, $as)
            ->when($filters['status'] ?? null, fn ($q, string $s) => $q->where('status', $s))
            ->with('order.vendor', 'order.customer', 'rider', 'user', 'lastMessage.sender')
            ->orderByDesc('updated_at')->orderByDesc('id')
            ->cursorPaginate(20);

        return response()->json([
            'data' => $page->getCollection()->map(fn (Conversation $c) => $this->conversation($c, $user, $as))->values(),
            'meta' => ['next_cursor' => $page->nextCursor()?->encode()],
        ]);
    }

    public function openForOrder(Request $request): JsonResponse
    {
        [$user, $as] = $this->side($request);
        $data = $request->validate([
            'order_code' => ['required', 'string', 'max:12'],
            'with' => ['nullable', 'in:vendor,rider'],
        ]);
        $conversation = $this->chat->openForOrder($user, $as, $data['order_code'], $data['with'] ?? null);

        return response()->json(['data' => $this->conversation($conversation, $user, $as)]);
    }

    public function openSupport(Request $request): JsonResponse
    {
        [$user, $as] = $this->side($request);
        $conversation = $this->chat->openSupport($user);

        return response()->json(['data' => $this->conversation($conversation, $user, $as)]);
    }

    public function show(Request $request, string $conversation): JsonResponse
    {
        [$user, $as] = $this->side($request);

        return response()->json(['data' => $this->conversation($this->chat->find($user, $as, $conversation), $user, $as)]);
    }

    /** Newest first, 30 at a time; `before` is the id of the oldest message already shown. */
    public function messages(Request $request, string $conversation): JsonResponse
    {
        [$user, $as] = $this->side($request);
        $chat = $this->chat->find($user, $as, $conversation);
        $before = $request->validate(['before' => ['nullable', 'uuid']])['before'] ?? null;
        $size = (int) config('wegodeliva.chat.page_size');

        $messages = $chat->messages()->withTrashed()->with('sender')
            ->when($before, function ($q, string $uuid) use ($chat) {
                $id = $chat->messages()->withTrashed()->where('uuid', $uuid)->value('id');
                $q->where('id', '<', $id ?? 0);
            })
            ->orderByDesc('id')->limit($size + 1)->get();
        $more = $messages->count() > $size;
        $messages = $messages->take($size);
        $urls = $this->chat->imageUrls($messages);

        return response()->json([
            'data' => $messages->map(fn (Message $m) => $this->chat->present(
                $m, $chat, $m->attachment_path === null ? null : ($urls[$m->attachment_path] ?? null),
            ))->values(),
            'meta' => ['has_more' => $more, 'others_read_at' => $this->chat->othersReadAt($chat, $as)?->toIso8601String()],
        ]);
    }

    public function send(Request $request, string $conversation): JsonResponse
    {
        [$user, $as] = $this->side($request);
        $chat = $this->chat->find($user, $as, $conversation);
        $data = $request->validate([
            'body' => ['nullable', 'string', 'max:'.config('wegodeliva.chat.max_length')],
            'attachment_path' => ['nullable', 'string', 'max:255', 'regex:'.UploadPaths::rule('chat_photo', $user)],
        ]);
        $message = $this->chat->send($chat, $user, $as, $data['body'] ?? null, $data['attachment_path'] ?? null);

        return response()->json(['data' => $this->chat->present($message, $chat)], 201);
    }

    public function read(Request $request, string $conversation): JsonResponse
    {
        [$user, $as] = $this->side($request);
        $at = $this->chat->markRead($this->chat->find($user, $as, $conversation), $user, $as);

        return response()->json(['data' => ['read_at' => $at->toIso8601String()]]);
    }

    /** A short-lived pass to listen to this chat live. */
    public function live(Request $request, string $conversation, Realtime $realtime): JsonResponse
    {
        [$user, $as] = $this->side($request);
        $chat = $this->chat->find($user, $as, $conversation);

        return response()->json(['data' => $realtime->access($user, [$chat->topic()])]);
    }

    /** Support closes or reopens a support chat (admin only). */
    public function setStatus(Request $request, string $conversation): JsonResponse
    {
        [$user, $as] = $this->side($request);
        $chat = $this->chat->find($user, $as, $conversation);
        $status = $request->validate(['status' => ['required', 'in:open,closed']])['status'];
        $chat->forceFill(['status' => $status, 'closed_at' => $status === 'closed' ? now() : null])->save();

        return response()->json(['data' => $this->conversation($chat, $user, $as)]);
    }

    /** @return array<string, mixed> */
    private function conversation(Conversation $c, User $user, string $as): array
    {
        $c->loadMissing('order.vendor', 'order.customer', 'rider', 'user', 'lastMessage.sender');
        $last = $c->lastMessage;
        $canSend = $this->chat->canSend($c);

        return [
            'id' => $c->uuid,
            'kind' => $c->kind,
            'title' => $this->chat->title($c, $as),
            'status' => $canSend ? 'open' : 'closed',
            'can_send' => $canSend,
            'closes_at' => $this->chat->closesAt($c)?->toIso8601String(),
            'order' => $c->order === null ? null : ['code' => $c->order->code, 'type' => $c->order->type],
            'last_message' => $last === null ? null : [
                'body' => $last->deleted_at === null ? $last->body : null,
                'has_image' => $last->deleted_at === null && $last->attachment_path !== null,
                'sender_role' => $last->sender_role,
                'created_at' => $last->created_at->toIso8601String(),
            ],
            'unread_count' => $this->chat->unreadCount($c, $user, $as),
            'others_read_at' => $this->chat->othersReadAt($c, $as)?->toIso8601String(),
            'created_at' => $c->created_at->toIso8601String(),
        ];
    }

    /** @return array{0: User, 1: string} */
    private function side(Request $request): array
    {
        /** @var User $user */
        $user = $request->user();
        $as = (string) $request->route('chat_as');
        if ($as === Chat::SUPPORT) {
            Gate::authorize('manage-orders');
        }

        return [$user, $as];
    }
}
