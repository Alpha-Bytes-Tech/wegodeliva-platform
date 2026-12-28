<?php

use App\Enums\ClientApp;
use App\Enums\OrderStatus;
use App\Enums\RoleName;
use App\Models\Message;
use App\Models\Order;
use App\Notifications\AppNotification;
use Database\Seeders\CitySeeder;
use Database\Seeders\VendorTypeSeeder;
use Firebase\JWT\JWT;
use Firebase\JWT\Key;
use Illuminate\Http\Client\Request as HttpRequest;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Notification;
use Illuminate\Support\Str;
use Tests\Support\Checkout;
use Tests\TestCase;

beforeEach(function () {
    $this->seed([VendorTypeSeeder::class, CitySeeder::class]);
    $this->customer = makeUser();
    $this->customer->forceFill(['name' => 'Ada Obi'])->save();
    $this->token = Checkout::token($this->customer);
    $this->vendor = Checkout::vendor(['name' => 'Mama Put']);
    $this->product = Checkout::product($this->vendor);
    $this->address = Checkout::address($this->customer);
    $this->staff = makeUser(RoleName::VendorOwner);
    $this->vendor->members()->attach($this->staff->id, ['role' => 'owner']);
    $this->rider = makeUser(RoleName::Rider);
    $this->rider->forceFill(['name' => 'Tunde Bello'])->save();
    config([
        'wegodeliva.realtime.url' => 'https://example.supabase.co',
        'wegodeliva.realtime.anon_key' => 'anon-public-key',
        'wegodeliva.realtime.jwt_secret' => str_repeat('s', 40),
        'wegodeliva.realtime.service_key' => 'service-key',
    ]);
    Http::fake(['example.supabase.co/*' => Http::response(['ok' => true], 202)]);
});

function chatOrder(): Order
{
    $t = test();
    app('auth')->forgetGuards();
    $quote = Checkout::quote($t->token, Checkout::cart($t->vendor, [[$t->product, 1]], $t->address))->assertCreated()->json('data.id');
    app('auth')->forgetGuards();
    $code = Checkout::place($t->token, $quote, 'pay_on_delivery', 'chat-'.uniqid())->assertCreated()->json('data.code');
    app('auth')->forgetGuards();

    return Order::query()->where('code', $code)->sole();
}

function as_(string $token): TestCase
{
    app('auth')->forgetGuards();

    return test()->withToken($token);
}

it('lets the customer and the store chat about an order, with read receipts and push', function () {
    Notification::fake();
    $order = chatOrder();
    $vendorToken = tokenFor($this->staff, ClientApp::Vendor);

    $chat = as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor'])->assertOk()
        ->assertJsonPath('data.kind', 'order_customer_vendor')
        ->assertJsonPath('data.title', 'Mama Put')
        ->assertJsonPath('data.can_send', true)
        ->assertJsonPath('data.order.code', $order->code)
        ->json('data.id');
    // Opening again gives the same chat; so does the store opening it.
    as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor'])->assertJsonPath('data.id', $chat);
    as_($vendorToken)->postJson('/api/v1/vendor/chats/order', ['order_code' => $order->code])->assertOk()
        ->assertJsonPath('data.id', $chat)
        ->assertJsonPath('data.title', 'Ada');

    as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => '  Please add extra pepper  '])->assertCreated()
        ->assertJsonPath('data.body', 'Please add extra pepper')
        ->assertJsonPath('data.sender_role', 'customer')
        ->assertJsonPath('data.sender_name', 'Ada');

    Notification::assertSentTo($this->staff, AppNotification::class, fn (AppNotification $n) => $n->app === ClientApp::Vendor
        && $n->key === 'vendor.chat_message' && $n->data === ['conversation' => $chat]);
    // The sender is not told about their own message.
    Notification::assertNotSentTo($this->customer, AppNotification::class, fn (AppNotification $n) => str_contains($n->key, 'chat'));
    Http::assertSent(fn (HttpRequest $r) => str_ends_with($r->url(), '/api/broadcast')
        && $r['messages'][0]['topic'] === "conversation:{$chat}" && $r['messages'][0]['event'] === 'message'
        && $r['messages'][0]['payload']['body'] === 'Please add extra pepper');

    // The store sees one unread message, reads it, and the customer sees "Seen".
    as_($vendorToken)->getJson('/api/v1/vendor/chats')->assertOk()
        ->assertJsonPath('data.0.id', $chat)
        ->assertJsonPath('data.0.unread_count', 1)
        ->assertJsonPath('data.0.last_message.body', 'Please add extra pepper');
    as_($this->token)->getJson("/api/v1/me/chats/{$chat}/messages")->assertJsonPath('meta.others_read_at', null);
    as_($vendorToken)->postJson("/api/v1/vendor/chats/{$chat}/read")->assertOk();
    as_($vendorToken)->getJson("/api/v1/vendor/chats/{$chat}")->assertJsonPath('data.unread_count', 0);
    as_($this->token)->getJson("/api/v1/me/chats/{$chat}/messages")->assertJsonPath('meta.others_read_at', fn ($at) => $at !== null);

    as_($vendorToken)->postJson("/api/v1/vendor/chats/{$chat}/messages", ['body' => 'Sure!'])->assertCreated()
        ->assertJsonPath('data.sender_name', 'Mama Put');
    Notification::assertSentTo($this->customer, AppNotification::class, fn (AppNotification $n) => $n->app === ClientApp::Customer
        && $n->key === 'customer.chat_message' && $n->params['name'] === 'Mama Put');

    as_($this->token)->getJson('/api/v1/me/chats')->assertJsonPath('data.0.unread_count', 1);
    as_($this->token)->getJson("/api/v1/me/chats/{$chat}/messages")->assertOk()
        ->assertJsonCount(2, 'data')
        ->assertJsonPath('data.0.body', 'Sure!')
        ->assertJsonPath('meta.has_more', false);
});

