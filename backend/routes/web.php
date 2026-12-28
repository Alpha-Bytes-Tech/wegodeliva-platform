<?php

use App\Http\Controllers\PaymentReturnController;
use Illuminate\Support\Facades\Route;

// API-only service: the root just identifies itself.
Route::get('/', fn () => response()->json(['name' => 'WeGoDeliva API', 'docs' => '/api/v1']));

// Where a payment gateway sends the customer after checkout, until App Links on wegodeliva.com
// do that job: a page whose button reopens the app on the payment (spec 06 §6.2).
Route::get('/payment/return', PaymentReturnController::class)->name('payment.return');
