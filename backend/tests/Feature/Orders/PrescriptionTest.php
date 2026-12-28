<?php

use App\Enums\ClientApp;
use App\Enums\OpenState;
use App\Enums\OrderStatus;
use App\Enums\PaymentStatus;
use App\Enums\RoleName;
use App\Enums\VatTreatment;
use App\Enums\WalletKind;
use App\Models\Fee;
use App\Models\Order;
use App\Models\Payment;
use App\Models\Vendor;
use App\Notifications\AppNotification;
use App\Services\Ledger\WalletLedger;
use App\Services\Payments\Gateways\PaystackClient;
use App\Support\UploadPaths;
use Database\Seeders\CitySeeder;
use Database\Seeders\VendorTypeSeeder;
use Illuminate\Support\Facades\Notification;
use Illuminate\Testing\TestResponse;
use Tests\Support\Checkout;
use Tests\Support\FakeGateway;

beforeEach(function () {
    $this->seed([VendorTypeSeeder::class, CitySeeder::class]);
    config(['wegodeliva.payments.paystack' => true]);
    $this->gateway = new FakeGateway;
    app()->instance(PaystackClient::class, $this->gateway);
    $this->customer = makeUser();
    $this->token = Checkout::token($this->customer);
    $this->address = Checkout::address($this->customer);
    $this->pharmacy = Vendor::factory()->ofType('pharmacy')->create([
        'name' => 'HealthPlus',
        'delivery_fee_mode' => 'flat',
        'delivery_fee_kobo' => 50000,
        'accepts_pickup' => true,
    ]);
    $this->staff = makeUser(RoleName::VendorStaff);
    $this->pharmacy->members()->attach($this->staff->id, ['role' => 'staff']);
    $this->staffToken = tokenFor($this->staff, ClientApp::Vendor);
    $this->antibiotic = Checkout::product($this->pharmacy, ['name' => 'Amoxicillin 500mg', 'price_kobo' => 250000, 'requires_prescription' => true, 'stock_qty' => 5, 'vat_treatment' => VatTreatment::Exempt]);
    $this->plaster = Checkout::product($this->pharmacy, ['name' => 'Plasters', 'price_kobo' => 50000, 'stock_qty' => null, 'vat_treatment' => VatTreatment::Standard]);
});

function rxFile(string $type = 'image/jpeg'): string
{
    return UploadPaths::make('prescription', test()->customer, $type);
}

/** @param array<string, mixed> $extra */
function rxSubmit(array $extra = [], string $key = 'rx-1'): TestResponse
{
    $t = test();
    app('auth')->forgetGuards();

    return $t->withToken($t->token)->withHeader('Idempotency-Key', $key)->postJson('/api/v1/me/prescriptions', array_merge([
        'vendor_id' => $t->pharmacy->uuid,
        'attachment_paths' => [rxFile(), rxFile('application/pdf')],
        'items' => [['product_id' => $t->antibiotic->uuid, 'quantity' => 1]],
        'fulfilment' => 'delivery',
        'address_id' => $t->address->uuid,
        'note' => 'Doctor said twice a day',
    ], $extra));
}

function rxStaff(string $method, string $code, string $action = '', array $body = []): TestResponse
{
    $t = test();
    app('auth')->forgetGuards();
    $url = "/api/v1/vendor/stores/{$t->pharmacy->uuid}/orders/{$code}".($action === '' ? '' : "/{$action}");

    return $t->withToken($t->staffToken)->json($method, $url, $body);
}

/** The pharmacy's price: 2 × ₦2,500 antibiotic and a named ₦1,200 syrup. */
function rxPrice(string $code): TestResponse
{
    return rxStaff('POST', $code, 'price', [
        'items' => [
            ['product_id' => test()->antibiotic->uuid, 'quantity' => 2, 'unit_price_kobo' => 250000],
            ['name' => 'Cough syrup 100ml', 'quantity' => 1, 'unit_price_kobo' => 120000],
        ],
        'note' => 'Swapped the brand for a cheaper one.',
    ]);
}

function rxCustomer(string $method, string $url, array $body = []): TestResponse
{
    $t = test();
    app('auth')->forgetGuards();

    return $t->withToken($t->token)->json($method, $url, $body);
}

