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

# nginx.conf includes this file. The password can only be left out on purpose, with the value `off`.
if [ "$STUDIO_PASSWORD" = off ]; then
  echo 'auth_basic off;' > /etc/nginx/studio-auth.conf
else
  printf 'supabase:{PLAIN}%s\n' "$STUDIO_PASSWORD" > /etc/nginx/studio.htpasswd
  printf 'auth_basic "Supabase Studio";\nauth_basic_user_file /etc/nginx/studio.htpasswd;\n' > /etc/nginx/studio-auth.conf
fi
