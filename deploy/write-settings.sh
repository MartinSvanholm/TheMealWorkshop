#!/bin/sh
# Runs when the web container starts: writes the app's settings and the Studio password from the environment.
# The browser downloads the settings, so only the public anon key may go in them (SEC-01).
set -eu

: "${APP_URL:?must be set}" "${ANON_KEY:?must be set}" "${STUDIO_PASSWORD:?must be set}"

cat > /usr/share/nginx/html/appsettings.Development.json <<EOF
{
  "Supabase": { "url": "$APP_URL", "key": "$ANON_KEY" },
  "MealImportFunction": { "url": "$APP_URL/functions", "key": "${FUNCTIONS_KEY:-}" }
}
EOF

printf 'supabase:{PLAIN}%s\n' "$STUDIO_PASSWORD" > /etc/nginx/studio.htpasswd
