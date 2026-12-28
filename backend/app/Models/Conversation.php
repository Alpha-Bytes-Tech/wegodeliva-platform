<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Concerns\HasUuids;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Database\Eloquent\Relations\HasOne;
use Illuminate\Support\Carbon;

/**
 * A chat (spec 03 "Chat"). Order chats belong to an order; who may take part follows from the
 * order (its customer, the store's members, its rider), never from a list the client sends.
 * Nothing is mass-assignable.
 *
 * @property int $id
 * @property string $uuid
 * @property string $kind order_customer_vendor | order_customer_rider | support
 * @property int|null $order_id
 * @property int|null $user_id
 * @property int|null $rider_id
 * @property string $status open | closed
 * @property Carbon|null $closed_at
 * @property Carbon|null $last_message_at
 * @property Carbon $created_at
 * @property Carbon $updated_at
 * @property-read Order|null $order
 * @property-read User|null $user
 * @property-read Message|null $lastMessage
 */
class Conversation extends Model
{
    use HasUuids;

    public const VENDOR = 'order_customer_vendor';

    public const RIDER = 'order_customer_rider';

    public const SUPPORT = 'support';

    protected $guarded = ['*'];

    protected $hidden = ['id', 'order_id', 'user_id', 'rider_id'];

    /** @var array<string, mixed> */
    protected $attributes = ['status' => 'open'];

    /** @return list<string> */
    public function uniqueIds(): array
    {
        return ['uuid'];
    }

    public function getRouteKeyName(): string
    {
        return 'uuid';
    }

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['closed_at' => 'datetime', 'last_message_at' => 'datetime'];
    }

    /** @return BelongsTo<Order, $this> */
    public function order(): BelongsTo
    {
        return $this->belongsTo(Order::class);
    }

    /** @return BelongsTo<User, $this> */
    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class)->withTrashed();
    }

    /** @return BelongsTo<User, $this> */
    public function rider(): BelongsTo
    {
        return $this->belongsTo(User::class, 'rider_id')->withTrashed();
    }

    /** @return HasMany<ConversationParticipant, $this> */
    public function participants(): HasMany
    {
        return $this->hasMany(ConversationParticipant::class);
    }

    /** @return HasMany<Message, $this> */
    public function messages(): HasMany
    {
        return $this->hasMany(Message::class);
    }

    /** @return HasOne<Message, $this> */
    public function lastMessage(): HasOne
    {
        return $this->hasOne(Message::class)->latestOfMany();
    }

    public function topic(): string
    {
        return "conversation:{$this->uuid}";
    }
}
