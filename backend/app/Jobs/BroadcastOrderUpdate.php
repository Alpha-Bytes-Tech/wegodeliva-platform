<?php

namespace App\Jobs;

use App\Models\Order;
use App\Services\Realtime\Realtime;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Foundation\Queue\Queueable;

/**
 * Tells apps watching an order that it changed. The message carries only the code, status and
 * a hint of what changed; the app reads the order again through the API, so nothing private
 * travels over Realtime.
 */
class BroadcastOrderUpdate implements ShouldQueue
{
    use Queueable;

    public int $tries = 2;

    public function __construct(public readonly int $orderId, public readonly string $change)
    {
        $this->afterCommit();
    }

    public function handle(Realtime $realtime): void
    {
        $order = Order::query()->find($this->orderId);
        if ($order === null) {
            return;
        }
        $realtime->broadcast(Realtime::orderTopic($order->uuid), 'order_updated', [
            'code' => $order->code,
            'status' => $order->status->value,
            'change' => $this->change,
        ]);
    }
}
