<?php

namespace App\Http\Controllers;

use Illuminate\Http\Request;
use Illuminate\Http\Response;

/**
 * The page a payment gateway returns the customer to. It holds no order data: the app checks
 * the payment with the server itself once it is open again (spec 06 §6.2).
 */
class PaymentReturnController extends Controller
{
    private const SCHEME = 'wegodeliva';

    private const PATH = 'app/payment/return';

    public function __invoke(Request $request): Response
    {
        $android = str_contains((string) $request->userAgent(), 'Android');
        $package = (string) config('wegodeliva.payments.return_app_package');

        $link = $android
            ? 'intent://'.self::PATH.'#Intent;scheme='.self::SCHEME.';package='.$package.';end'
            : self::SCHEME.'://'.self::PATH;

        return response()
            ->view('payment-return', ['link' => $link, 'android' => $android])
            ->header('Cache-Control', 'no-store')
            ->header('X-Robots-Tag', 'noindex')
            ->header('Referrer-Policy', 'no-referrer');
    }
}
