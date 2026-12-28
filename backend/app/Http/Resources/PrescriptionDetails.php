<?php

namespace App\Http\Resources;

use App\Enums\OrderStatus;
use App\Models\Order;
use App\Models\OrderAttachment;
use App\Services\Orders\PaymentOptions;
use App\Services\Storage\StorageSigner;

/**
 * The prescription part of a pharmacy order: the files (short-lived links), the pharmacy's note
 * and the deadlines. For the customer it also says whether the price waits for their approval
 * and which payment methods they can choose (spec 09 "Review and pay").
 */
final class PrescriptionDetails
{
    /** @return array<string, mixed>|null */
    public static function for(Order $order, bool $forCustomer): ?array
    {
        if (! $order->relationLoaded('attachments')) {
            return null;
        }
        $files = $order->attachments->where('kind', OrderAttachment::PRESCRIPTION)->values();
        if ($files->isEmpty()) {
            return null;
        }

        $urls = app(StorageSigner::class)->readUrls($files->pluck('file_path')->all());
        $cfg = config('wegodeliva.prescriptions');
        $needsApproval = $order->awaitsPriceApproval();

        return [
            'files' => $files->map(fn (OrderAttachment $f) => [
                'url' => $urls[$f->file_path] ?? null,
                'type' => str_ends_with($f->file_path, '.pdf') ? 'pdf' : 'image',
            ])->all(),
            'priced' => $order->reviewed_at !== null,
            'priced_at' => $order->reviewed_at?->toIso8601String(),
            'pharmacy_note' => $order->pharmacy_note,
            'review_by' => $order->status === OrderStatus::AwaitingReview
                ? $order->created_at->copy()->addMinutes((int) $cfg['review_timeout_minutes'])->toIso8601String() : null,
            'needs_approval' => $needsApproval,
            'approve_by' => $needsApproval
                ? $order->reviewed_at?->copy()->addMinutes((int) $cfg['approve_window_minutes'])->toIso8601String() : null,
            'payment_options' => $forCustomer && $needsApproval
                ? app(PaymentOptions::class)->for($order->customer, $order->total_kobo) : null,
        ];
    }
}