it('sends a prescription, lets the pharmacy price it and the customer approve and pay on delivery', function () {
    Notification::fake();

    $sent = rxSubmit()->assertCreated()
        ->assertJsonPath('data.status', 'awaiting_review')
        ->assertJsonPath('data.payment_method', null)
        ->assertJsonPath('data.type', 'pharmacy')
        ->assertJsonPath('data.handover_code', null)
        ->assertJsonPath('data.subtotal.amount_kobo', 0)
        ->assertJsonPath('data.delivery_fee.amount_kobo', 50000)
        ->assertJsonPath('data.items.0.name', 'Amoxicillin 500mg')
        ->assertJsonPath('data.prescription.priced', false)
        ->assertJsonPath('data.prescription.needs_approval', false)
        ->assertJsonPath('data.prescription.files.1.type', 'pdf')
        ->assertJsonPath('data.can_cancel', true);
    $code = $sent->json('data.code');
    expect($sent->json('data.prescription.files'))->toHaveCount(2)
        ->and($sent->json('data.prescription.review_by'))->not->toBeNull()
        ->and($this->antibiotic->fresh()->stock_qty)->toBe(5);
    Notification::assertSentTo($this->customer, AppNotification::class, fn (AppNotification $n) => $n->key === 'customer.prescription_sent');
    Notification::assertSentTo($this->staff, AppNotification::class, fn (AppNotification $n) => $n->key === 'vendor.prescription_received');

    // The pharmacy sees it in its review tab, with the files.
    app('auth')->forgetGuards();
    $this->withToken($this->staffToken)->getJson("/api/v1/vendor/stores/{$this->pharmacy->uuid}/orders?tab=review")
        ->assertOk()->assertJsonPath('data.0.code', $code);
    rxStaff('GET', $code)->assertOk()
        ->assertJsonPath('data.status', 'awaiting_review')
        ->assertJsonPath('data.note', 'Doctor said twice a day')
        ->assertJsonPath('data.prescription.files.0.type', 'image');

    // It prices it: lines, VAT, delivery fee.
    rxPrice($code)->assertOk()
        ->assertJsonPath('data.status', 'awaiting_payment')
        ->assertJsonPath('data.subtotal.amount_kobo', 620000)
        ->assertJsonPath('data.total.amount_kobo', 670000)
        ->assertJsonPath('data.items.1.name', 'Cough syrup 100ml')
        ->assertJsonPath('data.prescription.pharmacy_note', 'Swapped the brand for a cheaper one.');
    Notification::assertSentTo($this->customer, AppNotification::class, fn (AppNotification $n) => $n->key === 'customer.prescription_priced' && $n->params['total'] === '₦6,700.00');
    $order = Order::query()->sole();
    expect($order->items()->pluck('vat_treatment')->map->value->all())->toBe(['exempt', 'exempt'])
        ->and($order->tax_kobo)->toBe(0);

    // The customer reviews it, then approves with pay on delivery.
    rxCustomer('GET', "/api/v1/me/orders/{$code}")->assertOk()
        ->assertJsonPath('data.prescription.needs_approval', true)
        ->assertJsonPath('data.prescription.payment_options.pay_on_delivery', null)
        ->assertJsonPath('data.prescription.payment_options.wallet', 'insufficient_balance')
        ->assertJsonPath('data.handover_code', null);

    rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'pay_on_delivery'])->assertOk()
        ->assertJsonPath('data.status', 'placed')
        ->assertJsonPath('data.payment_method', 'pay_on_delivery')
        ->assertJsonPath('data.prescription.needs_approval', false);
    expect($this->antibiotic->fresh()->stock_qty)->toBe(3)
        ->and($order->fresh()->placed_at)->not->toBeNull();
    Notification::assertSentTo($this->staff, AppNotification::class, fn (AppNotification $n) => $n->key === 'vendor.new_order');

    // Approved once; it cannot be approved again.
    expectApiError(rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'pay_on_delivery']), 409, 'order_status_conflict');
});