it('opens the rider chat only once a rider is assigned, and only for that rider', function () {
    Notification::fake();
    $order = chatOrder();

    expectApiError(as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'rider']), 409, 'chat_no_rider');

    $order->forceFill(['rider_id' => $this->rider->id, 'assigned_at' => now()])->save();
    $chat = as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'rider'])->assertOk()
        ->assertJsonPath('data.kind', 'order_customer_rider')
        ->assertJsonPath('data.title', 'Tunde')
        ->json('data.id');
    $riderToken = tokenFor($this->rider, ClientApp::Rider);
    as_($riderToken)->postJson('/api/v1/rider/chats/order', ['order_code' => $order->code])->assertJsonPath('data.id', $chat);

    as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'Gate 2 please'])->assertCreated();
    Notification::assertSentTo($this->rider, AppNotification::class, fn (AppNotification $n) => $n->app === ClientApp::Rider && $n->key === 'rider.chat_message');

    // The store cannot see the rider chat, and another rider cannot open it.
    as_(tokenFor($this->staff, ClientApp::Vendor))->getJson("/api/v1/vendor/chats/{$chat}")->assertNotFound();
    $other = makeUser(RoleName::Rider);
    as_(tokenFor($other, ClientApp::Rider))->getJson("/api/v1/rider/chats/{$chat}")->assertNotFound();
    as_(tokenFor($other, ClientApp::Rider))->postJson('/api/v1/rider/chats/order', ['order_code' => $order->code])->assertNotFound();

    // Reassigned: the old chat turns read-only for everyone.
    $order->forceFill(['rider_id' => $other->id])->save();
    as_($this->token)->getJson("/api/v1/me/chats/{$chat}")->assertJsonPath('data.can_send', false);
    expectApiError(as_($riderToken)->postJson("/api/v1/rider/chats/{$chat}/messages", ['body' => 'Hello?']), 409, 'chat_closed');
});

