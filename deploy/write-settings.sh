#!/bin/sh
# Runs when the web container starts: writes the app's settings and the Studio password from the environment.
# The browser downloads the settings, so only the public anon key may go in them (SEC-01).
set -eu

: "${APP_URL:?must be set}" "${ANON_KEY:?must be set}" "${STUDIO_PASSWORD:?must be set}" "${APP_ENVIRONMENT:?must be set}"

cat > /usr/share/nginx/html/appsettings.$APP_ENVIRONMENT.json <<EOF
{
  "Supabase": { "url": "$APP_URL", "key": "$ANON_KEY" },
  "MealImportFunction": { "url": "$APP_URL/functions", "key": "${FUNCTIONS_KEY:-}" }
}
EOF

# Without this header the published app starts as Production.
echo "add_header Blazor-Environment $APP_ENVIRONMENT;" > /etc/nginx/app-environment.conf

# The mailbox and the way to Studio exist only in test environments. nginx.conf includes this file in the app's address.
if [ "$APP_ENVIRONMENT" = Development ]; then
  cat > /etc/nginx/test-tools.conf <<'EOF'
# Every email the environment sends ends up here instead of in a real inbox.
location /mail/ {
    set $upstream http://mailpit:8025;
    proxy_pass $upstream;
}
# Studio can't run under a path, so this only sends you to its own address.
location ~ ^/studio/?$ {
    return 302 http://studio.$http_host/;
}
EOF
else
  : > /etc/nginx/test-tools.conf
  [ "$STUDIO_PASSWORD" != off ] || { echo "Studio needs a password in $APP_ENVIRONMENT" >&2; exit 1; }
fi

# nginx.conf includes this file. The password can only be left out on purpose, with the value `off`.
if [ "$STUDIO_PASSWORD" = off ]; then
  echo 'auth_basic off;' > /etc/nginx/studio-auth.conf
else
  printf 'supabase:{PLAIN}%s\n' "$STUDIO_PASSWORD" > /etc/nginx/studio.htpasswd
  printf 'auth_basic "Supabase Studio";\nauth_basic_user_file /etc/nginx/studio.htpasswd;\n' > /etc/nginx/studio-auth.conf
fi
