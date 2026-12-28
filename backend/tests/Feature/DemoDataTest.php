<?php

use App\Enums\OrderStatus;
use App\Models\Order;
use App\Models\PackageType;
use App\Models\Product;
use App\Models\RiderProfile;
use App\Models\User;
use App\Models\Vendor;
use App\Support\Demo;
use App\Support\UploadPaths;
use Carbon\Carbon;
use Database\Seeders\DatabaseSeeder;
use Tests\Support\Checkout;

beforeEach(function () {
    $this->seed(DatabaseSeeder::class);
    config(['wegodeliva.demo.enabled' => true]);
    $this->customer = makeUser();
});

function demoOrder(string $store, string $product, ?bool $pickup = false): Order
{
    $t = test();
    $vendor = Vendor::query()->where('slug', $store)->sole();
    $item = Product::query()->where('vendor_id', $vendor->id)->where('name', $product)->sole();
    $address = $pickup ? null : Checkout::address($t->customer, 6.515, 3.38);
    $token = Checkout::token($t->customer);
    app('auth')->forgetGuards();
    $quote = Checkout::quote($token, Checkout::cart($vendor, [[$item]], $address))->assertCreated()->json('data.id');
    app('auth')->forgetGuards();
    $placed = Checkout::place($token, $quote, 'pay_on_delivery', 'demo-'.md5($product));
    expect($placed->status())->toBe(201, (string) $placed->getContent());
    $code = $placed->json('data.code');

    return Order::query()->where('code', $code)->sole();
}

it('refuses to run unless demo data is switched on', function () {
    config(['wegodeliva.demo.enabled' => false]);

    $this->artisan('demo:seed')->assertFailed();
    $this->artisan('demo:advance', ['code' => 'WGD-ANY'])->assertFailed();
    expect(Demo::vendors()->count())->toBe(0);
});

it('creates the demo stores, products and riders once, and shows them near Yaba', function () {
    $this->artisan('demo:seed')->assertSuccessful();
    $this->artisan('demo:seed')->assertSuccessful();

    expect(Demo::vendors()->count())->toBe(5)
        ->and(User::query()->where('email', 'like', '%@demo.wegodeliva.test')->count())->toBe(3)
        ->and(RiderProfile::query()->count())->toBe(2)
        ->and(Product::query()->where('requires_prescription', true)->count())->toBe(1)
        ->and(Product::query()->whereNotNull('pricing_unit')->count())->toBe(2);

    $slugs = collect($this->getJson('/api/v1/catalogue/vendors?lat=6.515&lng=3.38')->assertOk()->json('data'))->pluck('slug');
    expect($slugs)->toContain(Demo::KITCHEN, Demo::GROCERY, Demo::PHARMACY);
});

it('plays the store and rider through a delivery, and the store through a pickup', function () {
    $this->artisan('demo:seed')->assertSuccessful();

    $order = demoOrder(Demo::KITCHEN, 'Fried rice');
    $this->artisan('demo:advance', ['code' => $order->code])->assertSuccessful();
    expect($order->refresh()->status)->toBe(OrderStatus::Accepted);

    $this->artisan('demo:advance', ['code' => strtolower($order->code), '--all' => true])->assertSuccessful();
    expect($order->refresh()->status)->toBe(OrderStatus::Delivered)
        ->and($order->rider_id)->toBe(Demo::user(Demo::RIDER_EMAIL)?->id)
        ->and($order->collected_via)->toBe('cash');

    $pickup = demoOrder(Demo::GROCERY, 'Bread (sliced)', pickup: true);
    $this->artisan('demo:advance', ['code' => $pickup->code, '--all' => true])->assertSuccessful();
    expect($pickup->refresh()->status)->toBe(OrderStatus::Delivered);

    // Nothing more to do once it's finished.
    $this->artisan('demo:advance', ['code' => $pickup->code])->assertSuccessful()
        ->expectsOutputToContain('nothing more');
});

it('prices a prescription and then waits for the customer', function () {
    $this->artisan('demo:seed')->assertSuccessful();
    $pharmacy = Vendor::query()->where('slug', Demo::PHARMACY)->sole();
    Checkout::address($this->customer, 6.515, 3.38);
    $this->withToken(Checkout::token($this->customer))->withHeader('Idempotency-Key', 'rx-demo')->postJson('/api/v1/me/prescriptions', [
        'vendor_id' => $pharmacy->uuid,
        'attachment_paths' => [UploadPaths::make('prescription', $this->customer, 'image/jpeg')],
        'fulfilment' => 'pickup',
    ])->assertCreated();
    $order = Order::query()->sole();

    $this->artisan('demo:advance', ['code' => $order->code, '--all' => true])->assertSuccessful()
        ->expectsOutputToContain('waiting for the customer');
    expect($order->refresh()->status)->toBe(OrderStatus::AwaitingPayment)
        ->and($order->subtotal_kobo)->toBe(300000);
});

