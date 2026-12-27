<?php

namespace App\Http\Controllers\Api\V1\Customer;

use App\Exceptions\ApiException;
use App\Http\Controllers\Controller;
use App\Http\Requests\Catalogue\PointRequest;
use App\Services\Catalogue\ZoneLocator;
use App\Services\Maps\PlacesClient;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

/**
 * Address search for "New / edit address" (spec 09): suggestions as the customer types, the
 * point of a chosen suggestion, and the address and delivery zone under a map pin. The Google
 * key never leaves the server.
 */
class PlacesController extends Controller
{
    public function __construct(private readonly PlacesClient $places) {}

    public function autocomplete(Request $request): JsonResponse
    {
        $data = $request->validate([
            'q' => ['required', 'string', 'min:2', 'max:120'],
            'lat' => ['nullable', 'required_with:lng', 'numeric', 'between:-90,90'],
            'lng' => ['nullable', 'required_with:lat', 'numeric', 'between:-180,180'],
            'session' => ['nullable', 'string', 'max:64', 'regex:/^[A-Za-z0-9_-]+$/'],
        ]);

        return response()->json(['data' => $this->places->autocomplete(
            trim((string) $data['q']),
            isset($data['lat']) ? (float) $data['lat'] : null,
            isset($data['lng']) ? (float) $data['lng'] : null,
            $data['session'] ?? null,
        )]);
    }

    public function details(Request $request, string $placeId): JsonResponse
    {
        $session = $request->validate([
            'session' => ['nullable', 'string', 'max:64', 'regex:/^[A-Za-z0-9_-]+$/'],
        ])['session'] ?? null;

        return response()->json(['data' => $this->places->details($placeId, $session)]);
    }

    /**
     * What is under the pin: the street address to prefill (null when search is off or Google
     * has none) and whether we deliver there. Coverage never depends on Google.
     */
    public function reverse(PointRequest $request, ZoneLocator $locator): JsonResponse
    {
        [$lat, $lng] = $request->point() ?? [0.0, 0.0];
        $zone = $locator->zoneAt($lat, $lng);
        $city = $locator->cityAt($lat, $lng, $zone);

        $address = null;
        if ($this->places->enabled()) {
            try {
                $address = $this->places->reverse($lat, $lng);
            } catch (ApiException) {
                $address = null;
            }
        }

        return response()->json(['data' => [
            'address' => $address,
            'zone' => $zone === null ? null : ['id' => $zone->uuid, 'name' => $zone->name, 'is_campus' => $zone->is_campus, 'buildings' => $zone->buildings()],
            'city' => $city === null ? null : ['slug' => $city->slug, 'name' => $city->name],
            'covered' => $city !== null,
        ]]);
    }
}
