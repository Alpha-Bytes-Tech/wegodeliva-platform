<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Support\Carbon;

/**
 * One person's place in a chat and how far they have read. Nothing is mass-assignable.
 *
 * @property int $id
 * @property int $conversation_id
 * @property int $user_id
 * @property string $role customer | vendor | rider | support
 * @property Carbon|null $last_read_at
 * @property-read User $user
 */
class ConversationParticipant extends Model
{
    protected $guarded = ['*'];

    /** Read times and send times keep microseconds, so their order is exact. */
    protected $dateFormat = 'Y-m-d H:i:s.u';

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['last_read_at' => 'datetime'];
    }

    /** @return BelongsTo<User, $this> */
    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class)->withTrashed();
    }

    /** @return BelongsTo<Conversation, $this> */
    public function conversation(): BelongsTo
    {
        return $this->belongsTo(Conversation::class);
    }
}