it('keeps other people out of a chat', function () {
    $order = chatOrder();
    $chat = as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor'])->json('data.id');
    $stranger = Checkout::token(makeUser());

    expectApiError(as_($stranger)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor']), 404, 'not_found');
    as_($stranger)->getJson("/api/v1/me/chats/{$chat}")->assertNotFound();
    as_($stranger)->getJson("/api/v1/me/chats/{$chat}/messages")->assertNotFound();
    as_($stranger)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'Hi'])->assertNotFound();
    as_($stranger)->getJson('/api/v1/me/chats')->assertJsonCount(0, 'data');
    // Another store's staff cannot open it either.
    $otherStaff = makeUser(RoleName::VendorOwner);
    Checkout::vendor()->members()->attach($otherStaff->id, ['role' => 'owner']);
    as_(tokenFor($otherStaff, ClientApp::Vendor))->postJson('/api/v1/vendor/chats/order', ['order_code' => $order->code])->assertNotFound();
    // A customer token cannot use the store's routes.
    as_($this->token)->getJson('/api/v1/vendor/chats')->assertForbidden();
});

it('turns order chats read-only 24 hours after the order ends', function () {
    $order = chatOrder();
    $chat = as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor'])->json('data.id');

    $order->forceFill(['status' => OrderStatus::Delivered, 'delivered_at' => now()->subHours(23)])->save();
    as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'Thanks!'])->assertCreated();
    as_($this->token)->getJson("/api/v1/me/chats/{$chat}")->assertJsonPath('data.closes_at', fn ($at) => $at !== null);

    $order->forceFill(['delivered_at' => now()->subHours(25)])->save();
    as_($this->token)->getJson("/api/v1/me/chats/{$chat}")
        ->assertJsonPath('data.status', 'closed')
        ->assertJsonPath('data.can_send', false);
    expectApiError(as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'One more']), 409, 'chat_closed');
    // Still readable.
    as_($this->token)->getJson("/api/v1/me/chats/{$chat}/messages")->assertOk()->assertJsonCount(1, 'data');
    // And a new chat cannot be started.
    expectApiError(as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'rider']), 409, 'chat_no_rider');
    $order->forceFill(['rider_id' => $this->rider->id])->save();
    expectApiError(as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'rider']), 409, 'chat_closed');
});

it('checks what is sent: text or a photo of my own, within the length limit', function () {
    config(['wegodeliva.chat.max_length' => 20]);
    $order = chatOrder();
    $chat = as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor'])->json('data.id');

    expectApiError(as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => '   ']), 400, 'validation_failed');
    expectApiError(as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => str_repeat('a', 21)]), 400, 'validation_failed');
    $someoneElse = makeUser();
    expectApiError(as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", [
        'attachment_path' => "chat/{$someoneElse->uuid}/".strtolower((string) Str::ulid()).'.jpg',
    ]), 400, 'validation_failed');

    $path = "chat/{$this->customer->uuid}/".strtolower((string) Str::ulid()).'.jpg';
    as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['attachment_path' => $path])->assertCreated()
        ->assertJsonPath('data.body', null);
    $message = Message::query()->sole();
    expect($message->attachment_path)->toBe($path)->and($message->flagged)->toBeFalse();

    as_($this->token)->getJson('/api/v1/me/chats')->assertJsonPath('data.0.last_message.has_image', true);
});

it('flags phone numbers and links for moderation and hides removed messages', function () {
    $order = chatOrder();
    $chat = as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor'])->json('data.id');
    as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'Call 0803 123 4567'])->assertCreated();
    as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'See www.example.com'])->assertCreated();
    as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'Order 2 plates'])->assertCreated();

    expect(Message::query()->orderBy('id')->pluck('flagged')->all())->toBe([true, true, false]);

    Message::query()->orderBy('id')->first()->delete();
    as_($this->token)->getJson("/api/v1/me/chats/{$chat}/messages")
        ->assertJsonCount(3, 'data')
        ->assertJsonPath('data.2.removed', true)
        ->assertJsonPath('data.2.body', null);
});

it('pages older messages', function () {
    config(['wegodeliva.chat.page_size' => 2]);
    $order = chatOrder();
    $chat = as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor'])->json('data.id');
    foreach (['one', 'two', 'three'] as $body) {
        as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => $body])->assertCreated();
    }

    $first = as_($this->token)->getJson("/api/v1/me/chats/{$chat}/messages")
        ->assertJsonPath('data.0.body', 'three')
        ->assertJsonPath('data.1.body', 'two')
        ->assertJsonPath('meta.has_more', true);
    as_($this->token)->getJson("/api/v1/me/chats/{$chat}/messages?before=".$first->json('data.1.id'))
        ->assertJsonCount(1, 'data')
        ->assertJsonPath('data.0.body', 'one')
        ->assertJsonPath('meta.has_more', false);
});