it('approves with the wallet, which pays at once, only when the balance covers it', function () {
    $code = rxSubmit()->json('data.code');
    rxPrice($code)->assertOk();

    $error = expectApiError(rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'wallet']), 422, 'payment_method_unavailable');
    expect($error['meta']['reason'])->toBe('insufficient_balance');

    app(WalletLedger::class)->credit($this->customer, 1_000_000, WalletKind::TopUp, 'top-rx');
    rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'wallet'])->assertOk()
        ->assertJsonPath('data.status', 'placed')
        ->assertJsonPath('data.payment_status', 'paid');
    expect(app(WalletLedger::class)->wallet($this->customer)->balance_kobo)->toBe(1_000_000 - 670000);
});

it('approves with a gateway, then pays the priced amount', function () {
    $code = rxSubmit()->json('data.code');

    // Nothing to pay or approve before the pharmacy prices it.
    expectApiError(rxCustomer('POST', "/api/v1/me/orders/{$code}/pay"), 409, 'order_not_payable');
    expectApiError(rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'paystack']), 409, 'order_status_conflict');

    rxPrice($code)->assertOk();
    expectApiError(rxCustomer('POST', "/api/v1/me/orders/{$code}/pay"), 409, 'order_not_payable');

    rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'paystack'])->assertOk()
        ->assertJsonPath('data.status', 'awaiting_payment')
        ->assertJsonPath('data.payment_method', 'paystack');
    // Asking again with the same gateway is harmless; switching is not allowed.
    rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'paystack'])->assertOk();
    expectApiError(rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'pay_on_delivery']), 409, 'order_status_conflict');

    $reference = rxCustomer('POST', "/api/v1/me/orders/{$code}/pay")->assertCreated()
        ->assertJsonPath('data.amount.amount_kobo', 670000)->json('data.reference');
    $payment = Payment::query()->where('reference', $reference)->sole();
    $this->gateway->pays($payment);
    rxCustomer('POST', "/api/v1/me/payments/{$reference}/verify")->assertOk()
        ->assertJsonPath('data.order.status', 'placed')
        ->assertJsonPath('data.order.payment_status', 'paid');
    expect($this->antibiotic->fresh()->stock_qty)->toBe(3);
});

it('checks the request: a pharmacy, open, the customer’s own files, within the limits', function () {
    $shop = Checkout::vendor();
    expectApiError(rxSubmit(['vendor_id' => $shop->uuid], 'rx-a'), 422, 'not_a_pharmacy');

    $error = expectApiError(rxSubmit(['attachment_paths' => []], 'rx-b'), 400, 'validation_failed');
    expect($error['fields'])->toHaveKey('attachment_paths');

    $stranger = makeUser();
    $theirs = UploadPaths::make('prescription', $stranger, 'image/jpeg');
    $error = expectApiError(rxSubmit(['attachment_paths' => [$theirs]], 'rx-c'), 400, 'validation_failed');
    expect($error['fields'])->toHaveKey('attachment_paths.0');

    $error = expectApiError(rxSubmit(['attachment_paths' => [rxFile(), rxFile(), rxFile(), rxFile()]], 'rx-d'), 400, 'validation_failed');
    expect($error['fields'])->toHaveKey('attachment_paths');

    // Items are optional; a pickup needs no address.
    rxSubmit(['items' => [], 'fulfilment' => 'pickup', 'address_id' => null], 'rx-e')->assertCreated()
        ->assertJsonPath('data.items', [])
        ->assertJsonPath('data.delivery_fee.amount_kobo', 0);

    // The same request again returns the same order.
    $first = rxSubmit([], 'rx-f')->assertCreated()->json('data.code');
    expect(rxSubmit([], 'rx-f')->assertOk()->json('data.code'))->toBe($first);

    $this->pharmacy->forceFill(['manual_state' => OpenState::Closed])->save();
    expectApiError(rxSubmit([], 'rx-g'), 422, 'vendor_closed');

    config(['wegodeliva.prescriptions.enabled' => false]);
    expectApiError(rxSubmit([], 'rx-h'), 403, 'prescriptions_disabled');

    // A normal checkout still refuses prescription-only items.
    $this->pharmacy->forceFill(['manual_state' => null])->save();
    app('auth')->forgetGuards();
    expectApiError(Checkout::quote($this->token, Checkout::cart($this->pharmacy, [[$this->antibiotic]], $this->address)), 422, 'prescription_required');
});

