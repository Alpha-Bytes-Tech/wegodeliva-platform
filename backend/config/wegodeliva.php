<?php

/*
 * WeGoDeliva platform settings that live in code/env (secrets never live here).
 * Defaults follow docs/spec/13-settings.md "Authentication".
 */
return [

    // Vendor opening hours and order times are read in this timezone.
    'timezone' => env('PLATFORM_TIMEZONE', 'Africa/Lagos'),

    'catalogue' => [
        // How far from the customer vendors are listed (delivery or pickup), in metres.
        'browse_radius_m' => (int) env('CATALOGUE_BROWSE_RADIUS_M', 15000),
        // A point counts as being in a city when within this distance of its centre.
        'city_radius_m' => (int) env('CATALOGUE_CITY_RADIUS_M', 40000),
        'max_page_size' => 50,
        // Product image limit per product (spec 13 "Ordering").
        'max_product_images' => (int) env('MAX_PRODUCT_IMAGES', 5),
        'max_addresses' => 20,
    ],

    // Address search and pin-to-address lookups (Phase 3 plan, owner decision 1). The key stays on
    // the server, restricted to Places API (New) and Geocoding API; without one, search is off and
    // the app falls back to the map pin.
    'maps' => [
        'server_key' => env('GOOGLE_MAPS_SERVER_KEY'),
        'region' => 'ng',
        'language' => 'en',
        // Suggestions near the customer come first within this distance.
        'bias_radius_m' => 30000,
        'timeout_seconds' => 5,
        // Pin-to-address answers are reused for points within about 11 m (4 decimal places).
        'reverse_cache_minutes' => 1440,
    ],

    // Pricing defaults (spec 05, spec 13 "Fees and commission"). Rates are basis points.
    'pricing' => [
        'vat_rate_bp' => (int) env('VAT_RATE_BP', 750),
        // VAT WeGoDeliva charges on its own commission.
        'commission_vat_rate_bp' => (int) env('COMMISSION_VAT_RATE_BP', 750),
        'vendor_commission_bp' => (int) env('VENDOR_COMMISSION_BP', 500),
        'delivery_commission_bp' => (int) env('DELIVERY_COMMISSION_BP', 300),
        // Straight-line distance × this factor stands in for road distance (owner decision 2026-11-20).
        'road_factor_permille' => (int) env('ROAD_FACTOR_PERMILLE', 1300),
        // Used when a vendor follows zone fees but the drop-off is in none of its zones.
        'default_base_delivery_fee_kobo' => (int) env('DEFAULT_BASE_DELIVERY_FEE_KOBO', 50000),
        'default_per_km_fee_kobo' => (int) env('DEFAULT_PER_KM_FEE_KOBO', 10000),
        // Hard ceiling on delivery distance whatever the vendor's own radius.
        'max_delivery_distance_m' => (int) env('MAX_DELIVERY_DISTANCE_M', 20000),
        // Average rider speed for delivery time estimates (spec 05 §5.10).
        'average_speed_kmh' => (int) env('AVERAGE_RIDER_SPEED_KMH', 20),
        'max_tip_kobo' => (int) env('MAX_TIP_KOBO', 500000),
        'campus_mode' => (bool) env('FEATURE_CAMPUS_MODE', true),
    ],

    // Closed-loop wallet (spec 06 §6.4). CBN-style KYC tiers; confirm the figures against the
    // CBN circular before launch. A null max balance means no cap.
    'wallet' => [
        'min_topup_kobo' => (int) env('WALLET_MIN_TOPUP_KOBO', 10000),
        'tiers' => [
            1 => ['daily_topup_kobo' => (int) env('WALLET_TIER1_DAILY_KOBO', 5000000), 'max_balance_kobo' => (int) env('WALLET_TIER1_MAX_KOBO', 30000000)],
            2 => ['daily_topup_kobo' => (int) env('WALLET_TIER2_DAILY_KOBO', 20000000), 'max_balance_kobo' => (int) env('WALLET_TIER2_MAX_KOBO', 50000000)],
            3 => ['daily_topup_kobo' => (int) env('WALLET_TIER3_DAILY_KOBO', 500000000), 'max_balance_kobo' => null],
        ],
    ],

    // Checkout and order rules (spec 04, spec 13 "Ordering").
    'orders' => [
        'quote_ttl_minutes' => (int) env('QUOTE_TTL_MINUTES', 10),
        'max_lines' => 50,
        'max_quantity' => 50,
        'min_subtotal_kobo' => (int) env('ORDER_MIN_SUBTOTAL_KOBO', 0),
        // null = no platform maximum.
        'max_subtotal_kobo' => env('ORDER_MAX_SUBTOTAL_KOBO') === null ? null : (int) env('ORDER_MAX_SUBTOTAL_KOBO'),
        'min_schedule_lead_minutes' => (int) env('MIN_SCHEDULE_LEAD_MINUTES', 120),
        'max_schedule_days' => (int) env('MAX_SCHEDULE_DAYS', 3),
        // Scheduled orders reach the vendor at: scheduled time − prep time − this buffer.
        'schedule_release_buffer_minutes' => (int) env('SCHEDULE_RELEASE_BUFFER_MINUTES', 10),
        'customer_cancellable' => ['awaiting_payment', 'awaiting_review', 'scheduled', 'placed', 'requested', 'confirmed'],
        // Background checks (spec 04 §4.6).
        'vendor_alert_minutes' => (int) env('VENDOR_ALERT_MINUTES', 5),
        'vendor_timeout_minutes' => (int) env('VENDOR_TIMEOUT_MINUTES', 10),
        'rider_alert_minutes' => (int) env('NO_RIDER_ALERT_MINUTES', 10),
        'rider_escalate_minutes' => (int) env('NO_RIDER_ESCALATE_MINUTES', 30),
        'stale_hours' => (int) env('STALE_ORDER_HOURS', 24),
    ],

    // What the apps read at start-up (spec 09 "Splash", spec 13 "Support").
    'app' => [
        'support' => [
            'whatsapp' => env('SUPPORT_WHATSAPP'),
            'email' => env('SUPPORT_EMAIL', 'support@wegodeliva.com'),
            'phone' => env('SUPPORT_PHONE'),
        ],
        // Versions below the minimum must update; below the latest are invited to.
        // Unset means no prompt: set these when a release must replace older builds.
        'versions' => [
            'customer' => ['min' => env('MIN_VERSION_CUSTOMER', '0.0.0'), 'latest' => env('LATEST_VERSION_CUSTOMER', '0.0.0')],
            'vendor' => ['min' => env('MIN_VERSION_VENDOR', '0.0.0'), 'latest' => env('LATEST_VERSION_VENDOR', '0.0.0')],
            'rider' => ['min' => env('MIN_VERSION_RIDER', '0.0.0'), 'latest' => env('LATEST_VERSION_RIDER', '0.0.0')],
        ],
        'store_urls' => [
            'android' => env('PLAY_STORE_URL'),
            'ios' => env('APP_STORE_URL'),
        ],
        'support_categories' => ['order', 'payment', 'delivery', 'booking', 'parcel', 'account', 'wallet', 'other'],
        'max_ticket_photos' => 5,
    ],

    // Supabase Realtime (ADR 0004): the apps subscribe to private broadcast channels with a
    // short-lived token Laravel signs with the project's JWT secret; only Laravel broadcasts.
    // Without the secret, live updates are off and the apps refresh on their own.
    'realtime' => [
        'url' => env('SUPABASE_URL'),
        'anon_key' => env('SUPABASE_ANON_KEY'),
        'jwt_secret' => env('SUPABASE_JWT_SECRET'),
        'service_key' => env('SUPABASE_SERVICE_ROLE_KEY'),
        'token_ttl_minutes' => (int) env('REALTIME_TOKEN_TTL_MINUTES', 30),
        'timeout_seconds' => 5,
    ],

    // Private Supabase Storage (CLAUDE.md §2): apps upload to signed URLs; files are read through
    // short-lived signed URLs. The service-role key lives only on the server.
    'storage' => [
        'url' => env('SUPABASE_URL'),
        'service_key' => env('SUPABASE_SERVICE_ROLE_KEY'),
        'bucket' => env('SUPABASE_UPLOADS_BUCKET', 'uploads'),
        'read_ttl_seconds' => (int) env('STORAGE_READ_TTL_SECONDS', 3600),
        // What each app may upload, and the types allowed (spec 13 "Uploads").
        'kinds' => [
            'avatar' => ['folder' => 'avatars', 'types' => ['image/jpeg', 'image/png', 'image/webp']],
            'support_photo' => ['folder' => 'support', 'types' => ['image/jpeg', 'image/png', 'image/webp']],
            'chat_photo' => ['folder' => 'chat', 'types' => ['image/jpeg', 'image/png', 'image/webp']],
            'prescription' => ['folder' => 'prescriptions', 'types' => ['image/jpeg', 'image/png', 'image/webp', 'application/pdf']],
        ],
    ],

    // Parcels (spec 05 §5.3, spec 13 feature flags "parcels" and "multi-stop parcels").
    'parcels' => [
        'enabled' => (bool) env('PARCELS_ENABLED', true),
        'multi_stop' => (bool) env('PARCELS_MULTI_STOP', true),
        // Pickup plus drop-offs.
        'max_stops' => (int) env('PARCELS_MAX_STOPS', 5),
        // Consecutive stops closer than this are the same place: almost always a wrong map pin.
        'min_stop_distance_m' => (int) env('PARCELS_MIN_STOP_DISTANCE_M', 100),
    ],

    // In-app chat (spec 03 "Chat", spec 13 "Services and chat").
    // Pharmacy prescription orders (spec 13): the pharmacy prices them, the customer approves.
    // Demo stores and riders for testing the apps (php artisan demo:seed / demo:advance).
    // Never turn this on in production.
    'demo' => [
        'enabled' => (bool) env('DEMO_DATA_ENABLED', false),
    ],

    'prescriptions' => [
        'enabled' => (bool) env('PRESCRIPTIONS_ENABLED', true),
        'max_files' => (int) env('PRESCRIPTION_MAX_FILES', 3),
        'review_timeout_minutes' => (int) env('PRESCRIPTION_REVIEW_TIMEOUT_MINUTES', 60),
        'approve_window_minutes' => (int) env('PRESCRIPTION_APPROVE_WINDOW_MINUTES', 60),
    ],

    'chat' => [
        'max_length' => (int) env('CHAT_MAX_LENGTH', 1000),
        // Order chats turn read-only this long after the order ends.
        'close_after_hours' => (int) env('CHAT_CLOSE_AFTER_HOURS', 24),
        'page_size' => 30,
        'messages_per_minute' => (int) env('CHAT_MESSAGES_PER_MINUTE', 20),
    ],

    // Service bookings (spec 04 §4.8, spec 13 "Services and chat").
    'bookings' => [
        'enabled' => (bool) env('BOOKINGS_ENABLED', true),
        'min_lead_minutes' => (int) env('BOOKING_MIN_LEAD_MINUTES', 60),
        'max_advance_days' => (int) env('BOOKING_MAX_ADVANCE_DAYS', 30),
        // Start times offered by the slots endpoint.
        'slot_step_minutes' => (int) env('BOOKING_SLOT_STEP_MINUTES', 30),
        // Length of a fixed-price service with no duration set.
        'default_duration_minutes' => 60,
        'free_cancel_hours' => (int) env('BOOKING_FREE_CANCEL_HOURS', 12),
        // Late-cancellation fee: 50% of the service price (owner decision 2026-11-23).
        'late_cancel_fee_bp' => (int) env('BOOKING_LATE_CANCEL_FEE_BP', 5000),
        'accept_timeout_minutes' => (int) env('BOOKING_ACCEPT_TIMEOUT_MINUTES', 120),
        'short_notice_hours' => (int) env('BOOKING_SHORT_NOTICE_HOURS', 3),
        'short_notice_accept_minutes' => (int) env('BOOKING_SHORT_NOTICE_ACCEPT_MINUTES', 30),
        // The provider can start (with the customer's code) this long before the slot.
        'start_early_minutes' => (int) env('BOOKING_START_EARLY_MINUTES', 60),
        // The customer confirms or reports a problem within this window; then it auto-confirms.
        'auto_confirm_hours' => (int) env('BOOKING_AUTO_CONFIRM_HOURS', 24),
    ],

    'payments' => [
        // Gateways are switched on in milestone 2.5, once payments can be started and verified.
        'paystack' => (bool) env('PAYMENT_PAYSTACK_ENABLED', false),
        'flutterwave' => (bool) env('PAYMENT_FLUTTERWAVE_ENABLED', false),
        'wallet' => (bool) env('PAYMENT_WALLET_ENABLED', true),
        'pay_on_delivery' => (bool) env('PAYMENT_POD_ENABLED', true),
        'pay_on_delivery_max_kobo' => (int) env('POD_MAX_ORDER_KOBO', 2000000),
        // Where the gateway sends the customer after checkout; an App Link opens the app.
        'callback_url' => env('PAYMENT_CALLBACK_URL', 'https://wegodeliva.com/payment/return'),
        // Until App Links are published, PAYMENT_CALLBACK_URL can point at this API's own
        // /payment/return page, whose button opens this app (by package on Android).
        'return_app_package' => env('PAYMENT_RETURN_APP_PACKAGE', 'com.wegodeliva.customerapp'),
        // Unpaid gateway orders and pending top-ups are re-verified, then given up, after this.
        'timeout_minutes' => (int) env('PAYMENT_TIMEOUT_MINUTES', 15),
        'topups_enabled' => (bool) env('WALLET_TOPUP_ENABLED', true),
    ],

    // Vendor and rider withdrawals (spec 06 §6.7, spec 13). Transfer fees are borne by the platform.
    'payouts' => [
        'enabled' => (bool) env('PAYOUTS_ENABLED', true),
        'gateway' => env('PAYOUT_GATEWAY', 'paystack'),
        'min_kobo' => (int) env('PAYOUT_MIN_KOBO', 100000),
    ],

    // Referrals (spec 06 §6.8): 5% of the first purchase, capped, funded by WeGoDeliva.
    'referrals' => [
        'enabled' => (bool) env('REFERRALS_ENABLED', true),
        'reward_bp' => (int) env('REFERRAL_REWARD_BP', 500),
        'max_reward_kobo' => (int) env('REFERRAL_MAX_REWARD_KOBO', 500000),
        'clawback_days' => (int) env('REFERRAL_CLAWBACK_DAYS', 7),
        'share_url' => env('REFERRAL_SHARE_URL', 'https://wegodeliva.com/r/'),
    ],

    // Reviews (spec 03 §3.8): customers rate a delivered order within this many days.
    'reviews' => [
        'window_days' => (int) env('REVIEW_WINDOW_DAYS', 30),
    ],

    'otp' => [
        'length' => 6,
        'ttl_minutes' => (int) env('OTP_TTL_MINUTES', 10),
        'max_attempts' => (int) env('OTP_MAX_ATTEMPTS', 5),
        'resend_seconds' => (int) env('OTP_RESEND_SECONDS', 60),
        // Sends per email address from one IP, per hour. Keyed by email + IP so a stranger
        // cannot use up someone else's allowance.
        'per_email_per_hour' => (int) env('OTP_PER_EMAIL_PER_HOUR', 5),
        // Sends per email address from all IPs together, per hour: stops mail-bombing.
        'per_email_global_per_hour' => (int) env('OTP_PER_EMAIL_GLOBAL_PER_HOUR', 20),
        'per_ip_per_hour' => (int) env('OTP_PER_IP_PER_HOUR', 20),
    ],

    'rate_limits' => [
        // Password login: per email+IP and per IP, per minute.
        'login_per_email_per_minute' => (int) env('LOGIN_PER_EMAIL_PER_MINUTE', 5),
        'login_per_ip_per_minute' => (int) env('LOGIN_PER_IP_PER_MINUTE', 30),
        // Password login per account from all IPs together, so guessing cannot be spread
        // across many addresses.
        'login_per_account_max_attempts' => (int) env('LOGIN_PER_ACCOUNT_MAX_ATTEMPTS', 10),
        'login_per_account_decay_minutes' => (int) env('LOGIN_PER_ACCOUNT_DECAY_MINUTES', 15),
        // OTP verification and password reset: per IP per hour.
        'verify_per_ip_per_hour' => (int) env('OTP_VERIFY_PER_IP_PER_HOUR', 60),
        'register_per_ip_per_hour' => (int) env('REGISTER_PER_IP_PER_HOUR', 10),
    ],

    'tokens' => [
        // Mobile apps keep users signed in; admin sessions are short.
        'app_lifetime_minutes' => (int) env('APP_TOKEN_LIFETIME_MINUTES', 60 * 24 * 60),
        'admin_lifetime_minutes' => (int) env('ADMIN_TOKEN_LIFETIME_MINUTES', 60 * 12),
    ],

    'social' => [
        // Comma-separated OAuth client IDs accepted as the `aud` of ID tokens.
        'google_client_ids' => array_values(array_filter(explode(',', (string) env('GOOGLE_CLIENT_IDS', '')))),
        // Apple: the iOS bundle ID(s) and the Services ID used on Android/web.
        'apple_client_ids' => array_values(array_filter(explode(',', (string) env('APPLE_CLIENT_IDS', '')))),
    ],

    'super_admin' => [
        'name' => env('SUPER_ADMIN_NAME', 'Super Admin'),
        'email' => env('SUPER_ADMIN_EMAIL'),
        'phone' => env('SUPER_ADMIN_PHONE'),
        'password' => env('SUPER_ADMIN_PASSWORD'),
    ],

];
