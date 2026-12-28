<?php

namespace App\Services\Orders;

use App\Enums\ActorRole;
use App\Enums\Fault;
use App\Enums\Fulfilment;
use App\Enums\OrderStatus;
use App\Enums\PaymentMethod;
use App\Enums\PaymentStatus;
use App\Enums\VatTreatment;
use App\Enums\WalletKind;
use App\Exceptions\ApiException;
use App\Models\Order;
use App\Models\OrderAttachment;
use App\Models\OrderFee;
use App\Models\OrderItem;
use App\Models\Product;
use App\Models\User;
use App\Services\Ledger\WalletLedger;
use App\Services\Pricing\FeeCharge;
use App\Services\Pricing\LinePricer;
use App\Services\Pricing\PriceCalculator;
use App\Services\Pricing\PricedLine;
use App\Support\Money;
use App\Support\OrderCodes;
use Illuminate\Database\UniqueConstraintViolationException;
use Illuminate\Support\Facades\DB;

/**
 * Pharmacy prescription orders (spec 01 "Pharmacy", spec 04 `awaiting_review`, ADR 0015):
 *
 * 1. The customer sends prescription files (and optionally items) to an open pharmacy: the
 *    order waits in `awaiting_review`, with no price and no payment method.
 * 2. The pharmacy prices it, line by line: the order moves to `awaiting_payment`.
 * 3. The customer approves the price and chooses how to pay: wallet and pay on delivery place
 *    it at once; a gateway payment places it when paid. Declining is cancelling.
 *
 * Nothing is charged and no stock is taken before step 3. Unreviewed orders are cancelled
 * after the review timeout, priced ones after the approval window.
 */
final class Prescriptions
{
    public function __construct(
        private readonly QuoteBuilder $builder,
        private readonly PriceCalculator $calculator,
        private readonly PaymentOptions $payments,
        private readonly OrderStateMachine $machine,
        private readonly OrderLifecycle $lifecycle,
        private readonly WalletLedger $wallets,
    ) {}

    /**
     * @param  list<string>  $paths  files the customer uploaded to the prescription folder
     * @return array{0: Order, 1: bool} the order, and whether this request created it
     */
    public function submit(User $customer, QuoteInput $input, array $paths, ?string $note, string $key): array
    {
        if (! config('wegodeliva.prescriptions.enabled')) {
            throw new ApiException('prescriptions_disabled', 403);
        }
        $existing = Order::query()->where('customer_id', $customer->id)->where('idempotency_key', $key)->first();
        if ($existing !== null) {
            return [$existing, false];
        }
        if (! $customer->hasVerifiedEmail()) {
            throw new ApiException('email_not_verified', 403);
        }
        if ($customer->phone_confirmation_required) {
            throw new ApiException('phone_confirmation_required', 403);
        }

        $request = $this->builder->prescriptionRequest($customer, $input);
        $vendor = $request['vendor'];
        $address = $request['address'];
        $delivery = $request['delivery'];

        try {
            $order = DB::transaction(function () use ($customer, $input, $paths, $note, $key, $request, $vendor, $address, $delivery): Order {
                $order = new Order;
                $order->forceFill([
                    'code' => $this->uniqueCode(),
                    'customer_id' => $customer->id,
                    'vendor_id' => $vendor->id,
                    'vendor_type_id' => $vendor->vendor_type_id,
                    'type' => $vendor->vendorType->slug,
                    'fulfilment' => $input->fulfilment,
                    'status' => OrderStatus::AwaitingReview,
                    'payment_status' => PaymentStatus::Unpaid,
                    'payment_method' => null,
                    'delivery_address_id' => $address?->id,
                    'address_snapshot' => $address?->only(['label', 'line1', 'landmark', 'area', 'lat', 'lng', 'campus_building', 'contact_name', 'contact_phone']),
                    'distance_m' => $delivery?->distanceM,
                    'campus_mode' => $delivery?->source === 'campus',
                    'note' => $note,
                    // The pharmacy sets the price; until then only the delivery fee is known.
                    'subtotal_kobo' => 0,
                    'discount_kobo' => 0,
                    'delivery_fee_kobo' => $delivery->feeKobo ?? 0,
                    'delivery_discount_kobo' => 0,
                    'service_fee_kobo' => 0,
                    'tax_kobo' => 0,
                    'tip_kobo' => 0,
                    'total_kobo' => $delivery->feeKobo ?? 0,
                    'handover_code' => OrderCodes::handoverCode(),
                    'idempotency_key' => $key,
                ])->save();

                // What the customer asked for, as a guide for the pharmacy; it prices the real lines.
                foreach ($request['lines'] as $line) {
                    $this->saveLine($order, $line, null);
                }
                foreach ($paths as $path) {
                    $file = new OrderAttachment;
                    $file->forceFill(['order_id' => $order->id, 'kind' => OrderAttachment::PRESCRIPTION, 'file_path' => $path, 'uploaded_by' => $customer->id])->save();
                }

                $this->machine->record($order, null, OrderStatus::AwaitingReview, ActorRole::Customer, $customer);

                return $order;
            });
        } catch (UniqueConstraintViolationException $e) { // @codeCoverageIgnore
            // @codeCoverageIgnoreStart
            // Only two truly parallel requests with one key can get here.
            return [Order::query()->where('customer_id', $customer->id)->where('idempotency_key', $key)->first() ?? throw $e, false];
            // @codeCoverageIgnoreEnd
        }

        return [$order, true];
    }

