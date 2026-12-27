<?php

namespace App\Services\Maps;

use App\Exceptions\ApiException;
use Illuminate\Http\Client\ConnectionException;
use Illuminate\Http\Client\PendingRequest;
use Illuminate\Http\Client\Response;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Log;

/**
 * Google address search for the apps (Places API (New) and Geocoding API). The apps never hold
 * this key: they call our API, which adds it here. Results are limited to Nigeria. Any failure
 * answers 503 `places_unavailable`, so the app falls back to the map pin.
 */
final class PlacesClient
{
    private const AUTOCOMPLETE_URL = 'https://places.googleapis.com/v1/places:autocomplete';

    private const DETAILS_URL = 'https://places.googleapis.com/v1/places/';

    private const GEOCODE_URL = 'https://maps.googleapis.com/maps/api/geocode/json';

    public function enabled(): bool
    {
        return $this->key() !== '';
    }

    /**
     * Suggestions for what the customer typed, nearest first when their position is known.
     *
     * @return list<array{place_id: string, title: string, subtitle: string|null}>
     */
    public function autocomplete(string $input, ?float $lat, ?float $lng, ?string $session): array
    {
        $body = [
            'input' => $input,
            'includedRegionCodes' => [config('wegodeliva.maps.region')],
            'languageCode' => config('wegodeliva.maps.language'),
        ];
        if ($lat !== null && $lng !== null) {
            $body['locationBias'] = ['circle' => [
                'center' => ['latitude' => $lat, 'longitude' => $lng],
                'radius' => (float) config('wegodeliva.maps.bias_radius_m'),
            ]];
            $body['origin'] = ['latitude' => $lat, 'longitude' => $lng];
        }
        if ($session !== null) {
            $body['sessionToken'] = $session;
        }

        $json = $this->call(fn (PendingRequest $http) => $http
            ->withHeaders(['X-Goog-Api-Key' => $this->key()])
            ->post(self::AUTOCOMPLETE_URL, $body));

        $out = [];
        foreach ((array) ($json['suggestions'] ?? []) as $suggestion) {
            $place = is_array($suggestion) ? ($suggestion['placePrediction'] ?? null) : null;
            if (! is_array($place) || ! isset($place['placeId'])) {
                continue;
            }
            $format = (array) ($place['structuredFormat'] ?? []);
            $out[] = [
                'place_id' => (string) $place['placeId'],
                'title' => (string) ($format['mainText']['text'] ?? $place['text']['text'] ?? ''),
                'subtitle' => isset($format['secondaryText']['text']) ? (string) $format['secondaryText']['text'] : null,
            ];
        }

        return $out;
    }

    /**
     * Where a suggestion is. Ends the autocomplete session (it is billed once).
     *
     * @return array{place_id: string, name: string|null, address: string|null, lat: float, lng: float}
     */
    public function details(string $placeId, ?string $session): array
    {
        $json = $this->call(fn (PendingRequest $http) => $http
            ->withHeaders([
                'X-Goog-Api-Key' => $this->key(),
                'X-Goog-FieldMask' => 'id,displayName,formattedAddress,location',
            ])
            ->get(self::DETAILS_URL.rawurlencode($placeId), array_filter([
                'sessionToken' => $session,
                'languageCode' => config('wegodeliva.maps.language'),
            ])));

        $location = (array) ($json['location'] ?? []);
        if (! isset($location['latitude'], $location['longitude'])) {
            throw new ApiException('place_not_found', 404);
        }

        return [
            'place_id' => (string) ($json['id'] ?? $placeId),
            'name' => isset($json['displayName']['text']) ? (string) $json['displayName']['text'] : null,
            'address' => isset($json['formattedAddress']) ? (string) $json['formattedAddress'] : null,
            'lat' => (float) $location['latitude'],
            'lng' => (float) $location['longitude'],
        ];
    }

    /**
     * The street address at a map pin, to prefill line 1 and the area. Null when Google knows
     * no address there.
     *
     * @return array{line1: string, area: string|null}|null
     */
    public function reverse(float $lat, float $lng): ?array
    {
        $key = sprintf('maps:reverse:%.4f,%.4f', $lat, $lng);
        $cached = Cache::get($key);
        if (is_array($cached)) {
            /** @var array{found: bool, line1?: string, area?: string|null} $cached */
            return $cached['found'] ? ['line1' => (string) $cached['line1'], 'area' => $cached['area'] ?? null] : null;
        }

        $json = $this->call(fn (PendingRequest $http) => $http->get(self::GEOCODE_URL, [
            'latlng' => sprintf('%.6f,%.6f', $lat, $lng),
            'key' => $this->key(),
            'region' => config('wegodeliva.maps.region'),
            'language' => config('wegodeliva.maps.language'),
        ]), geocoding: true);

        $result = $this->bestResult((array) ($json['results'] ?? []));
        Cache::put($key, $result === null ? ['found' => false] : ['found' => true] + $result, now()->addMinutes((int) config('wegodeliva.maps.reverse_cache_minutes')));

        return $result;
    }

    /**
     * @param  array<int, mixed>  $results
     * @return array{line1: string, area: string|null}|null
     */
    private function bestResult(array $results): ?array
    {
        $first = $results[0] ?? null;
        if (! is_array($first) || ! isset($first['formatted_address'])) {
            return null;
        }
        $parts = [];
        foreach ((array) ($first['address_components'] ?? []) as $c) {
            foreach ((array) ($c['types'] ?? []) as $type) {
                $parts[$type] ??= (string) ($c['long_name'] ?? '');
            }
        }
        $street = trim(($parts['street_number'] ?? '').' '.($parts['route'] ?? ''));
        $area = $parts['sublocality_level_1'] ?? $parts['sublocality'] ?? $parts['neighborhood'] ?? $parts['locality'] ?? null;

        return [
            'line1' => $street !== '' ? $street : explode(',', (string) $first['formatted_address'])[0],
            'area' => $area !== '' ? $area : null,
        ];
    }

    /**
     * @param  callable(PendingRequest): Response  $request
     * @return array<string, mixed>
     */
    private function call(callable $request, bool $geocoding = false): array
    {
        if (! $this->enabled()) {
            throw new ApiException('places_unavailable', 503);
        }

        try {
            $response = $request(Http::acceptJson()->timeout((int) config('wegodeliva.maps.timeout_seconds')));
        } catch (ConnectionException $e) {
            Log::warning('Maps request could not connect.', ['error' => $e->getMessage()]);
            throw new ApiException('places_unavailable', 503);
        }

        $json = $response->json();
        $status = is_array($json) ? ($json['status'] ?? null) : null;
        // The Geocoding API answers 200 with a status; ZERO_RESULTS just means no address there.
        $failed = $response->failed() || ! is_array($json) || ($geocoding && ! in_array($status, ['OK', 'ZERO_RESULTS'], true));
        if ($failed) {
            Log::warning('Maps request failed.', ['status' => $response->status(), 'api_status' => $status]);
            throw new ApiException('places_unavailable', 503);
        }

        /** @var array<string, mixed> $json */
        return $json;
    }

    private function key(): string
    {
        return (string) config('wegodeliva.maps.server_key');
    }
}
