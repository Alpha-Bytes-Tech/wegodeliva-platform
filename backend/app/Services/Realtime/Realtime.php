<?php

namespace App\Services\Realtime;

use App\Exceptions\ApiException;
use App\Models\User;
use Firebase\JWT\JWT;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Log;
use Throwable;

/**
 * Supabase Realtime (ADR 0004). Laravel is the only sender: it broadcasts on private channels
 * with the service-role key, and gives each app a short-lived token naming the channels it may
 * read. The RLS policy on realtime.messages (supabase/migrations) checks that list.
 */
class Realtime
{
    public function enabled(): bool
    {
        return filled(config('wegodeliva.realtime.url'))
            && filled(config('wegodeliva.realtime.anon_key'))
            && filled(config('wegodeliva.realtime.jwt_secret'));
    }

    /**
     * What an app needs to subscribe to the given channels: the Realtime address, the public
     * key and a token that allows those channels only.
     *
     * @param  list<string>  $topics
     * @return array{url: string, anon_key: string, token: string, topics: list<string>, expires_at: string}
     */
    public function access(User $user, array $topics): array
    {
        if (! $this->enabled()) {
            throw new ApiException('realtime_unavailable', 503);
        }
        $now = now();
        $expires = $now->copy()->addMinutes((int) config('wegodeliva.realtime.token_ttl_minutes'));
        $token = JWT::encode([
            'iss' => 'wegodeliva',
            'sub' => $user->uuid,
            'aud' => 'authenticated',
            'role' => 'authenticated',
            'iat' => $now->getTimestamp(),
            'exp' => $expires->getTimestamp(),
            'channels' => $topics,
        ], (string) config('wegodeliva.realtime.jwt_secret'), 'HS256');

        return [
            'url' => rtrim((string) config('wegodeliva.realtime.url'), '/').'/realtime/v1',
            'anon_key' => (string) config('wegodeliva.realtime.anon_key'),
            'token' => $token,
            'topics' => $topics,
            'expires_at' => $expires->toIso8601String(),
        ];
    }

    /**
     * Sends one message on a private channel. A failure is logged, never thrown: the apps
     * also refresh on their own, so a lost broadcast only delays an update.
     *
     * @param  array<string, mixed>  $payload
     */
    public function broadcast(string $topic, string $event, array $payload): bool
    {
        $url = config('wegodeliva.realtime.url');
        $key = config('wegodeliva.realtime.service_key');
        if (blank($url) || blank($key)) {
            return false;
        }

        try {
            $response = Http::timeout((int) config('wegodeliva.realtime.timeout_seconds'))
                ->withHeaders(['apikey' => (string) $key])
                ->withToken((string) $key)
                ->post(rtrim((string) $url, '/').'/realtime/v1/api/broadcast', [
                    'messages' => [['topic' => $topic, 'event' => $event, 'payload' => $payload, 'private' => true]],
                ]);
        } catch (Throwable $e) {
            Log::warning('Realtime broadcast failed', ['topic' => $topic, 'event' => $event, 'error' => $e->getMessage()]);

            return false;
        }
        if ($response->failed()) {
            Log::warning('Realtime broadcast refused', ['topic' => $topic, 'event' => $event, 'status' => $response->status()]);

            return false;
        }

        return true;
    }

    /** The channel an order's updates go out on. */
    public static function orderTopic(string $orderUuid): string
    {
        return "order:{$orderUuid}";
    }
}
