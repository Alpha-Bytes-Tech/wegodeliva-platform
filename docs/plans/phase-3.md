# Phase 3 plan — customer app

Draft for the owner's approval (2026-11-24). Each milestone is one PR, merged only on green CI.
The app is built from `docs/spec/09-customer-app.md` on the Phase 1 shell (`mobile/apps/customer`,
packages `core`, `ui`, `auth`). Where a screen needs an API that Phase 2 did not build, the
milestone adds it to the backend first, with feature tests.

| # | Milestone | What it covers |
| --- | --- | --- |
| 3.1 | **App backend gaps** | Public app settings (feature flags, support WhatsApp number, minimum app version, legal pages, onboarding slides, banners); profile edit, change password, change email by OTP, delete account by OTP; signed upload URLs to private Supabase Storage (avatars, problem-report photos, prescriptions); support tickets ("Report a problem"); reorder (rebuild a cart from a past order). |
| 3.2 | **App foundations** | Bottom-navigation shell (Home, Search, Orders, Wallet, Profile); go_router routes and deep links (`/r/{code}`, `/v/{slug}`, `/p/{id}`, `/o/{code}`) with App Links; typed API models; loading, empty, error and retry states; offline cache of home and recent stores; splash with settings and "update required"; location permission and the current-address chip; dark mode and text scaling. CI builds a staging APK on every PR so the owner can install it. |
| 3.3 | **Discover** | Home (address chip, search, banners, vendor-type tiles, open near you, featured, reorder strip, campus toggle); vendor-type landings with filters and sort; categories; search (stores and products, recent searches); store page (menu, info, reviews, "schedule for later"); product details (options with rules, live price, stock, reviews); favourites. |
| 3.4 | **Addresses, cart and checkout** | Addresses with pin-drop map and required landmark, campus building, "we don't deliver here"; single-store cart with options, notes and coupon; 3-step checkout (delivery → payment and tip → review) priced by the server quote, "price changed" re-confirmation; payment by gateway checkout and verification; order placed. Unit and widget tests for cart and checkout. |
| 3.5 | **Orders and tracking** | Orders list (active / past / bookings); order details with timeline, handover code, cancel, pay now, reorder, report a problem; live status through Supabase Realtime (Laravel-minted JWTs, ADR 0004) with push as fallback; tracking map with store and drop-off (rider marker once riders send locations in Phase 5); rating store, rider and items. Widget tests for tracking. |
| 3.6 | **Wallet, referrals, profile, inbox, support** | Wallet balance, top-up and history with tier limits; refer and earn with share link; notifications inbox; profile, edit, password, delete account; support (WhatsApp button, FAQ, report a problem, my tickets); legal pages. |
| 3.7 | **Parcels and services** | New-parcel flow (package, stops, size, when, operator list, payer, payment) and parcel details with stop codes; services landing, provider page, service details, booking with free slots, booking details (start code, cancel with fee preview, confirm or report a problem). |
| 3.8 | **Chat** | Backend: conversations and messages in Postgres, writes through Laravel, broadcast on Supabase Realtime; customer ↔ store, customer ↔ rider (from assignment to 24 h after delivery) and customer ↔ support; text and images; read receipts; push for new messages. App: chat screens from order, booking and support. |
| 3.9 | **Pharmacy prescriptions** | Backend: prescription upload puts the order in `awaiting_review`; the pharmacy prices it and the customer reviews and pays (the pharmacy's screen follows in Phase 4). App: upload flow and "review and pay". |

**Done when** the customer can find a store, order, pay, track and rate; send a parcel; book a
service; chat; and manage wallet and profile, on the staging API, with `flutter analyze` clean
and unit and widget tests for cart, checkout and tracking.

## Owner decisions (2026-11-24)

1. **Maps**: Google Maps (pin-drop, places search, tracking map). The owner creates the keys in Google Cloud with billing on, restricted to the app's package name and signing SHA-1 (Android) and bundle ID (iOS); the Places key is restricted to the backend if search is proxied. Keys are never committed: builds read them from CI secrets.
2. **Card, transfer and USSD payments**: the gateway's hosted checkout in a secure in-app browser, then server verification (the Phase 2 API). No gateway SDKs.
3. **Wallet KYC**: the wallet shows the current tier and limits; BVN/NIN verification for Tier 2 waits until the owner picks a provider before launch.
4. **Testing builds**: CI builds a staging Android APK on every PR, downloadable from the PR's checks.

## Notes from 3.1 (app backend gaps)

- **Start-up settings:** `GET /app/settings?app=customer|vendor|rider` (public) returns:
  - minimum and latest app version and store links;
  - feature flags (parcels, multi-stop, service bookings, referrals, wallet top-ups, campus mode, Google and Apple sign-in);
  - which payment methods are on;
  - limits (pay-on-delivery maximum, maximum tip, parcel stops, ticket photos);
  - support contacts and ticket categories;
  - published pages;
  - onboarding slides (customer app only).

  Versions and contacts come from environment variables (`MIN_VERSION_*`, `LATEST_VERSION_*`, `PLAY_STORE_URL`, `APP_STORE_URL`, `SUPPORT_WHATSAPP`, `SUPPORT_EMAIL`, `SUPPORT_PHONE`).
- **Content:** pages (`GET /app/pages/{slug}`, Markdown) and home banners (`GET /app/banners?vendor_type=`), active within their dates. Admins manage them with `GET /admin/pages`, `PUT /admin/pages/{slug}`, `GET/POST/PATCH /admin/banners` (audited). Banner images live under `banners/` in storage.
- **Uploads:** `POST /uploads` (`kind`: avatar, support_photo or prescription; `content_type`) returns a one-use signed upload URL in the private Supabase bucket, under `{folder}/{user uuid}/…`. Files are read through short-lived signed URLs, cached for half their life. Without `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY`, uploads answer 503 and image URLs are null; nothing else breaks.
- **Account (all apps):**
  - `PATCH /auth/me`: name, avatar, phone. A new phone needs the password if the account has one.
  - `POST /auth/password`: change, or set one for an account without a password. Signs out the user's other sessions.
  - `POST /auth/email/change` then `/auth/email/confirm`: the code goes to the new address, and the email changes only once it is entered.
  - `POST /auth/account/delete-code` then `DELETE /auth/account`.
- **Deleting an account:**
  - It is blocked by open orders or jobs, a non-zero wallet, rider earnings or cash owed, or owning a store; the response says which.
  - Personal data (name, email, phone, password, avatar, addresses, favourites, devices, sign-in links) is removed and the account closed. Orders, payments and ledgers stay, linked to an anonymous user. The email address and phone number can be used again.
- **Support tickets:**
  - Customers report a problem with `POST /me/support-tickets` (category, optional order, message, up to 5 photos), and see their tickets with `GET /me/support-tickets[/{id}]`.
  - Support lists them with `GET /admin/support-tickets?status=` and updates them with `PATCH /admin/support-tickets/{id}` (status and resolution; audited). The customer gets a notification when the status changes.
  - Conversation with support comes with chat (3.8).
- **Reorder:** `POST /me/orders/{code}/reorder` returns the items still on sale with options still offered, and lists what could not be added and why. The app loads them into the cart and quotes again at today's prices. Parcels and bookings cannot be reordered.
- **Owner actions:**
  - In Supabase, create a **private** Storage bucket named `uploads`.
  - In Laravel Cloud, add `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` (Supabase → Project Settings → API; the service-role key is a secret, so put it only in Laravel Cloud).
  - Set `SUPPORT_WHATSAPP` (and optionally `SUPPORT_PHONE`).

## Notes from 3.2 (app foundations)

- **Navigation:** Home, Search, Orders, Wallet and Profile tabs (go_router `StatefulShellRoute`, one stack per tab; tapping the current tab returns to its first screen). Search, Orders and Wallet were placeholders until 3.3, 3.5 and 3.6; all three are now built.
- **Sign-up added:** the app had sign-in only, so new customers could not create an account. The customer app now has "Create an account": name, email, Nigerian mobile number, optional referral code and the terms (readable while signed out). The server's code arrives by email and the user goes straight to the code screen. The vendor and rider apps keep sign-in only.
- **Deep links:**
  - `/r/{code}` keeps the referral code for sign-up.
  - `/v/{slug}`, `/p/{id}` and `/o/{code}` already have routes, showing a placeholder until their screens arrive.
  - A link opened while signed out is remembered through splash and sign-in, then opened. Only in-app paths are followed.
  - The Android App Links intent filter is set for `https://wegodeliva.com/{r,v,p,o}/…`.
  - The iOS `FlutterDeepLinkingEnabled` flag is set. Associated Domains needs Xcode on a Mac.
  - **Owner, before launch:** publish `https://wegodeliva.com/.well-known/assetlinks.json` (package name and the release key's SHA-256) and `apple-app-site-association`.
- **Start-up settings** (`GET /app/settings`) load at launch and are cached on the device, so the app opens offline with the last known flags. If the installed version is below the minimum, a full-screen "Update required" with a store link replaces the app. Profile shows "A new version is available" when there is one.
- **Delivery location:**
  - An address chip on Home shows the chosen place.
  - The picker lists saved addresses and offers "Use my current location". Location permission is asked only on that tap. Refusal shows a message and keeps saved addresses usable.
  - The choice is remembered between launches. Without one, the default saved address is used.
  - Adding addresses with pin-drop comes with checkout (3.4).
- **Profile (first part):** name and email, appearance (system, light or dark, remembered), WhatsApp support (number from settings), legal pages from settings, version and sign out.
- **Shared pieces:**
  - `WgdStateView` (loading, empty, error with retry) in the UI package.
  - `KeyValueStore` (shared preferences) for non-secret preferences and caches. Tokens stay in secure storage.
  - `SettingsRepository` with offline fallback.
  - `compareVersions`.
- **Staging address:** the staging flavour now points at the EU Laravel Cloud environment.
- **Test APK:** the new CI job "Customer app APK (staging)" builds `app-staging-release.apk` after the mobile checks pass and attaches it to the run as **wegodeliva-customer-staging-apk** (kept 14 days). It is signed with a debug key: for testing only, never for the store. It installs next to the live app (package `com.wegodeliva.customerapp.staging`).

## Notes from 3.3 (Discover)

- **Backend:**
  - Store and product images are now returned as short-lived signed links: `logo_url`, `cover_url` and `image_urls`, alongside the stored paths.
  - Each page of results is signed in one storage call (`StorageImages::warm`), so a list costs one call instead of one per image.
- **Home:**
  - Address chip, search entry, banner carousel (`GET /app/banners`), store-type tiles, "Featured" and "Open near you", and pull to refresh.
  - The store types and the first page of nearby stores are cached on the device for offline opening.
  - Without a chosen location, Home asks for one.
  - The reorder strip waits for a recent-orders endpoint (3.6).
- **Store-type page:** "Open now", "Top rated" and category filters.
- **Search:** one query across stores and products near the chosen location, with Stores and Products tabs. The last 8 searches are kept on the device.
- **Store page:**
  - Cover, rating, open, busy or closed state, delivery fee and time to the chosen location, and minimum order.
  - A notice when the store is closed, saying whether orders can be scheduled.
  - Menu sections, products with sold-out flags, an info tab (description, address, delivery and pickup, opening hours) and a reviews tab.
  - Save to favourites.
- **Product page:**
  - Images, price with the crossed-out original, and rating.
  - Option groups follow the server's rules: choose 1 (radio), up to N (checkboxes), and required groups are flagged when missing.
  - Quantity and a live total, computed as (price + options) × quantity like the server.
  - Prescription items show a notice (the prescription flow is 3.9).
  - "Add to cart" checks the options, then adds to the cart (3.4).
- **Favourites** (from Profile): saved stores and products. Toggles update at once and fall back to the server's list if saving fails.
- **Deep links:** `/v/{slug}` and `/p/{id}` now open the store and product pages.

## 3.4 notes (as built)

- **Addresses:**
  - Add and edit on a map: the customer moves the map under a fixed pin. Each stop asks the server what is there (`GET /me/places/reverse`), which fills in the street and area unless the customer typed their own, and says which zone and city it falls in.
  - "We don't deliver here yet" when the pin is outside every city; saving is blocked there.
  - The landmark is now **required** (server and app), because riders rely on it.
  - Campus zones can list their halls and buildings (`zones.campus_buildings`, managed in the admin panel in Phase 6). When a campus zone has a list, the app shows a dropdown; otherwise a text field.
  - Search goes through the server (`GET /me/places/autocomplete` and `/me/places/{id}`), so the Google key never ships in the app. The server key is `GOOGLE_MAPS_SERVER_KEY`, limited to Places API (New) and Geocoding API, with a 60-a-minute limit per customer. When search is off or fails, the app says so and offers the map pin.
  - Address list (Profile → My addresses, and from the location sheet): make default, edit, delete.
- **Cart:** one store per cart, kept on the device. The same product with the same options merges into one line (up to 50). Adding from another store asks first and starts a new cart. Note for the store and promo code are kept with the cart.
- **Checkout, three steps:**
  1. Delivery or pickup (as the store allows), the address, and now or scheduled (if the store allows it).
  2. Payment methods from the quote. Those switched off are hidden; unavailable ones show why (wallet too low, too large for pay on delivery). Tip ₦0/100/200/500/other, delivery only.
  3. Review: the server's lines and price breakdown, promo code, note, then "Place order · total".
  - Every price comes from `POST /me/cart/quote`. A refused promo code is removed, the customer is told why, and the cart is priced without it.
  - Placing sends an `Idempotency-Key`; a retry after a network error reuses it, so the order is never made twice.
  - If the price changed (`quote_changed`), the app shows old and new totals and needs a new go-ahead. An expired quote is priced again: same total → placed at once; different total → shown first.
- **Card, transfer and USSD payment:** the app opens the gateway's page in an in-app browser (Custom Tabs / Safari view), then checks with the server when the customer comes back, or when they tap "I've paid — check now". A failed payment can be tried again. `wegodeliva.com/payment/return` reopens the app on that order once App Links are published.
- **Maps keys:** Android reads `GOOGLE_MAPS_ANDROID_KEY` at build time, iOS reads `GOOGLE_MAPS_IOS_KEY` from `ios/Flutter/Secrets.xcconfig` (ignored by git). CI fails if either secret is missing, without printing it. Test APKs are signed with a fixed staging key when `STAGING_KEYSTORE_BASE64` is set; the CI log prints its SHA-1 for the Android key's restrictions.

## 3.5 notes (as built)

- **Orders tab:** Active, Past and Bookings lists (`GET /me/orders?kind=orders|bookings&state=active|past`), a page at a time with "Show more", pull to refresh. Each row shows the store, code, item count, date, total and status.
- **Order details** (`/o/{code}`, also the deep link):
  - Status in plain words (pickup orders say "Ready for pickup" and "Collected"), the estimated time, and a progress bar for food and shop orders.
  - Handover code card (read digit by digit by screen readers).
  - Map with the store and the drop-off while the order is open. The rider's marker comes with rider locations in Phase 5.
  - Rider name and call button once assigned (hidden after the order ends), call the store, the address and note, items with options, the full price breakdown and the status history.
  - Actions: **Pay now** for a card/transfer/USSD order still waiting for payment; **Cancel** with an optional reason while the server allows it (a refusal shows the server's reason and the latest state); **Order again** puts the items still on sale back in the cart at today's prices, asks before replacing another store's cart, and says what was left out; **Report a problem** opens a support ticket about the order; **Rate your order**.
- **Live updates (ADR 0004):**
  - `POST /me/orders/{code}/live` gives the app a 30-minute Supabase Realtime token for that order's private channel `order:{uuid}` only. Finished orders get `409 order_finished`; with Realtime not configured, `503 realtime_unavailable`.
  - Laravel broadcasts `order_updated` (code, status and what changed) from a queued job after the database commit, on every status change and rider assignment. A failed broadcast is logged and never blocks the order.
  - The app reads the order again on each message, renews the token before it runs out, and stops listening when the order ends or the screen closes.
  - **Fallback:** if live updates are off or the channel drops, the app reads the order every 30 seconds while the screen is open, and again whenever the app comes back to the foreground. Push notifications (Phase 2) still arrive; tapping them in the app waits for FCM wiring.
  - The policy that lets a token read only its listed channels is `supabase/migrations/20261227090000_realtime_private_channels.sql`. **Not yet applied to staging** (needs the owner's go-ahead).
- **Rating:** store (with a comment), rider (if there was one) and each item, each once, within the review window. Stars left at zero are not sent.
- **Not in 3.5:** the "order again" strip on Home (built in 3.6 on the existing orders list, no new endpoint needed).

### 3.6 notes (wallet, referrals, profile, inbox, support)

- **Wallet tab:** balance, KYC tier, daily top-up limit, maximum balance and what can still be added today. Tiers below 2 see "higher limits with BVN or NIN are coming soon" (owner decision: no verification provider yet). No withdraw button.
  - History filters: all, money in, money out. Backend: `GET /me/wallet/transactions?direction=credit|debit` (new filter, tested).
  - **Top up:** quick amounts (₦1,000 to ₦10,000) or a custom amount, checked against the minimum and today's allowance; choice of Paystack or Flutterwave when both are on. Shown only when `features.wallet_topups` is on and a gateway is enabled. Sends an idempotency key; opens the gateway page in the in-app browser; confirms with `POST /me/payments/{ref}/verify` on return, on resume or by "I've paid — check now". The gateway's return link (`/payment/return`) goes back to the top-up being paid.
- **Refer and earn** (when `features.referrals` is on): code with copy, share link (system share sheet), how it works, amount earned and the people who joined (waiting / reward paid / no reward).
- **Notifications inbox:** unread count on Profile, list with "Show more", mark all read, and tapping an item marks it read and opens its order or support report.
- **Profile:** edit name, phone (needs the current password when the account has one), photo (upload or remove) and email (code sent to the new address). Set or change password. **Delete account:** explains what happens, lists what blocks it (order in progress, wallet balance), then a code by email; on success the session is cleared locally.
  - **Phone re-confirmation (ADR 0012):** when `phone_confirmation_required` is true, Profile shows a card that opens the confirm-phone dialog.
  - The router now re-runs its sign-in redirect only when the sign-in state changes, not when the user's details change (a profile edit used to bounce the screen).
- **Help and support:** WhatsApp, email, FAQ (the `faq` page), report a problem (category, optional order, message of 10+ characters, up to 5 photos uploaded once to private storage) and my reports with status and support's reply. The order screen's "Report a problem" now opens this form with the order filled in.
- **Help and legal pages** show simple Markdown: headings, bullet and numbered lists, paragraphs and bold.
- **Home "order again" strip:** up to five recent delivered orders, one per store, from `GET /me/orders?kind=orders&state=past`; tapping one uses the same "order again" as the order screen. Hidden when there are none.
- **iOS:** photo library and camera usage descriptions added to `Info.plist`.

### 3.7 notes (parcels and services)

- **Send a parcel** (Home's Parcels tile opens it; `features.parcels`): five steps.
  1. **What:** package type, and optional weight and size, which some operators need.
  2. **Where:** pickup and drop-offs, each a saved address (or a new one) with a contact name, phone and an optional note for the rider. The pickup contact starts as the customer. With `features.multi_stop_parcels`, more drop-offs up to `limits.parcel_max_stops`.
  3. **When and who pays:** now or a chosen time; sender or recipient (the recipient pays cash at drop-off).
  4. **Operator:** `POST /me/parcels/options`, cheapest first; operators that can't take it say why (needs weight or size, closed, can't collect then). One usable operator is chosen for the customer.
  5. **Pay:** `POST /me/parcels/quote`, then the shared review-and-pay step.
- **Book a service:** a service's page shows **Book** instead of Add to cart; the options chosen there go to the booking screen.
  - **When and where:** units (hours, days, months) within the service's minimum and maximum; a 14-day strip and the free times from `GET /catalogue/services/{id}/slots`; at the customer's place (saved or new address, with the call-out fee noted) or the provider's, or a choice when the service allows both; optional promo code.
  - **Pay:** `POST /me/bookings/quote`, then the shared review-and-pay step with a note for the provider and the **cancellation policy** before paying. A time taken meanwhile (`slot_unavailable`) clears the choice and reloads the times.
  - Services landing and provider pages reuse the vendor-type and store screens (services show "per hour / day / month").
- **Shared review-and-pay step** (`checkout/quote_pay.dart`): price breakdown, payment methods with reasons, place with an idempotency key, the "price changed" notice, and a fresh quote when the old one ran out. Gateway payments go to the existing payment screen.
- **Order details:**
  - **Parcels:** package and who pays, each stop with its contact, its code while on the way and a tick when done (codes shown with their stop, not in a separate card).
  - **Bookings:** time and place, the start code to give the provider, "The job is done" and "Something wasn't right" (reason of 5+ characters) when the provider has finished, the automatic confirmation time, and the fee before a late cancel.
- **API:** `GET /app/settings` now also gives `booking_cancellation` (`free_until_hours`, `late_fee_percent`) so the app can show the policy before paying (tested).

### 3.8 notes (chat)

- **Server** (`app/Services/Chat/Chat.php`, `ChatController`): tables `conversations`, `conversation_participants` (who has read up to when) and `messages` (text and/or a photo from the private `chat/` upload folder; removed messages keep their place without content; phone numbers and links are flagged for moderation).
  - **Who chats:** taken from the order, never from the client. Order chats: the customer with the store's members (`order_customer_vendor`) or with the assigned rider (`order_customer_rider`, from assignment; a reassigned rider's old chat turns read-only). Support chats: one person with WeGoDeliva's admins, one open at a time.
  - **When:** order chats are open until 24 h after the order ends, then read-only (`chat_closed`, 409). No rider yet: `chat_no_rider`, 409.
  - **Routes**, the same for each side: customer `/me/chats…`, store `/vendor/chats…`, rider `/rider/chats…`, support `/admin/chats…` (admins only; can close and reopen support chats). `POST chats/order` and `POST chats/support` open or reuse a chat; `GET chats/{id}/messages?before=` pages 30 at a time; `POST …/messages` is rate-limited (20 a minute); `POST …/read` marks read; `POST …/live` gives a pass for the chat's Realtime channel only.
  - **Live and push:** each message is broadcast on `conversation:{uuid}` (`message`, and `read` for read receipts), and pushed to the other side (store members, the rider, or the customer). Customer messages to support go to the admin inbox only. Read and send times keep microseconds, so a reply in the same second still counts as unread.
  - Settings: `CHAT_MAX_LENGTH` (1,000, also in app settings `limits.chat_message_length`), `CHAT_CLOSE_AFTER_HOURS` (24), `CHAT_MESSAGES_PER_MINUTE` (20).
- **Customer app** (`lib/chat/`): chat screen with newest at the bottom, "Show earlier messages", photos, "Seen" on the last message the other side read, and a read-only notice when closed. It is live over Realtime while open (falls back to reading every 10 s). Opened from an order ("Chat with the store / provider / operator", and "Chat with your rider" once assigned), from Help ("Chat with support"), from Profile → Messages (unread counts), and from a chat push.
- **Later:** the store and rider apps' chat screens (Phases 4 and 5, same API), the admin support inbox page and moderation tools (Phase 6, API ready), and hiding the push while that chat is open on screen.

### 3.9 notes (pharmacy prescriptions)

- **Owner decision (ADR 0015):** the customer always approves the pharmacy's price and chooses how to pay before the order is placed; a priced order waits 60 minutes.
- **Server** (`app/Services/Orders/Prescriptions.php`):
  - `POST /me/prescriptions` (idempotent): an open pharmacy, 1–3 files from the private `prescriptions/` upload folder, optional items (prescription-only items allowed), delivery or pickup, a note. The order waits in `awaiting_review` with no payment method, a zero subtotal and the quoted delivery fee.
  - `POST /vendor/orders/{code}/price`: the pharmacy's lines (its products, or named items, which are VAT-exempt) and a note. The order moves to `awaiting_payment`. The vendor order list has a `review` tab.
  - `POST /me/orders/{code}/approve-price` with a payment method: takes stock; wallet pays at once; pay on delivery is placed; card, transfer and USSD go on to the usual `/pay` flow. `price_expired` (409) after the window.
  - Timeouts (in `orders:monitor`): no price after `PRESCRIPTION_REVIEW_TIMEOUT_MINUTES` (60), or not approved and paid within `PRESCRIPTION_APPROVE_WINDOW_MINUTES` (60) of pricing. Pushes: "Prescription sent" and "Review and pay" to the customer, a new-order alert to the pharmacy. `PRESCRIPTIONS_ENABLED`, `PRESCRIPTION_MAX_FILES` (3, also in app settings).
  - Order details carry `prescription`: signed file links, whether priced, the pharmacy's note, the deadlines, and the payment options while waiting for approval.
- **Customer app** (`lib/prescriptions/`): "Have a prescription?" on pharmacy store pages and "Order with a prescription" on prescription-only items open the form (photos from the camera or gallery, delivery address or pickup, a note). The order screen shows the prescription card: waiting for the pharmacy (no prices yet), then "Review and pay" with the note, the deadline and payment methods.
- **Later:** the pharmacy's pricing screen (Phase 4, API ready), PDF upload from the app (the server accepts PDFs; the app sends photos), and coupons and tips on prescription orders.