    /**
     * The pharmacy's price (spec 10 "Pharmacy review"). Lines are the store's products or named
     * items; VAT follows the product as at checkout, and named items are exempt (medicines are VAT-exempt in
     * Nigeria). Store fees and the quoted delivery fee are added as at checkout.
     *
     * @param  list<array{product_id?: string|null, name?: string|null, quantity: int, unit_price_kobo: int}>  $items
     */
    public function price(Order $order, User $by, array $items, ?string $note): Order
    {
        if ($order->status !== OrderStatus::AwaitingReview) {
            throw new ApiException('order_status_conflict', 409, meta: ['status' => $order->status->value]);
        }
        $vendor = $order->loadMissing('vendor.fees')->vendor;
        $products = $vendor->products()->whereIn('uuid', array_filter(array_column($items, 'product_id')))->with('categories')->get()->keyBy('uuid');

        $lines = [];
        foreach ($items as $i => $item) {
            $product = null;
            if (($item['product_id'] ?? null) !== null) {
                /** @var Product|null $product */
                $product = $products->get($item['product_id']);
                if ($product === null) {
                    throw new ApiException('validation_failed', 400, ["items.{$i}.product_id" => ['This is not one of your products.']]);
                }
            }
            $lines[] = [
                new PricedLine(
                    $product->id ?? 0,
                    $product->uuid ?? '',
                    trim((string) ($item['name'] ?? '')) !== '' ? trim((string) $item['name']) : (string) $product?->name,
                    (int) $item['unit_price_kobo'],
                    (int) $item['quantity'],
                    [],
                    $product === null ? VatTreatment::Exempt : LinePricer::vatTreatment($product),
                ),
                $product,
            ];
        }

        $price = $this->calculator->calculate(
            array_column($lines, 0),
            $vendor->vat_registered,
            $order->fulfilment === Fulfilment::Delivery ? $order->delivery_fee_kobo : null,
            null,
            $vendor->fees,
        );
        $max = config('wegodeliva.orders.max_subtotal_kobo');
        if ($max !== null && $price->subtotalKobo > (int) $max) {
            throw new ApiException('above_maximum_order', 422, meta: ['maximum' => Money::of((int) $max)]);
        }

        return DB::transaction(function () use ($order, $by, $note, $lines, $price): Order {
            $order->items()->delete();
            $order->fees()->delete();
            foreach ($lines as $i => [$line, $product]) {
                $this->saveLine($order, $line, $product, $price->lineTaxes[$i]->rateBp, $price->lineTaxes[$i]->amountKobo);
            }
            foreach ($price->fees as $fee) {
                /** @var FeeCharge $fee */
                $row = new OrderFee;
                $row->forceFill(['order_id' => $order->id, 'fee_id' => $fee->feeId, 'name' => $fee->name, 'amount_kobo' => $fee->amountKobo, 'beneficiary' => $fee->beneficiary])->save();
            }

            return $this->machine->transition($order, OrderStatus::AwaitingPayment, ActorRole::Vendor, $by, null, [
                'subtotal_kobo' => $price->subtotalKobo,
                'delivery_fee_kobo' => $price->deliveryFeeKobo,
                'service_fee_kobo' => $price->serviceFeeKobo,
                'tax_kobo' => $price->taxKobo,
                'tax_rate_bp' => $price->taxRateBp,
                'total_kobo' => $price->totalKobo,
                'reviewed_at' => now(),
                'pharmacy_note' => $note,
            ]);
        });
    }

