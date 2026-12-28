<?php

namespace App\Http\Requests\Vendor;

use App\Http\Requests\ApiRequest;

/**
 * The pharmacy's price for a prescription order (spec 10 "Pharmacy review"): each line is one
 * of the store's products or a named item, with the quantity and unit price it charges.
 */
class PrescriptionPriceRequest extends ApiRequest
{
    /** @return array<string, mixed> */
    public function rules(): array
    {
        $cfg = config('wegodeliva.orders');

        return [
            'items' => ['required', 'array', 'min:1', 'max:'.$cfg['max_lines']],
            'items.*.product_id' => ['nullable', 'uuid'],
            'items.*.name' => ['required_without:items.*.product_id', 'nullable', 'string', 'min:2', 'max:120'],
            'items.*.quantity' => ['required', 'integer', 'min:1', 'max:'.$cfg['max_quantity']],
            'items.*.unit_price_kobo' => ['required', 'integer', 'min:0', 'max:1000000000'],
            'note' => ['nullable', 'string', 'max:500'],
        ];
    }
}
