<?php

namespace App\Support;

use App\Models\User;
use App\Models\Vendor;
use Illuminate\Database\Eloquent\Builder;

/** Names of the demo stores and accounts made by `demo:seed` (testing only). */
final class Demo
{
    public const KITCHEN = 'demo-kitchen';

    public const GROCERY = 'demo-grocery';

    public const PHARMACY = 'demo-pharmacy';

    public const SERVICES = 'demo-home-services';

    public const PARCELS = 'demo-parcels';

    public const STORES = [self::KITCHEN, self::GROCERY, self::PHARMACY, self::SERVICES, self::PARCELS];

    public const OWNER_EMAIL = 'store-owner@demo.wegodeliva.test';

    public const RIDER_EMAIL = 'rider@demo.wegodeliva.test';

    public const PARCEL_RIDER_EMAIL = 'parcel-rider@demo.wegodeliva.test';

    public static function enabled(): bool
    {
        return (bool) config('wegodeliva.demo.enabled');
    }

    /** @return Builder<Vendor> */
    public static function vendors(): Builder
    {
        return Vendor::query()->whereIn('slug', self::STORES);
    }

    public static function user(string $email): ?User
    {
        return User::query()->where('email', $email)->first();
    }
}
