<?php

namespace App\Console\Commands;

use App\Enums\RiderType;
use App\Enums\RoleName;
use App\Enums\VatTreatment;
use App\Enums\VendorMemberRole;
use App\Enums\VendorStatus;
use App\Models\City;
use App\Models\OptionGroup;
use App\Models\PackageType;
use App\Models\ParcelRate;
use App\Models\Product;
use App\Models\RiderProfile;
use App\Models\User;
use App\Models\Vendor;
use App\Models\VendorType;
use App\Support\Demo;
use Illuminate\Console\Command;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\DB;

/**
 * Test stores for checking the customer app on staging: a restaurant, a grocery, a pharmacy, a
 * services provider and a parcel operator around Yaba and UNILAG, each owned by a demo account,
 * plus two demo riders. Everything is named "Demo …" and the accounts use the reserved .test
 * domain, so no email reaches anyone. Safe to run again: it updates what it made before.
 *
 * Refuses to run unless DEMO_DATA_ENABLED=true.
 */
class SeedDemoData extends Command
{
    protected $signature = 'demo:seed';

    protected $description = 'Create or refresh the demo stores, products and riders (staging only)';

    public function handle(): int
    {
        if (! Demo::enabled()) {
            $this->error('Demo data is off. Set DEMO_DATA_ENABLED=true on this environment first (never on production).');

            return self::FAILURE;
        }

        // Seeding sets keys such as slugs that apps may not; the data here is fixed.
        Model::unguarded(fn () => DB::transaction(function (): void {
            $owner = $this->user(Demo::OWNER_EMAIL, 'Demo Store Owner', '+2348000000901', RoleName::VendorOwner);
            $this->kitchen($owner);
            $this->grocery($owner);
            $this->pharmacy($owner);
            $this->services($owner);
            $parcels = $this->parcels($owner);

            $this->rider(Demo::RIDER_EMAIL, 'Demo Rider', '+2348000000902', RiderType::Independent, null);
            $this->rider(Demo::PARCEL_RIDER_EMAIL, 'Demo Parcel Rider', '+2348000000903', RiderType::VendorOwned, $parcels);
        }));

        $this->info('Demo data is ready: 5 stores, '.Product::query()->whereIn('vendor_id', Demo::vendors()->pluck('id'))->count().' products and 2 riders.');
        $this->line('Move an order along with: php artisan demo:advance {order code}');

        return self::SUCCESS;
    }

    /** The phone numbers are toll-free 0800 numbers, so they reach no one's mobile. */
    private function user(string $email, string $name, string $phone, RoleName $role): User
    {
        /** @var User $user */
        $user = User::query()->firstOrNew(['email' => $email]);
        $user->forceFill(['name' => $name, 'phone' => $user->phone ?? $phone, 'email_verified_at' => $user->email_verified_at ?? now()])->save();
        $user->assignRole($role);

        return $user;
    }

    /** @param  array<string, mixed>  $settings */
    private function store(User $owner, string $slug, string $type, string $name, float $lat, float $lng, array $settings): Vendor
    {
        /** @var Vendor $vendor */
        $vendor = Vendor::query()->firstOrNew(['slug' => $slug]);
        $vendor->fill(array_merge([
            'description' => 'A test store for trying the app. Orders here are not real.',
            'address_line' => 'Yaba, Lagos',
            'lat' => number_format($lat, 6, '.', ''),
            'lng' => number_format($lng, 6, '.', ''),
            'accepts_delivery' => true,
            'accepts_pickup' => true,
            'allows_scheduled_orders' => true,
            'delivery_fee_mode' => 'flat',
            'delivery_fee_kobo' => 50000,
            'delivery_radius_m' => 15000,
            'prep_time_minutes' => 15,
            'delivery_time_minutes' => 25,
        ], $settings));
        $vendor->forceFill([
            'name' => $name,
            'vendor_type_id' => VendorType::query()->where('slug', $type)->valueOrFail('id'),
            'city_id' => City::query()->where('slug', 'lagos')->value('id'),
            'status' => VendorStatus::Active,
            'approved_at' => $vendor->approved_at ?? now(),
            'manual_state' => null,
        ])->save();

        if (! $vendor->members()->whereKey($owner->id)->exists()) {
            $vendor->members()->attach($owner->id, ['role' => VendorMemberRole::Owner->value]);
        }
        // Open all day, every day, so testing works at any hour.
        $vendor->hours()->delete();
        foreach (range(0, 6) as $day) {
            $vendor->hours()->create(['weekday' => $day, 'opens_at' => '00:00', 'closes_at' => '00:00']);
        }

        return $vendor;
    }

