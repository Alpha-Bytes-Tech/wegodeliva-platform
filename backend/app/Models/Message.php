<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Concerns\HasUuids;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\SoftDeletes;
use Illuminate\Support\Carbon;

/**
 * One chat message: text, a photo, or both. A removed message (moderation) keeps its place
 * but not its content. Nothing is mass-assignable.
 *
 * @property int $id
 * @property string $uuid
 * @property int $conversation_id
 * @property int $sender_user_id
 * @property string $sender_role customer | vendor | rider | support
 * @property string|null $body
 * @property string|null $attachment_path
 * @property bool $flagged
 * @property Carbon $created_at
 * @property Carbon|null $deleted_at
 * @property-read User $sender
 */
class Message extends Model
{
    use HasUuids, SoftDeletes;

    public const UPDATED_AT = null;

    protected $guarded = ['*'];

    /** Read times and send times keep microseconds, so their order is exact. */
    protected $dateFormat = 'Y-m-d H:i:s.u';

    protected $hidden = ['id', 'conversation_id', 'sender_user_id', 'attachment_path', 'flagged'];

    /** @var array<string, mixed> */
    protected $attributes = ['flagged' => false];

    /** @return list<string> */
    public function uniqueIds(): array
    {
        return ['uuid'];
    }

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['flagged' => 'boolean'];
    }

    /** @return BelongsTo<User, $this> */
    public function sender(): BelongsTo
    {
        return $this->belongsTo(User::class, 'sender_user_id')->withTrashed();
    }

    /** @return BelongsTo<Conversation, $this> */
    public function conversation(): BelongsTo
    {
        return $this->belongsTo(Conversation::class);
    }
}