it('lets only the pharmacy price it, once, with its own products or named items', function () {
    $code = rxSubmit()->json('data.code');
    $other = Checkout::product(Checkout::vendor(), ['name' => 'Not ours']);

    $error = expectApiError(rxStaff('POST', $code, 'price', ['items' => [['product_id' => $other->uuid, 'quantity' => 1, 'unit_price_kobo' => 100]]]), 400, 'validation_failed');
    expect($error['fields'])->toHaveKey('items.0.product_id');
    $error = expectApiError(rxStaff('POST', $code, 'price', ['items' => [['quantity' => 1, 'unit_price_kobo' => 100]]]), 400, 'validation_failed');
    expect($error['fields'])->toHaveKey('items.0.name');

    // Products follow their own VAT treatment; named items are exempt.
    $this->pharmacy->forceFill(['vat_registered' => true])->save();
    rxStaff('POST', $code, 'price', ['items' => [
        ['product_id' => $this->plaster->uuid, 'quantity' => 1, 'unit_price_kobo' => 100000],
        ['name' => 'Paracetamol', 'quantity' => 1, 'unit_price_kobo' => 50000],
    ]])->assertOk()->assertJsonPath('data.items.0.unit_price.amount_kobo', 100000);
    expect(Order::query()->sole()->tax_kobo)->toBeGreaterThan(0)
        ->and(Order::query()->sole()->items()->pluck('vat_treatment')->map->value->all())->toBe(['standard', 'exempt']);

    expectApiError(rxPrice($code), 409, 'order_status_conflict');

    // Another store cannot see it.
    $outsider = makeUser(RoleName::VendorOwner);
    $theirStore = Vendor::factory()->ofType('pharmacy')->create();
    $theirStore->members()->attach($outsider->id, ['role' => 'owner']);
    app('auth')->forgetGuards();
    $this->withToken(tokenFor($outsider, ClientApp::Vendor))->getJson("/api/v1/vendor/stores/{$theirStore->uuid}/orders/{$code}")->assertNotFound();
});

it('lets either side decline: the customer cancels the price, the pharmacy rejects the prescription', function () {
    Notification::fake();
    $code = rxSubmit()->json('data.code');
    rxPrice($code)->assertOk();
    rxCustomer('POST', "/api/v1/me/orders/{$code}/cancel", ['reason' => 'Too expensive'])->assertOk()->assertJsonPath('data.status', 'cancelled');
    Notification::assertSentTo($this->staff, AppNotification::class, fn (AppNotification $n) => $n->key === 'vendor.order_cancelled');

    $second = rxSubmit([], 'rx-2')->json('data.code');
    rxStaff('POST', $second, 'reject', ['reason' => 'The prescription is unreadable'])->assertOk()->assertJsonPath('data.status', 'cancelled');
    Notification::assertSentTo($this->customer, AppNotification::class, fn (AppNotification $n) => $n->key === 'customer.order_cancelled' && $n->params['reason'] === 'The prescription is unreadable');
    expect($this->antibiotic->fresh()->stock_qty)->toBe(5);
});