    /** @param  array<string, mixed>  $attributes */
    private function product(Vendor $vendor, string $name, int $priceKobo, array $attributes = [], ?string $menu = null): Product
    {
        /** @var Product $product */
        $product = Product::query()->firstOrNew(['vendor_id' => $vendor->id, 'name' => $name]);
        $product->forceFill(array_merge([
            'vendor_id' => $vendor->id,
            'name' => $name,
            'price_kobo' => $priceKobo,
            'stock_qty' => null,
            'vat_treatment' => VatTreatment::Exempt,
            'is_active' => true,
        ], $attributes))->save();

        if ($menu !== null) {
            $section = $vendor->menus()->firstOrCreate(['name' => $menu]);
            $product->menus()->syncWithoutDetaching([$section->id]);
        }

        return $product;
    }

    /** @param  list<array{0: string, 1: int}>  $options */
    private function optionGroup(Vendor $vendor, Product $product, string $name, array $options, bool $required = false, int $max = 1, bool $perUnit = true): void
    {
        /** @var OptionGroup $group */
        $group = $vendor->optionGroups()->firstOrNew(['name' => $name]);
        $group->fill(['is_required' => $required, 'min_select' => $required ? 1 : 0, 'max_select' => $max])->save();
        foreach ($options as [$label, $price]) {
            $group->options()->updateOrCreate(['name' => $label], ['price_kobo' => $price, 'per_unit' => $perUnit]);
        }
        $product->optionGroups()->syncWithoutDetaching([$group->id]);
    }

    private function kitchen(User $owner): Vendor
    {
        $vendor = $this->store($owner, Demo::KITCHEN, 'food', 'Demo Kitchen', 6.5095, 3.3711, ['min_order_kobo' => 100000]);
        $jollof = $this->product($vendor, 'Jollof rice', 250000, ['description' => 'Smoky party jollof with plantain.'], 'Rice');
        $this->optionGroup($vendor, $jollof, 'Protein', [['Chicken', 150000], ['Beef', 120000], ['Fish', 130000]], required: true);
        $this->optionGroup($vendor, $jollof, 'Extras', [['Extra plantain', 50000], ['Coleslaw', 30000]], max: 2);
        $this->product($vendor, 'Fried rice', 250000, [], 'Rice');
        $this->product($vendor, 'Amala and ewedu', 220000, [], 'Swallow');
        $this->product($vendor, 'Chapman', 120000, [], 'Drinks');
        $this->product($vendor, 'Zobo (50cl)', 80000, ['stock_qty' => 0], 'Drinks');

        return $vendor;
    }

    private function grocery(User $owner): Vendor
    {
        $vendor = $this->store($owner, Demo::GROCERY, 'groceries', 'Demo Grocery', 6.5160, 3.3850, ['delivery_fee_kobo' => 60000]);
        $this->product($vendor, 'Rice (5 kg)', 650000, ['stock_qty' => 20, 'unit' => 'bag'], 'Staples');
        $this->product($vendor, 'Eggs (crate of 30)', 450000, ['stock_qty' => 15], 'Staples');
        $this->product($vendor, 'Bread (sliced)', 150000, ['stock_qty' => 30], 'Bakery');
        $this->product($vendor, 'Bottled water (75cl × 12)', 300000, ['stock_qty' => 25, 'vat_treatment' => VatTreatment::Standard], 'Drinks');

        return $vendor;
    }