it('leaves orders at real stores alone, and needs the demo accounts', function () {
    $this->artisan('demo:seed')->assertSuccessful();
    $real = Checkout::vendor();
    $token = Checkout::token($this->customer);
    $quote = Checkout::quote($token, Checkout::cart($real, [[Checkout::product($real)]], Checkout::address($this->customer)))->json('data.id');
    $code = Checkout::place($token, $quote)->json('data.code');
    $this->artisan('demo:advance', ['code' => $code])->assertFailed();
    expect(Order::query()->where('code', $code)->sole()->status)->toBe(OrderStatus::Placed);

    // Without the demo accounts there is no one to play the store.
    $order = demoOrder(Demo::KITCHEN, 'Chapman');
    Demo::user(Demo::OWNER_EMAIL)?->delete();
    $this->artisan('demo:advance', ['code' => $order->code])->assertFailed()
        ->expectsOutputToContain('demo_not_seeded');
});

it('takes a parcel through each drop-off with its code, using the operator’s own rider', function () {
    $this->artisan('demo:seed')->assertSuccessful();
    $operator = Vendor::query()->where('slug', Demo::PARCELS)->sole();
    $stop = fn (float $lat) => ['line1' => '2 Herbert Macaulay Way', 'landmark' => 'By the bus stop', 'lat' => $lat, 'lng' => 3.385, 'contact_name' => 'Ada', 'contact_phone' => '08031234567'];
    $token = Checkout::token($this->customer);
    $quote = $this->withToken($token)->postJson('/api/v1/me/parcels/quote', [
        'operator_id' => $operator->uuid,
        'package_type_id' => PackageType::query()->where('name', 'Document')->sole()->uuid,
        'stops' => [$stop(6.515), $stop(6.52), $stop(6.53)],
        'payer' => 'sender',
    ])->assertCreated()->json('data.id');
    app('auth')->forgetGuards();
    $code = Checkout::place($token, $quote, 'pay_on_delivery', 'parcel-demo')->assertCreated()->json('data.code');

    $this->artisan('demo:advance', ['code' => $code, '--all' => true])->assertSuccessful()
        ->expectsOutputToContain('finished drop-off');
    $order = Order::query()->where('code', $code)->sole();
    expect($order->status)->toBe(OrderStatus::Delivered)
        ->and($order->rider_id)->toBe(Demo::user(Demo::PARCEL_RIDER_EMAIL)?->id)
        ->and($order->stops()->whereNull('verified_at')->count())->toBe(0);
});

it('confirms a booking, then starts it only when it is due', function () {
    $this->travelTo(Carbon::parse('2026-12-02 07:00:00', 'UTC'));
    $this->artisan('demo:seed')->assertSuccessful();
    $cleaning = Product::query()->where('name', 'Home cleaning')->sole();
    $address = Checkout::address($this->customer, 6.515, 3.38);
    $token = Checkout::token($this->customer);
    $quote = $this->withToken($token)->postJson('/api/v1/me/bookings/quote', [
        'service_id' => $cleaning->uuid,
        'units' => 2,
        'starts_at' => '2026-12-02T09:00:00Z',
        'location' => 'at_customer',
        'address_id' => $address->uuid,
    ])->assertCreated()->json('data.id');
    app('auth')->forgetGuards();
    $code = Checkout::place($token, $quote, 'pay_on_delivery', 'booking-demo')->assertCreated()->json('data.code');

    $this->artisan('demo:advance', ['code' => $code, '--all' => true])->assertFailed()
        ->expectsOutputToContain('booking_not_started');
    expect(Order::query()->where('code', $code)->sole()->status)->toBe(OrderStatus::Confirmed);

    $this->travelTo(Carbon::parse('2026-12-02 09:00:00', 'UTC'));
    $this->artisan('demo:advance', ['code' => $code, '--all' => true])->assertSuccessful();
    expect(Order::query()->where('code', $code)->sole()->status)->toBe(OrderStatus::Completed);
});
