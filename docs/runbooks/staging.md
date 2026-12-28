# Staging: Laravel Cloud + Supabase + Vercel

Owner steps to bring up staging (Phase 1 "done" = staging reachable). Nothing here costs money on
the free plans named; stop and ask before choosing any paid option.

## 1. Supabase (done 2026-11-16)
Project `WeGoDeliva` (ref `ydoczmolxngbrlkervbs`, eu-central-1, free plan). Prepared by
`supabase/migrations/20261116142353_lock_down_public_schema_for_laravel.sql`:
public tables are not exposed to the Data API, RLS is switched on for every new table, and
PostGIS is installed in the `extensions` schema. Laravel creates its own tables on first deploy.

Connection values for Laravel, from Supabase → project → **Connect** → **Session pooler**
(the direct `db.<ref>.supabase.co` host may be IPv6-only and unreachable):

| Laravel variable | Value |
| --- | --- |
| `DB_HOST` | the session pooler host shown (`aws-…-eu-central-1.pooler.supabase.com`) |
| `DB_PORT` | `5432` |
| `DB_DATABASE` | `postgres` |
| `DB_USERNAME` | `postgres.ydoczmolxngbrlkervbs` |
| `DB_PASSWORD` | the database password (Project Settings → Database → reset it if unknown) |
| `DB_SSLMODE` | `require` |
| `DB_SEARCH_PATH` | `public,extensions` (the default; set it explicitly anyway) |

## 2. Laravel Cloud (API) (done 2026-11-18)
Live at `https://wegodeliva-platform-eu-production-q1ab72.laravel.cloud` (EU environment, from
2026-11-24; owner decision: all settings and deployments go here). Health: `/api/v1/health/ready`.
The first environment (`wegodeliva-platform-production-p9jmsm.laravel.cloud`, US East) is retired:
nothing points at it any more.

1. New application → GitHub `Alpha-Bytes-Tech/wegodeliva-platform`, branch `main`. Cloud detects
   the monorepo: choose **`backend`** as the root directory. PHP 8.3.
2. Do **not** add a Laravel Cloud database or cache (paid); Supabase is the database.
3. Environment variables. Laravel Cloud did **not** inject `APP_KEY` for us: generate one with
   `php artisan key:generate --show` in the **Commands** tab and add it as `APP_KEY=base64:…`.
   Values are read like a `.env` file, so use letters and digits only for passwords: `#` starts a
   comment and `$` is expanded (this broke the first `DB_PASSWORD` and `SUPER_ADMIN_PASSWORD`).
   ```
   APP_KEY=base64:…
   APP_ENV=staging
   APP_DEBUG=false
   APP_URL=<the app URL Laravel Cloud shows>
   DB_CONNECTION=pgsql
   (DB_* from section 1)
   CACHE_STORE=database
   QUEUE_CONNECTION=database
   SESSION_DRIVER=array
   LOG_LEVEL=info
   SUPER_ADMIN_NAME=…
   SUPER_ADMIN_EMAIL=…
   SUPER_ADMIN_PHONE=+234…
   SUPER_ADMIN_PASSWORD=… (12+ characters; delete the line after the first deploy)
   (MAIL_* from section 4)
   ```
   `MAIL_MAILER=log` is of little use here: the log mailer writes at debug level (hidden by
   `LOG_LEVEL=info`), and output from the Commands tab and queue workers did not appear in the
   Monitoring → Logs viewer. Set up the email provider (section 4) before relying on codes.
4. Deploy commands: `php artisan migrate --force` then `php artisan db:seed --force`
   (seeders are idempotent).
5. **Queue worker (required):** Environment → App cluster → background processes → New: connection
   `database`, queue `default`, sleep `3`, backoff `10`, tries `3`, max time `3600`, 1 process. Do not
   add a worker cluster or managed queue (extra compute). Without a worker, OTP emails stay queued.
6. Check `https://<app URL>/api/v1/health/ready` returns 200.

### Locked-out admin
Set `SUPER_ADMIN_PASSWORD` to the new password (letters and digits), save, redeploy, then in the
Commands tab run `php artisan admin:reset-password <email> --from-env`. It signs the account out
everywhere and writes the audit log. Delete `SUPER_ADMIN_PASSWORD` again afterwards. On a machine
with a terminal, run it without `--from-env` and it asks for the password instead.

### Demo stores for testing (staging only)
`php artisan demo:seed` creates five test stores around Yaba and UNILAG, open all day: Demo Kitchen
(food, with required and optional extras), Demo Grocery (stock counts), Demo Pharmacy (one
prescription-only item), Demo Home Services (hourly cleaning, fixed-price haircut) and Demo Parcels
(rates for every package type). It also adds one owner account and two riders, kept offline so the
dispatcher never offers them jobs. The accounts use the reserved `.test` domain and toll-free 0800
numbers, so no email or call reaches anyone. Running it again updates what it made.