    /**
     * The customer accepts the price and chooses how to pay (spec 09 "Review and pay"). Stock is
     * taken now. Wallet and pay on delivery place the order; a gateway leaves it waiting for
     * payment (`POST orders/{code}/pay`). Asking again with the same gateway is harmless.
     */
    public function approve(Order $order, User $customer, PaymentMethod $method): Order
    {
        if ($order->status === OrderStatus::AwaitingPayment && $order->reviewed_at !== null && $order->payment_method === $method && $method->isGateway()) {
            return $order;
        }
        if (! $order->awaitsPriceApproval()) {
            throw new ApiException('order_status_conflict', 409, meta: ['status' => $order->status->value]);
        }
        if ($order->reviewed_at->copy()->addMinutes((int) config('wegodeliva.prescriptions.approve_window_minutes'))->isPast()) {
            throw new ApiException('price_expired', 409);
        }
        if ($customer->phone_confirmation_required) {
            throw new ApiException('phone_confirmation_required', 403);
        }
        if ($this->wallets->wallet($customer)->balance_kobo < 0) {
            throw new ApiException('wallet_negative', 422);
        }
        $unavailable = $this->payments->for($customer, $order->total_kobo)[$method->value];
        if ($unavailable !== null) {
            throw new ApiException('payment_method_unavailable', 422, fields: ['payment_method' => ['This payment method cannot be used for this order.']], meta: ['reason' => $unavailable]);
        }

        $order = DB::transaction(function () use ($order, $customer, $method): Order {
            /** @var Order $locked */
            $locked = Order::query()->whereKey($order->id)->lockForUpdate()->firstOrFail();
            if (! $locked->awaitsPriceApproval()) {
                // @codeCoverageIgnoreStart
                throw new ApiException('order_status_conflict', 409, meta: ['status' => $locked->status->value]);
                // @codeCoverageIgnoreEnd
            }
            $this->reserveStock($locked);
            $locked->payment_method = $method;
            $locked->save();

            if ($method === PaymentMethod::Wallet) {
                $this->wallets->debit($customer, $locked->total_kobo, WalletKind::OrderPayment, "order:{$locked->uuid}:payment", ['order_id' => $locked->id, 'note' => "Order {$locked->code}"]);
                $locked->forceFill(['payment_status' => PaymentStatus::Paid])->save();
            }
            if (! $method->isGateway()) {
                $this->machine->transition($locked, OrderStatus::Placed, ActorRole::System, $customer);
            }

            return $locked;
        });

        return $order->status === OrderStatus::Placed ? $this->lifecycle->autoAcceptIfEnabled($order) : $order;
    }

    /** Cancels prescriptions the pharmacy did not price in time (spec 04 §4.9). */
    public function expireUnreviewed(): int
    {
        $count = 0;
        Order::query()->where('status', OrderStatus::AwaitingReview->value)
            ->where('created_at', '<=', now()->subMinutes((int) config('wegodeliva.prescriptions.review_timeout_minutes')))
            ->orderBy('id')
            ->each(function (Order $order) use (&$count): void {
                $this->lifecycle->cancel($order, ActorRole::System, null, 'The pharmacy did not review the prescription in time', Fault::Vendor);
                $count++;
            });

        return $count;
    }

    private function saveLine(Order $order, PricedLine $line, ?Product $product, int $vatRateBp = 0, int $vatKobo = 0): void
    {
        $item = new OrderItem;
        $item->forceFill([
            'order_id' => $order->id,
            'product_id' => $line->productId === 0 ? null : $line->productId,
            'product_name' => $line->name,
            'unit_price_kobo' => $line->unitPriceKobo,
            'options' => array_map(fn ($o) => $o->toArray(), $line->options),
            'options_kobo' => $line->optionsKobo(),
            'quantity' => $line->quantity,
            'line_total_kobo' => $line->lineTotalKobo,
            'discount_kobo' => 0,
            'vat_treatment' => $line->vatTreatment,
            'vat_rate_bp' => $vatRateBp,
            'vat_kobo' => $vatKobo,
            'stock_reserved' => false,
        ])->save();
    }

    /** Takes stock for the priced lines under row locks, in id order (as at checkout). */
    private function reserveStock(Order $order): void
    {
        $wanted = [];
        foreach ($order->items()->whereNotNull('product_id')->get() as $item) {
            /** @var OrderItem $item */
            $wanted[(int) $item->product_id] = ($wanted[(int) $item->product_id] ?? 0) + $item->quantity;
        }
        ksort($wanted);

        foreach ($wanted as $productId => $quantity) {
            /** @var Product $product */
            $product = Product::withTrashed()->whereKey($productId)->lockForUpdate()->firstOrFail();
            if ($product->stock_qty === null) {
                continue;
            }
            if ($product->stock_qty < $quantity) {
                throw new ApiException('out_of_stock', 422, meta: ['product_id' => $product->uuid, 'available' => $product->stock_qty]);
            }
            $product->stock_qty -= $quantity;
            $product->save();
            $order->items()->where('product_id', $productId)->update(['stock_reserved' => true]);
        }
    }

    private function uniqueCode(): string
    {
        do {
            $code = OrderCodes::orderCode();
        } while (Order::withTrashed()->where('code', $code)->exists());

        return $code;
    }
}
