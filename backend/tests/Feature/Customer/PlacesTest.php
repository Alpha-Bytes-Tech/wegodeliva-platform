<?php

use App\Enums\ClientApp;
use App\Models\City;
use App\Models\Zone;
use App\Services\Catalogue\ZoneLocator;
use Database\Seeders\CitySeeder;
use Illuminate\Http\Client\ConnectionException;
use Illuminate\Http\Client\Request as HttpRequest;
use Illuminate\Support\Facades\Http;

beforeEach(function () {
    $this->seed(CitySeeder::class);
    config(['wegodeliva.maps.server_key' => 'test-maps-key']);
    $this->token = tokenFor(makeUser(), ClientApp::Customer);
});

/** Pretends every point lies in $zone (zone boundaries need PostGIS and drawn polygons). */
function placesPinIn(?Zone $zone): void
{
    app()->instance(ZoneLocator::class, new class($zone) extends ZoneLocator
    {
        public function __construct(private readonly ?Zone $zone) {}

        public function zoneAt(float $lat, float $lng): ?Zone
        {
            return $this->zone;
        }
    });
}

function campusZone(array $buildings): Zone
{
    $zone = new Zone(['name' => 'Unilag', 'slug' => 'unilag', 'is_active' => true, 'is_campus' => true, 'campus_buildings' => $buildings]);
    $zone->city()->associate(City::query()->where('slug', 'lagos')->firstOrFail());
    $zone->save();

    return $zone;
}

it('suggests places in Nigeria near the customer, keeping the key on the server', function () {
    Http::fake(['places.googleapis.com/v1/places:autocomplete' => Http::response(['suggestions' => [
        ['placePrediction' => ['placeId' => 'ChIJabc', 'text' => ['text' => 'Moremi Hall, Akoka'], 'structuredFormat' => [
            'mainText' => ['text' => 'Moremi Hall'], 'secondaryText' => ['text' => 'Akoka, Lagos'],
        ]]],
        ['queryPrediction' => ['text' => ['text' => 'moremi']]],
        ['placePrediction' => ['placeId' => 'ChIJdef', 'text' => ['text' => 'Yaba Market']]],
    ]])]);

    $this->withToken($this->token)
        ->getJson('/api/v1/me/places/autocomplete?'.http_build_query(['q' => 'moremi', 'lat' => 6.517, 'lng' => 3.389, 'session' => 'abc-123']))
        ->assertOk()
        ->assertExactJson(['data' => [
            ['place_id' => 'ChIJabc', 'title' => 'Moremi Hall', 'subtitle' => 'Akoka, Lagos'],
            ['place_id' => 'ChIJdef', 'title' => 'Yaba Market', 'subtitle' => null],
        ]]);

    Http::assertSent(fn (HttpRequest $r) => $r->hasHeader('X-Goog-Api-Key', 'test-maps-key')
        && $r['includedRegionCodes'] === ['ng']
        && $r['sessionToken'] === 'abc-123'
        && $r['locationBias']['circle']['center'] === ['latitude' => 6.517, 'longitude' => 3.389]);
});

it('searches without a position, and validates the query', function () {
    Http::fake(['places.googleapis.com/*' => Http::response(['suggestions' => []])]);

    $this->withToken($this->token)->getJson('/api/v1/me/places/autocomplete?q=yaba')->assertOk()->assertExactJson(['data' => []]);
    Http::assertSent(fn (HttpRequest $r) => ! isset($r['locationBias']) && ! isset($r['sessionToken']));

    expectApiError($this->withToken($this->token)->getJson('/api/v1/me/places/autocomplete?q=y'), 400, 'validation_failed');
    expectApiError($this->withToken($this->token)->getJson('/api/v1/me/places/autocomplete?q=yaba&session=bad%20token'), 400, 'validation_failed');
});

it('gives the point of a chosen place', function () {
    Http::fake(['places.googleapis.com/v1/places/ChIJabc*' => Http::response([
        'id' => 'ChIJabc', 'displayName' => ['text' => 'Moremi Hall'], 'formattedAddress' => 'Moremi Hall, Akoka, Lagos',
        'location' => ['latitude' => 6.5171, 'longitude' => 3.3893],
    ])]);

    $this->withToken($this->token)->getJson('/api/v1/me/places/ChIJabc?session=abc-123')
        ->assertOk()
        ->assertExactJson(['data' => ['place_id' => 'ChIJabc', 'name' => 'Moremi Hall', 'address' => 'Moremi Hall, Akoka, Lagos', 'lat' => 6.5171, 'lng' => 3.3893]]);

    Http::assertSent(fn (HttpRequest $r) => str_contains($r->url(), 'sessionToken=abc-123') && $r->hasHeader('X-Goog-FieldMask'));
});

it('answers 404 for a place with no location', function () {
    Http::fake(['places.googleapis.com/*' => Http::response(['id' => 'ChIJx'])]);

    expectApiError($this->withToken($this->token)->getJson('/api/v1/me/places/ChIJx'), 404, 'place_not_found');
});