it('cancels prescriptions not reviewed in time, and prices not approved in time', function () {
    $unreviewed = rxSubmit([], 'rx-1')->json('data.code');
    $priced = rxSubmit([], 'rx-2')->json('data.code');
    rxPrice($priced)->assertOk();
    $fresh = rxSubmit([], 'rx-3')->json('data.code');
    rxPrice($fresh)->assertOk();

    // Older than the 15-minute payment timeout but inside both prescription windows: kept.
    Order::query()->update(['created_at' => now()->subMinutes(30)]);
    $this->artisan('payments:expire')->assertSuccessful();
    $this->artisan('orders:monitor')->assertSuccessful();
    expect(Order::query()->where('status', OrderStatus::Cancelled->value)->count())->toBe(0);

    Order::query()->where('code', $unreviewed)->update(['created_at' => now()->subMinutes(61)]);
    Order::query()->where('code', $priced)->update(['reviewed_at' => now()->subMinutes(61)]);
    expectApiError(rxCustomer('POST', "/api/v1/me/orders/{$priced}/approve-price", ['payment_method' => 'pay_on_delivery']), 409, 'price_expired');

    $this->artisan('orders:monitor')->expectsOutputToContain('unreviewed prescriptions 1')->assertSuccessful();
    $this->artisan('payments:expire')->assertSuccessful();

    expect(Order::query()->where('code', $unreviewed)->sole())
        ->status->toBe(OrderStatus::Cancelled)
        ->cancel_reason->toBe('The pharmacy did not review the prescription in time')
        ->and(Order::query()->where('code', $priced)->sole())
        ->status->toBe(OrderStatus::Cancelled)
        ->cancel_reason->toBe('The price was not approved in time')
        ->payment_status->toBe(PaymentStatus::Failed)
        ->and(Order::query()->where('code', $fresh)->sole()->status)->toBe(OrderStatus::AwaitingPayment);
});

it('refuses the approval when the priced stock has run out, keeping the order for another try', function () {
    $code = rxSubmit()->json('data.code');
    rxPrice($code)->assertOk();
    $this->antibiotic->forceFill(['stock_qty' => 1])->save();

    expectApiError(rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'pay_on_delivery']), 422, 'out_of_stock');
    expect(Order::query()->sole())
        ->status->toBe(OrderStatus::AwaitingPayment)
        ->payment_method->toBeNull()
        ->and($this->antibiotic->fresh()->stock_qty)->toBe(1);
});

it('refuses customers who must verify first, an unknown store, and prices over the order limit', function () {
    expectApiError(rxSubmit(['vendor_id' => '00000000-0000-0000-0000-000000000000'], 'rx-x'), 422, 'vendor_unavailable');

    $this->customer->forceFill(['email_verified_at' => null])->save();
    expectApiError(rxSubmit([], 'rx-y'), 403, 'email_not_verified');
    $this->customer->forceFill(['email_verified_at' => now(), 'phone_confirmation_required' => true])->save();
    expectApiError(rxSubmit([], 'rx-z'), 403, 'phone_confirmation_required');

    $this->customer->forceFill(['phone_confirmation_required' => false])->save();
    $code = rxSubmit()->json('data.code');
    config(['wegodeliva.orders.max_subtotal_kobo' => 100000]);
    expectApiError(rxPrice($code), 422, 'above_maximum_order');
    expect(Order::query()->sole()->status)->toBe(OrderStatus::AwaitingReview);

    config(['wegodeliva.orders.max_subtotal_kobo' => null]);
    rxPrice($code)->assertOk();
    $this->customer->forceFill(['phone_confirmation_required' => true])->save();
    expectApiError(rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'pay_on_delivery']), 403, 'phone_confirmation_required');
    $this->customer->forceFill(['phone_confirmation_required' => false])->save();
    app(WalletLedger::class)->adjust($this->customer, $this->customer, -100, 'Debt', 'rx-debt');
    expectApiError(rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'pay_on_delivery']), 422, 'wallet_negative');
});

it('adds the store’s fees to the price, and leaves untracked stock alone on approval', function () {
    $fee = Fee::query()->create(['name' => 'Packaging', 'type' => 'fixed', 'value' => 10000, 'beneficiary' => 'vendor']);
    $this->pharmacy->fees()->attach($fee->id);
    $code = rxSubmit()->json('data.code');

    rxStaff('POST', $code, 'price', ['items' => [
        ['product_id' => $this->plaster->uuid, 'quantity' => 2, 'unit_price_kobo' => 50000],
    ]])->assertOk();
    $order = Order::query()->sole();
    expect($order->fees()->sole()->amount_kobo)->toBe(10000)
        ->and($order->total_kobo)->toBe(100000 + 10000 + 50000);

    rxCustomer('POST', "/api/v1/me/orders/{$code}/approve-price", ['payment_method' => 'pay_on_delivery'])->assertOk()
        ->assertJsonPath('data.status', 'placed');
    expect($this->plaster->fresh()->stock_qty)->toBeNull();
});