it('gives a live pass for the chat channel only', function () {
    $order = chatOrder();
    $chat = as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor'])->json('data.id');

    $token = as_($this->token)->postJson("/api/v1/me/chats/{$chat}/live")->assertOk()
        ->assertJsonPath('data.topics', ["conversation:{$chat}"])
        ->json('data.token');
    $claims = JWT::decode($token, new Key(str_repeat('s', 40), 'HS256'));
    expect($claims->channels)->toBe(["conversation:{$chat}"])->and($claims->sub)->toBe($this->customer->uuid);
});

it('lets a customer chat with support, and support reply and close it', function () {
    Notification::fake();
    $chat = as_($this->token)->postJson('/api/v1/me/chats/support')->assertOk()
        ->assertJsonPath('data.kind', 'support')
        ->assertJsonPath('data.title', 'WeGoDeliva Support')
        ->json('data.id');
    as_($this->token)->postJson('/api/v1/me/chats/support')->assertJsonPath('data.id', $chat);
    as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'My refund has not arrived'])->assertCreated();
    Notification::assertNothingSent();

    $admin = makeUser(RoleName::Admin);
    $adminToken = tokenFor($admin, ClientApp::Admin);
    as_($adminToken)->getJson('/api/v1/admin/chats?status=open')->assertOk()
        ->assertJsonPath('data.0.id', $chat)
        ->assertJsonPath('data.0.title', 'Ada Obi')
        ->assertJsonPath('data.0.unread_count', 1);
    as_($adminToken)->postJson("/api/v1/admin/chats/{$chat}/messages", ['body' => 'Looking into it now.'])->assertCreated()
        ->assertJsonPath('data.sender_name', 'WeGoDeliva Support');
    Notification::assertSentTo($this->customer, AppNotification::class, fn (AppNotification $n) => $n->key === 'customer.support_reply'
        && $n->data === ['conversation' => $chat]);

    as_($adminToken)->patchJson("/api/v1/admin/chats/{$chat}", ['status' => 'closed'])->assertOk()->assertJsonPath('data.can_send', false);
    expectApiError(as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'Hello?']), 409, 'chat_closed');
    // Asking again starts a new support chat.
    as_($this->token)->postJson('/api/v1/me/chats/support')->assertOk()->assertJsonPath('data.id', fn ($id) => $id !== $chat);

    // Order chats are not in the support inbox, and non-admins cannot use it.
    $order = chatOrder();
    as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor'])->assertOk();
    as_($adminToken)->getJson('/api/v1/admin/chats')->assertJsonCount(2, 'data');
    as_(tokenFor($this->staff, ClientApp::Admin))->getJson('/api/v1/admin/chats')->assertForbidden();
});

it('limits how fast messages can be sent', function () {
    config(['wegodeliva.chat.messages_per_minute' => 2]);
    $order = chatOrder();
    $chat = as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor'])->json('data.id');
    as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'a'])->assertCreated();
    expectApiError(as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'b']), 429, 'rate_limited');
});

it('counts a reply in the same second as unread', function () {
    $order = chatOrder();
    $vendorToken = tokenFor($this->staff, ClientApp::Vendor);
    $chat = as_($this->token)->postJson('/api/v1/me/chats/order', ['order_code' => $order->code, 'with' => 'vendor'])->json('data.id');

    $this->travelTo(now()->startOfSecond()->addMilliseconds(100));
    as_($this->token)->postJson("/api/v1/me/chats/{$chat}/messages", ['body' => 'Hello'])->assertCreated();
    $this->travelTo(now()->addMilliseconds(400));
    as_($vendorToken)->postJson("/api/v1/vendor/chats/{$chat}/messages", ['body' => 'Hi!'])->assertCreated();

    as_($this->token)->getJson("/api/v1/me/chats/{$chat}")->assertJsonPath('data.unread_count', 1);
    as_($vendorToken)->getJson("/api/v1/vendor/chats/{$chat}")->assertJsonPath('data.unread_count', 0);
});