    private function pharmacy(User $owner): Vendor
    {
        $vendor = $this->store($owner, Demo::PHARMACY, 'pharmacy', 'Demo Pharmacy', 6.5130, 3.3790, ['delivery_fee_kobo' => 40000]);
        $this->product($vendor, 'Paracetamol 500mg (pack of 12)', 50000, ['stock_qty' => 50], 'Pain relief');
        $this->product($vendor, 'Vitamin C 1000mg', 150000, ['stock_qty' => 20], 'Vitamins');
        $this->product($vendor, 'Amoxicillin 500mg (prescription)', 250000, ['stock_qty' => 10, 'requires_prescription' => true], 'Prescription');
        $this->product($vendor, 'Plasters (box)', 70000, ['vat_treatment' => VatTreatment::Standard], 'First aid');

        return $vendor;
    }

    private function services(User $owner): Vendor
    {
        $vendor = $this->store($owner, Demo::SERVICES, 'services', 'Demo Home Services', 6.5200, 3.3800, ['allows_scheduled_orders' => false]);
        $cleaning = $this->product($vendor, 'Home cleaning', 300000, [
            'description' => 'A cleaner for a few hours, at your place.',
            'pricing_unit' => 'hour', 'min_units' => 2, 'max_units' => 6, 'location_mode' => 'at_customer',
            'callout_fee_mode' => 'flat', 'callout_fee_kobo' => 50000, 'capacity' => 2,
            'vat_treatment' => VatTreatment::Standard,
        ], 'Cleaning');
        $this->optionGroup($vendor, $cleaning, 'Add-ons', [['Cleaning supplies', 100000]], perUnit: false);
        $this->product($vendor, 'Haircut', 200000, [
            'pricing_unit' => 'fixed', 'min_units' => 1, 'max_units' => 1, 'location_mode' => 'either',
            'callout_fee_mode' => 'flat', 'callout_fee_kobo' => 50000, 'capacity' => 1, 'duration_minutes' => 60,
            'vat_treatment' => VatTreatment::Standard,
        ], 'Grooming');

        return $vendor;
    }

    private function parcels(User $owner): Vendor
    {
        $vendor = $this->store($owner, Demo::PARCELS, 'parcels', 'Demo Parcels', 6.5150, 3.3880, ['accepts_pickup' => false]);
        foreach (PackageType::query()->get() as $type) {
            /** @var ParcelRate $rate */
            $rate = ParcelRate::query()->firstOrNew(['vendor_id' => $vendor->id, 'package_type_id' => $type->id]);
            $rate->forceFill([
                'vendor_id' => $vendor->id,
                'package_type_id' => $type->id,
                'base_price_kobo' => 100000,
                'distance_rate_kobo' => 20000,
                'distance_per_km' => true,
                'size_rate_kobo' => 0,
                'size_per_kg' => false,
                'extra_stop_fee_kobo' => 30000,
            ])->save();
        }

        return $vendor;
    }

    private function rider(string $email, string $name, string $phone, RiderType $type, ?Vendor $ownedBy): void
    {
        $user = $this->user($email, $name, $phone, RoleName::Rider);
        /** @var RiderProfile $profile */
        $profile = RiderProfile::query()->firstOrNew(['user_id' => $user->id]);
        $profile->forceFill([
            'user_id' => $user->id,
            'rider_type' => $type,
            'vendor_id' => $ownedBy?->id,
            'vehicle_kind' => 'motorbike',
            'status' => 'active',
            'approved_at' => $profile->approved_at ?? now(),
            // Offline, so the dispatcher never offers it real jobs; demo:advance assigns it.
            'is_online' => false,
            'max_active_orders' => 20,
        ])->save();
    }
}
