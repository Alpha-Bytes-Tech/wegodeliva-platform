<?php

namespace App\Http\Requests\Customer;

use App\Models\User;
use App\Support\UploadPaths;

/**
 * Sends prescription photos or PDFs to a pharmacy (spec 09 "Pharmacy prescription upload").
 * Items from the store are optional: the pharmacy confirms what the prescription needs.
 * Needs an Idempotency-Key header.
 */
class PrescriptionRequest extends PlaceOrderRequest
{
    /** @return array<string, mixed> */
    public function rules(): array
    {
        $cfg = config('wegodeliva.orders');
        /** @var User $user */
        $user = $this->user();

        return [
            'vendor_id' => ['required', 'uuid'],
            'attachment_paths' => ['required', 'array', 'min:1', 'max:'.config('wegodeliva.prescriptions.max_files')],
            'attachment_paths.*' => ['required', 'string', 'distinct', 'regex:'.UploadPaths::rule('prescription', $user)],
            'items' => ['sometimes', 'array', 'max:'.$cfg['max_lines']],
            'items.*.product_id' => ['required', 'uuid'],
            'items.*.quantity' => ['required', 'integer', 'min:1', 'max:'.$cfg['max_quantity']],
            'items.*.option_ids' => ['sometimes', 'array', 'max:30'],
            'items.*.option_ids.*' => ['uuid'],
            'fulfilment' => ['required', 'in:delivery,pickup'],
            'address_id' => ['required_if:fulfilment,delivery', 'nullable', 'uuid'],
            'note' => ['nullable', 'string', 'max:500'],
        ];
    }
}
