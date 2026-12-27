<?php

use App\Enums\ActorRole;
use App\Enums\OrderStatus;
use App\Events\RiderAssigned;
use App\Jobs\BroadcastOrderUpdate;
use App\Models\Order;
use App\Models\Review;
use App\Services\Orders\OrderStateMachine;
use App\Services\Realtime\Realtime;
use Database\Seeders\CitySeeder;
use Database\Seeders\VendorTypeSeeder;
use Firebase\JWT\JWT;
use Firebase\JWT\Key;
use Illuminate\Http\Client\ConnectionException;
use Illuminate\Http\Client\Request as HttpRequest;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Queue;
use Tests\Support\Checkout;

beforeEach(function () {
    $this->seed([VendorTypeSeeder::class, CitySeeder::class]);
    $this->customer = makeUser();
    $this->token = Checkout::token($this->customer);
    $this->vendor = Checkout::vendor(['lat' => 6.5244, 'lng' => 3.3792, 'address_line' => '1 Market Road']);
    $this->product = Checkout::product($this->vendor);
    $this->address = Checkout::address($this->customer);
    config([
        'wegodeliva.realtime.url' => 'https://example.supabase.co',
        'wegodeliva.realtime.anon_key' => 'anon-public-key',
        'wegodeliva.realtime.jwt_secret' => str_repeat('s', 40),
        'wegodeliva.realtime.service_key' => 'service-key',
    ]);
    // Jobs run at once in tests, so placing an order broadcasts; keep that off the network.
    Http::fake(['example.supabase.co/*' => Http::response(['ok' => true], 202)]);
});

function trackedOrder(string $key = 't1'): Order
{
    $t = test();
    app('auth')->forgetGuards();
    $quote = Checkout::quote($t->token, Checkout::cart($t->vendor, [[$t->product, 1]], $t->address))->assertCreated()->json('data.id');
    app('auth')->forgetGuards();
    $code = Checkout::place($t->token, $quote, 'pay_on_delivery', $key)->assertCreated()->json('data.code');

    return Order::query()->where('code', $code)->sole();
}

it('shows what the tracking screen needs: store location, drop-off, rider and products', function () {
    $order = trackedOrder();
    $rider = makeUser();
    $rider->forceFill(['name' => 'Tunde', 'phone' => '+2348031234567'])->save();

    $this->withToken($this->token)->getJson("/api/v1/me/orders/{$order->code}")->assertOk()
        ->assertJsonPath('data.vendor.address_line', '1 Market Road')
        ->assertJsonPath('data.vendor.lat', 6.5244)
        ->assertJsonPath('data.vendor.lng', 3.3792)
        ->assertJsonPath('data.address.lat', fn ($lat) => abs((float) $lat - 6.525) < 0.0001)
        ->assertJsonPath('data.rider', null)
        ->assertJsonPath('data.items.0.product_id', $this->product->uuid)
        ->assertJsonPath('data.review.can_review', false)
        ->assertJsonPath('data.timeline.0.status', 'placed');

    $order->forceFill(['rider_id' => $rider->id])->save();
    app('auth')->forgetGuards();
    $this->withToken($this->token)->getJson("/api/v1/me/orders/{$order->code}")
        ->assertJsonPath('data.rider', ['name' => 'Tunde', 'phone' => '+2348031234567']);

    // Once finished, the rider's details are no longer shown.
    $order->forceFill(['status' => OrderStatus::Delivered, 'delivered_at' => now()])->save();
    app('auth')->forgetGuards();
    $this->withToken($this->token)->getJson("/api/v1/me/orders/{$order->code}")
        ->assertJsonPath('data.rider', null)
        ->assertJsonPath('data.review.has_rider', true);
});

it('says what is left to rate, within the review window', function () {
    $order = trackedOrder();
    $order->forceFill(['status' => OrderStatus::Delivered, 'delivered_at' => now()])->save();
    $url = "/api/v1/me/orders/{$order->code}";

    $this->withToken($this->token)->getJson($url)
        ->assertJsonPath('data.review', ['can_review' => true, 'vendor' => false, 'rider' => false, 'has_rider' => false, 'products' => []]);

    app('auth')->forgetGuards();
    $this->withToken($this->token)->postJson("{$url}/reviews", [
        'vendor' => ['rating' => 5],
        'products' => [['product_id' => $this->product->uuid, 'rating' => 4]],
    ])->assertCreated();
    expect(Review::query()->count())->toBe(2);

    app('auth')->forgetGuards();
    $this->withToken($this->token)->getJson($url)
        ->assertJsonPath('data.review.vendor', true)
        ->assertJsonPath('data.review.products', [$this->product->uuid]);

    Carbon::setTestNow(now()->addDays(31));
    app('auth')->forgetGuards();
    $this->withToken($this->token)->getJson($url)->assertJsonPath('data.review.can_review', false);
    Carbon::setTestNow();
});

