<?php

namespace App\Console\Commands;

use App\Enums\ActorRole;
use App\Enums\Fulfilment;
use App\Enums\OrderStatus;
use App\Enums\PaymentMethod;
use App\Exceptions\ApiException;
use App\Models\Order;
use App\Models\OrderItem;
use App\Models\OrderStop;
use App\Models\User;
use App\Services\Orders\Bookings;
use App\Services\Orders\OrderFulfilment;
use App\Services\Orders\Prescriptions;
use App\Support\Demo;
use Illuminate\Console\Command;

/**
 * Plays the store and the rider for an order at a demo store, one step at a time, until the
 * vendor and rider apps exist (Phases 4 and 5). It goes through the same services those apps
 * will, so notifications, live updates and money move as they would for real.
 *
 * Refuses to run unless DEMO_DATA_ENABLED=true, and only touches orders at demo stores.
 */
class AdvanceDemoOrder extends Command
{
    protected $signature = 'demo:advance {code : The order code, e.g. WGD-ABC123} {--all : Keep going until the order is finished or waiting on the customer}';

    protected $description = 'Move an order at a demo store to its next step, as the store or rider would (staging only)';

    /** Most steps any order can take, so --all always stops. */
    private const MAX_STEPS = 12;

    public function __construct(
        private readonly OrderFulfilment $fulfilment,
        private readonly Bookings $bookings,
        private readonly Prescriptions $prescriptions,
    ) {
        parent::__construct();
    }

    public function handle(): int
    {
        if (! Demo::enabled()) {
            $this->error('Demo data is off. Set DEMO_DATA_ENABLED=true on this environment first (never on production).');

            return self::FAILURE;
        }

        $order = Order::query()->where('code', strtoupper((string) $this->argument('code')))->first();
        if ($order === null || ! Demo::vendors()->whereKey($order->vendor_id)->exists()) {
            $this->error('No order with that code at a demo store.');

            return self::FAILURE;
        }

        $steps = $this->option('all') ? self::MAX_STEPS : 1;
        for ($i = 0; $i < $steps; $i++) {
            $order->refresh();
            try {
                $done = $this->step($order);
            } catch (ApiException $e) {
                $this->error("Could not move {$order->code} on from {$order->status->value}: {$e->errorCode}".($e->meta === [] ? '' : ' '.json_encode($e->meta)));

                return self::FAILURE;
            }
            if ($done === null) {
                $this->info("{$order->code} is {$order->status->value}: ".$this->waiting($order));

                return self::SUCCESS;
            }
            $this->info("{$order->code}: {$done} (now {$order->refresh()->status->value})");
        }

        return self::SUCCESS;
    }

    /** Takes the next step and says what it did, or null when the next step isn't the store's or rider's. */
    private function step(Order $order): ?string
    {
        $owner = Demo::user(Demo::OWNER_EMAIL) ?? throw new ApiException('demo_not_seeded', 409);
        $paidOnDelivery = $order->payment_method === PaymentMethod::PayOnDelivery ? 'cash' : null;

        switch ($order->status) {
            case OrderStatus::AwaitingReview:
                $this->prescriptions->price($order, $owner, $this->prescriptionLines($order), 'Priced by the demo pharmacy.');

                return 'the pharmacy priced the prescription';
            case OrderStatus::Requested:
                $this->bookings->confirm($order, $owner);

                return 'the provider confirmed the booking';
            case OrderStatus::Confirmed:
                $this->bookings->start($order, $owner, $order->handover_code);

                return 'the provider started the job with the customer’s code';
            case OrderStatus::InProgress:
                $this->bookings->complete($order, $owner, $paidOnDelivery);

                return 'the provider marked the job done';
            case OrderStatus::Placed:
                $this->fulfilment->accept($order, $owner, 15);

                return 'the store accepted the order';
            case OrderStatus::Accepted:
                $this->fulfilment->ready($order, $owner);

                return 'the store marked the order ready';
            case OrderStatus::Ready:
                if ($order->fulfilment === Fulfilment::Pickup) {
                    $this->fulfilment->vendorHandover($order, $owner, $order->handover_code, $paidOnDelivery);

                    return 'the customer collected the order with their code';
                }
                $rider = $this->rider($order);
                if ($order->rider_id === null) {
                    $this->fulfilment->assign($order, $rider, $rider, ActorRole::Rider);

                    return "{$rider->name} took the job";
                }
                $this->fulfilment->pickedUp($order, $rider);

                return 'the rider picked the order up';
            case OrderStatus::PickedUp:
                $rider = $this->rider($order);
                // Every drop-off but the last; the last one is the delivery itself.
                $last = (int) $order->stops()->where('kind', 'dropoff')->max('sequence');
                /** @var OrderStop|null $next */
                $next = $order->stops()->where('kind', 'dropoff')->whereNull('verified_at')->where('sequence', '<', $last)->orderBy('sequence')->first();
                if ($next !== null) {
                    $this->fulfilment->completeStop($order, $rider, $next->sequence, $next->verification_code);

                    return "the rider finished drop-off {$next->sequence}";
                }
                $this->fulfilment->riderDeliver($order, $rider, $order->handover_code, $paidOnDelivery);

                return 'the rider delivered the order with the customer’s code';
            default:
                return null;
        }
    }

    /** What the order waits for when there's nothing for the store or rider to do. */
    private function waiting(Order $order): string
    {
        return match ($order->status) {
            OrderStatus::AwaitingPayment => 'waiting for the customer to approve or pay.',
            OrderStatus::Scheduled => 'scheduled; it is released at its time.',
            default => 'nothing more for the store or rider to do.',
        };
    }

    private function rider(Order $order): User
    {
        $email = $order->isParcel() ? Demo::PARCEL_RIDER_EMAIL : Demo::RIDER_EMAIL;

        return Demo::user($email) ?? throw new ApiException('demo_not_seeded', 409);
    }

    /**
     * The demo pharmacy's price: what the customer asked for at its usual price, or one named
     * item when they only sent photos.
     *
     * @return list<array{product_id?: string|null, name?: string|null, quantity: int, unit_price_kobo: int}>
     */
    private function prescriptionLines(Order $order): array
    {
        $lines = [];
        foreach ($order->items()->with('product')->get() as $item) {
            /** @var OrderItem $item */
            if ($item->product !== null) {
                $lines[] = ['product_id' => $item->product->uuid, 'quantity' => $item->quantity, 'unit_price_kobo' => $item->product->price_kobo];
            }
        }

        return $lines !== [] ? $lines : [['name' => 'Prescribed medicine', 'quantity' => 1, 'unit_price_kobo' => 300000]];
    }
}