it('answers 503 when search is off or Google fails, so the app falls back to the pin', function () {
    config(['wegodeliva.maps.server_key' => null]);
    expectApiError($this->withToken($this->token)->getJson('/api/v1/me/places/autocomplete?q=yaba'), 503, 'places_unavailable');

    config(['wegodeliva.maps.server_key' => 'test-maps-key']);
    Http::fake(['places.googleapis.com/*' => Http::response(['error' => ['code' => 403]], 403)]);
    expectApiError($this->withToken($this->token)->getJson('/api/v1/me/places/autocomplete?q=yaba'), 503, 'places_unavailable');
});

it('answers 503 when Google cannot be reached', function () {
    Http::fake(fn () => throw new ConnectionException('timed out'));

    expectApiError($this->withToken($this->token)->getJson('/api/v1/me/places/ChIJabc'), 503, 'places_unavailable');
});

it('fills the address under the pin and says whether we deliver there, with campus buildings', function () {
    placesPinIn(campusZone(['Moremi Hall', 'Jaja Hall', 3]));
    Http::fake(['maps.googleapis.com/maps/api/geocode/*' => Http::response(['status' => 'OK', 'results' => [[
        'formatted_address' => '12 Akoka Road, Akoka, Lagos, Nigeria',
        'address_components' => [
            ['long_name' => '12', 'types' => ['street_number']],
            ['long_name' => 'Akoka Road', 'types' => ['route']],
            ['long_name' => 'Akoka', 'types' => ['sublocality_level_1', 'sublocality']],
            ['long_name' => 'Lagos', 'types' => ['locality']],
        ],
    ]]])]);

    $this->withToken($this->token)->getJson('/api/v1/me/places/reverse?lat=6.5171&lng=3.3893')
        ->assertOk()
        ->assertJsonPath('data.address', ['line1' => '12 Akoka Road', 'area' => 'Akoka'])
        ->assertJsonPath('data.zone.is_campus', true)
        ->assertJsonPath('data.zone.buildings', ['Moremi Hall', 'Jaja Hall'])
        ->assertJsonPath('data.city.slug', 'lagos')
        ->assertJsonPath('data.covered', true);

    // A nearby pin reuses the answer.
    $this->withToken($this->token)->getJson('/api/v1/me/places/reverse?lat=6.51712&lng=3.38931')->assertOk()
        ->assertJsonPath('data.address.line1', '12 Akoka Road');
    Http::assertSentCount(1);
});

it('names the place by its first address part when there is no street, and remembers "nothing here"', function () {
    Http::fakeSequence('maps.googleapis.com/*')
        ->push(['status' => 'OK', 'results' => [['formatted_address' => 'Tafawa Balewa Square, Lagos Island', 'address_components' => []]]])
        ->push(['status' => 'ZERO_RESULTS', 'results' => []]);

    $this->withToken($this->token)->getJson('/api/v1/me/places/reverse?lat=6.45&lng=3.40')->assertOk()
        ->assertJsonPath('data.address', ['line1' => 'Tafawa Balewa Square', 'area' => null]);

    $this->withToken($this->token)->getJson('/api/v1/me/places/reverse?lat=6.30&lng=3.20')->assertOk()->assertJsonPath('data.address', null);
    $this->withToken($this->token)->getJson('/api/v1/me/places/reverse?lat=6.30&lng=3.20')->assertOk()->assertJsonPath('data.address', null);
    Http::assertSentCount(2);
});

it('still reports coverage when search is off or Google fails, and outside every city', function () {
    config(['wegodeliva.maps.server_key' => null]);
    $this->withToken($this->token)->getJson('/api/v1/me/places/reverse?lat=6.5171&lng=3.3893')->assertOk()
        ->assertJsonPath('data.address', null)
        ->assertJsonPath('data.zone', null)
        ->assertJsonPath('data.covered', true);

    config(['wegodeliva.maps.server_key' => 'test-maps-key']);
    Http::fake(['maps.googleapis.com/*' => Http::response(['status' => 'REQUEST_DENIED'])]);
    $this->withToken($this->token)->getJson('/api/v1/me/places/reverse?lat=9.0765&lng=7.3986') // Abuja
        ->assertOk()
        ->assertJsonPath('data.address', null)
        ->assertJsonPath('data.city', null)
        ->assertJsonPath('data.covered', false);

    expectApiError($this->withToken($this->token)->getJson('/api/v1/me/places/reverse'), 400, 'validation_failed');
});

it('lists no buildings for zones that are not campuses', function () {
    $zone = new Zone(['name' => 'Yaba', 'slug' => 'yaba', 'is_active' => true, 'is_campus' => false, 'campus_buildings' => ['Ignored']]);
    $zone->city()->associate(City::query()->where('slug', 'lagos')->firstOrFail());
    $zone->save();
    placesPinIn($zone);

    $this->getJson('/api/v1/catalogue/zones/lookup?lat=6.51&lng=3.38')->assertOk()->assertJsonPath('data.zone.buildings', []);
});

it('needs a signed-in customer and is rate-limited', function () {
    expectApiError($this->getJson('/api/v1/me/places/autocomplete?q=yaba'), 401, 'unauthenticated');

    Http::fake(['places.googleapis.com/*' => Http::response(['suggestions' => []])]);
    foreach (range(1, 60) as $i) {
        $this->withToken($this->token)->getJson('/api/v1/me/places/autocomplete?q=yaba')->assertOk();
    }
    expectApiError($this->withToken($this->token)->getJson('/api/v1/me/places/autocomplete?q=yaba'), 429, 'rate_limited');
});
