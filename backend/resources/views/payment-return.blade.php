<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Back to WeGoDeliva</title>
<style>
  :root { color-scheme: light dark; }
  body { margin: 0; min-height: 100vh; display: flex; align-items: center; justify-content: center;
         font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
         background: #0B1220; color: #FFFFFF; text-align: center; }
  main { padding: 32px 24px; max-width: 420px; }
  h1 { font-size: 1.5rem; margin: 0 0 12px; }
  p { font-size: 1rem; line-height: 1.5; margin: 0 0 28px; color: #D5DAE3; }
  a.button { display: inline-block; min-height: 48px; line-height: 48px; padding: 0 28px;
             border-radius: 24px; background: #FF6B1A; color: #0B1220; font-weight: 700;
             font-size: 1rem; text-decoration: none; }
  small { display: block; margin-top: 24px; color: #9AA3B2; font-size: 0.875rem; }
</style>
</head>
<body>
<main>
  <h1>Return to the app</h1>
  <p>Go back to WeGoDeliva to see whether your payment went through. The app checks with us straight away.</p>
  <a class="button" id="back" href="{{ $link }}">Back to WeGoDeliva</a>
  <small>If nothing happens, close this page and open the app.</small>
</main>
@if ($android)
<script>
  // Opens the app straight away where the browser allows it; the button is there if not.
  window.location.replace(document.getElementById('back').href);
</script>
@endif
</body>
</html>
