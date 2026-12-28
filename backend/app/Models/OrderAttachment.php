<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** A file kept with an order: a prescription, a proof-of-delivery photo (spec 03 `order_attachments`). */
class OrderAttachment extends Model
{
    public const PRESCRIPTION = 'prescription';

    public const UPDATED_AT = null;

    protected $guarded = ['*'];

    protected $hidden = ['file_path'];

    /** @return BelongsTo<Order, $this> */
    public function order(): BelongsTo
    {
        return $this->belongsTo(Order::class);
    }
}
