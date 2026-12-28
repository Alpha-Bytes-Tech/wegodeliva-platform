<?php

namespace App\Http\Requests\Customer;

use App\Http\Requests\ApiRequest;

/** Accepts the pharmacy's price and chooses how to pay (spec 09 "Review and pay"). */
class ApprovePriceRequest extends ApiRequest
{
    /** @return array<string, mixed> */
    public function rules(): array
    {
        return ['payment_method' => ['required', 'in:paystack,flutterwave,wallet,pay_on_delivery']];
    }
}
