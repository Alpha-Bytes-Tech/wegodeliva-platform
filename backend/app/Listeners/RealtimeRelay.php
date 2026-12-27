<?php

namespace App\Listeners;

use App\Events\OrderStatusChanged;
use App\Events\RiderAssigned;
use App\Jobs\BroadcastOrderUpdate;
use Illuminate\Events\Dispatcher;

/** Passes order changes to Supabase Realtime for apps showing that order (ADR 0004). */
class RealtimeRelay
{
    public function subscribe(Dispatcher $events): void
    {
        $events->listen(OrderStatusChanged::class, [self::class, 'orderStatusChanged']);
        $events->listen(RiderAssigned::class, [self::class, 'riderAssigned']);
    }

    public function orderStatusChanged(OrderStatusChanged $event): void
    {
        BroadcastOrderUpdate::dispatch($event->orderId, 'status');
    }

    public function riderAssigned(RiderAssigned $event): void
    {
        BroadcastOrderUpdate::dispatch($event->orderId, 'rider');
    }
}