it('lists orders and bookings apart', function () {
    $order = trackedOrder();
    $booking = trackedOrder('t2');
    $booking->forceFill(['type' => Order::TYPE_SERVICE])->save();

    $codes = fn (string $query) => collect($this->withToken($this->token)->getJson("/api/v1/me/orders{$query}")->assertOk()->json('data'))->pluck('code')->all();

    expect($codes('?kind=orders'))->toBe([$order->code])
        ->and($codes('?kind=bookings'))->toBe([$booking->code])
        ->and($codes('?state=active&kind=orders'))->toBe([$order->code])
        ->and($codes(''))->toBe([$booking->code, $order->code]);
    expectApiError($this->withToken($this->token)->getJson('/api/v1/me/orders?kind=parcels'), 400, 'validation_failed');
});

it('gives a short-lived token for that order\'s live channel only', function () {
    $order = trackedOrder();
    Carbon::setTestNow('2026-12-27 10:00:00');

    $data = $this->withToken($this->token)->postJson("/api/v1/me/orders/{$order->code}/live")->assertOk()->json('data');

    expect($data['url'])->toBe('https://example.supabase.co/realtime/v1')
        ->and($data['anon_key'])->toBe('anon-public-key')
        ->and($data['topics'])->toBe(["order:{$order->uuid}"])
        ->and($data['expires_at'])->toBe('2026-12-27T10:30:00+00:00');

    JWT::$timestamp = now()->getTimestamp();
    $claims = (array) JWT::decode($data['token'], new Key(str_repeat('s', 40), 'HS256'));
    JWT::$timestamp = null;
    expect($claims['sub'])->toBe($this->customer->uuid)
        ->and($claims['role'])->toBe('authenticated')
        ->and($claims['aud'])->toBe('authenticated')
        ->and($claims['channels'])->toBe(["order:{$order->uuid}"])
        ->and($claims['exp'] - $claims['iat'])->toBe(1800);
    Carbon::setTestNow();
});

it('refuses live updates for other people\'s orders, finished orders, or when switched off', function () {
    $order = trackedOrder();
    $url = "/api/v1/me/orders/{$order->code}/live";

    app('auth')->forgetGuards();
    expectApiError($this->withToken(Checkout::token(makeUser()))->postJson($url), 404, 'not_found');

    app('auth')->forgetGuards();
    config(['wegodeliva.realtime.jwt_secret' => null]);
    expectApiError($this->withToken($this->token)->postJson($url), 503, 'realtime_unavailable');

    config(['wegodeliva.realtime.jwt_secret' => str_repeat('s', 40)]);
    $order->forceFill(['status' => OrderStatus::Cancelled])->save();
    expectApiError($this->withToken($this->token)->postJson($url), 409, 'order_finished');
});

it('broadcasts status changes and rider assignment after the change is saved', function () {
    Queue::fake();
    $order = trackedOrder();
    Queue::assertPushed(BroadcastOrderUpdate::class, fn (BroadcastOrderUpdate $job) => $job->orderId === $order->id && $job->change === 'status');

    app(OrderStateMachine::class)->transition($order, OrderStatus::Accepted, ActorRole::Vendor);
    event(new RiderAssigned($order->id));

    Queue::assertPushed(BroadcastOrderUpdate::class, 3);
    Queue::assertPushed(BroadcastOrderUpdate::class, fn (BroadcastOrderUpdate $job) => $job->change === 'rider' && $job->afterCommit === true);
});

it('sends a small private message that says only what changed', function () {
    $order = trackedOrder();
    Http::fake(['example.supabase.co/*' => Http::response(['ok' => true], 202)]);

    (new BroadcastOrderUpdate($order->id, 'status'))->handle(app(Realtime::class));

    Http::assertSent(fn (HttpRequest $request) => $request->url() === 'https://example.supabase.co/realtime/v1/api/broadcast'
        && $request->hasHeader('apikey', 'service-key')
        && $request->hasHeader('Authorization', 'Bearer service-key')
        && $request['messages'] === [[
            'topic' => "order:{$order->uuid}",
            'event' => 'order_updated',
            'payload' => ['code' => $order->code, 'status' => 'placed', 'change' => 'status'],
            'private' => true,
        ]]);

    // A deleted order sends nothing.
    Http::fake();
    (new BroadcastOrderUpdate(999_999, 'status'))->handle(app(Realtime::class));
    Http::assertNothingSent();
});

it('never fails the job when Realtime is off or down', function () {
    $realtime = app(Realtime::class);
    config(['wegodeliva.realtime.url' => 'https://down.supabase.co']);

    Http::fake(['down.supabase.co/*' => Http::response('nope', 500)]);
    expect($realtime->broadcast('order:x', 'order_updated', []))->toBeFalse();

    config(['wegodeliva.realtime.url' => 'https://unreachable.supabase.co']);
    Http::fake(['unreachable.supabase.co/*' => fn () => throw new ConnectionException('down')]);
    expect($realtime->broadcast('order:x', 'order_updated', []))->toBeFalse();

    config(['wegodeliva.realtime.service_key' => null]);
    Http::fake();
    expect($realtime->broadcast('order:x', 'order_updated', []))->toBeFalse()
        ->and($realtime->enabled())->toBeTrue();
    Http::assertNothingSent();

    config(['wegodeliva.realtime.anon_key' => null]);
    expect($realtime->enabled())->toBeFalse();
});