Until the vendor and rider apps exist, `php artisan demo:advance <order code>` plays the store and
the rider for an order at a demo store: it takes the next step (accept, ready, rider takes the
job, picked up, each drop-off, delivered; prices a prescription; confirms, starts and completes a
booking). Add `--all` to keep going until the order is finished or waiting on the customer. It
goes through the same code the apps will, so pushes, live updates and money move as for real.

Both commands refuse to run unless `DEMO_DATA_ENABLED=true` is set. **Never set it on
production.** Run them from the Commands tab, then remove the stores before launch (Phase 7).

### Push notifications (staging)

Two halves, both kept out of the repository:

1. **Server**: the Firebase service-account key, base64-encoded, in Laravel Cloud as
   `FIREBASE_CREDENTIALS_BASE64`. Check it from the Commands tab without printing it:
   `php artisan tinker --execute='$v = (string) config("services.fcm.credentials"); $c = json_decode(base64_decode($v), true); echo strlen($v), " ", $c["project_id"] ?? "not readable";'`
2. **App**: in the Firebase console (project settings → Your apps → Add app → Android), add
   `com.wegodeliva.customerapp.staging`, download its `google-services.json`, and save the
   whole file's contents as the GitHub secret `GOOGLE_SERVICES_JSON_CUSTOMER_STAGING`. CI
   checks the package name and writes it into the staging build; without it the APK still
   builds, with push off (the log says so).

On the phone, push starts after sign-in: Android 13+ asks for permission then. Tapping a push
opens the order, chat or support ticket it is about.

### Card payments (staging)

Gateway keys are in Laravel Cloud (see section 2). Two more settings:

1. **Return to the app.** Until `assetlinks.json` is published on wegodeliva.com, the gateway
   returns the customer to this API's own page, whose button opens the app:
   `PAYMENT_CALLBACK_URL=https://wegodeliva-platform-eu-production-q1ab72.laravel.cloud/payment/return`
   and `PAYMENT_RETURN_APP_PACKAGE=com.wegodeliva.customerapp.staging`. Redeploy after setting them.
2. **Webhooks.** In each gateway's dashboard, test mode, set the webhook URL to
   `https://wegodeliva-platform-eu-production-q1ab72.laravel.cloud/api/v1/webhooks/paystack`
   (or `/webhooks/flutterwave`). Without it the server learns of a payment only when the app
   asks, or when the payment timeout re-checks it.

Paystack test card: `4084 0840 8408 4081`, any future expiry, CVV `408`, PIN `0000`, OTP `123456`.

### Later
- Done 2026-11-24: the app now runs in the EU environment, next to the database (eu-central-1).
- Scale to zero is on: fine for staging; turn it off for launch.

## 3. Vercel (admin panel)
Project `wegodeliva-platform`: root directory `web`, framework Next.js, Node 22 (set 2026-11-16).
`API_BASE_URL=https://wegodeliva-platform-eu-production-q1ab72.laravel.cloud/api/v1` (Production and
Preview; set 2026-11-18, moved to the EU environment 2026-11-24). Admin panel: `https://wegodeliva-platform.vercel.app` (behind Vercel
Authentication). The project must not hold Supabase or database secrets.

## 4. Transactional email (OTP codes)
Free options (check the provider's pricing page before signing up; limits change):
- **Brevo** — free plan, about 300 emails/day, SMTP included; free emails carry a Brevo logo.
- **Resend** — free plan, about 3,000/month capped at 100/day, one domain; SMTP or API.

Use a sending subdomain (`mail.wegodeliva.com`) so the root domain's existing DNS is untouched.

Brevo setup:
1. Sign up at brevo.com (company: Alpha Bytes Technologies Ltd).
2. Senders, Domains & Dedicated IPs → **Domains** → add `mail.wegodeliva.com`; add the DNS records
   it shows (DKIM, Brevo code, DMARC) at the wegodeliva.com DNS host; wait for "Authenticated".
3. Senders → add `no-reply@mail.wegodeliva.com`.
4. SMTP & API → **SMTP** → generate an SMTP key.
5. In Laravel Cloud:
   ```
   MAIL_MAILER=smtp
   MAIL_HOST=smtp-relay.brevo.com
   MAIL_PORT=587
   MAIL_SCHEME=smtp
   MAIL_USERNAME=<the SMTP login Brevo shows>
   MAIL_PASSWORD=<the SMTP key>
   MAIL_FROM_ADDRESS=no-reply@mail.wegodeliva.com
   MAIL_FROM_NAME=WeGoDeliva
   ```
Resend uses the same shape: host `smtp.resend.com`, port 587, username `resend`, password = API key.
