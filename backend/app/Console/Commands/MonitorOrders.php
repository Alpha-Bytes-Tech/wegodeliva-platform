<?php

namespace App\Console\Commands;

use App\Services\Orders\OrderMonitor;
use App\Services\Orders\Prescriptions;
use Illuminate\Console\Command;

/** Vendor acceptance and prescription review timeouts, no-rider and stale-order alerts (spec 04 §4.6). */
class MonitorOrders extends Command
{
    protected $signature = 'orders:monitor';

    protected $description = 'Time out unaccepted orders and raise alerts for orders that need attention';

    public function handle(OrderMonitor $monitor, Prescriptions $prescriptions): int
    {
        $counts = $monitor->run();
        $unreviewed = $prescriptions->expireUnreviewed();
        $this->info(sprintf('Timed out %d, store alerts %d, rider alerts %d, stale alerts %d, unreviewed prescriptions %d.', $counts['vendor_timeouts'], $counts['vendor_alerts'], $counts['rider_alerts'], $counts['stale_alerts'], $unreviewed));

        return self::SUCCESS;
    }
}
