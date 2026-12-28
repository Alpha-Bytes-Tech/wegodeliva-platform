<?php

it('sends an Android phone back to the configured app', function () {
    config(['wegodeliva.payments.return_app_package' => 'com.wegodeliva.customerapp.staging']);

    $response = $this->withHeader('User-Agent', 'Mozilla/5.0 (Linux; Android 15; Pixel 8) Chrome/131.0 Mobile')
        ->get('/payment/return?trxref=ref_123&reference=ref_123');

    $response->assertOk()
        ->assertSee('Back to WeGoDeliva')
        ->assertSee('intent://app/payment/return#Intent;scheme=wegodeliva;package=com.wegodeliva.customerapp.staging;end', false)
        ->assertSee('window.location.replace', false)
        ->assertHeader('X-Robots-Tag', 'noindex')
        ->assertHeader('Referrer-Policy', 'no-referrer');
    expect($response->headers->get('Cache-Control'))->toContain('no-store');
});

it('uses the app link scheme on an iPhone, without opening it automatically', function () {
    $this->withHeader('User-Agent', 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Mobile/15E148')
        ->get('/payment/return')
        ->assertOk()
        ->assertSee('href="wegodeliva://app/payment/return"', false)
        ->assertDontSee('intent://', false)
        ->assertDontSee('window.location.replace', false);
});

it('shows nothing from the gateway query string', function () {
    $this->get('/payment/return?reference=<script>alert(1)</script>&status=successful')
        ->assertOk()
        ->assertDontSee('alert(1)', false)
        ->assertDontSee('successful');
});

it('defaults to the production app', function () {
    $this->withHeader('User-Agent', 'Mozilla/5.0 (Linux; Android 15)')
        ->get('/payment/return')
        ->assertSee('package=com.wegodeliva.customerapp;end', false);
});
