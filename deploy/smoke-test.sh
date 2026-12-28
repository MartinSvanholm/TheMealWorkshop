#!/usr/bin/env bash
# Checks that a running environment works end to end: smoke-test.sh <url> <functions key>
# Uses the seeded test user. APP_HOST, if set, is sent as the host name. With STUDIO_PASSWORD it checks
# Studio too; `off` means it must open without one.
set -euo pipefail

url=${1:?} functions_key=${2:?}
request() { curl --silent --show-error --max-time 30 --header "Host: ${APP_HOST:-${url#*//}}" "$@"; }
code() { request --output /dev/null --write-out '%{http_code}' "$@"; }
check() { # check <what> <expected> <actual>
  [ "$2" = "$3" ] || { echo "FAILED $1: expected '$2', got '$3'"; exit 1; }
  echo "ok     $1"
}

# The Functions host is the last thing to start.
for _ in $(seq 40); do
  [ "$(code "$url/functions/api/DeleteAccount" --request POST || true)" = 401 ] && break
  sleep 3
done
check "functions reject a call without the key" 401 "$(code "$url/functions/api/DeleteAccount" --request POST)"
check "functions accept the key" 400 \
  "$(code "$url/functions/api/DeleteAccount" --request POST --header "x-functions-key: $functions_key")"

check "the app loads" 200 "$(code "$url/")"
check "a page inside the app loads" 200 "$(code "$url/reset-password")"
check "the app runs as Development" Development \
  "$(request --head "$url/" | tr -d '\r' | sed -n 's/^blazor-environment: //Ip')"
check "a missing framework file is a 404" 404 "$(code "$url/_framework/nope.js")"
for name in 146.dev studio.dev; do
  check "$name.måltidsværk.dk leads to maaltidsvaerk.dk" "http://$name.maaltidsvaerk.dk/mail/?a=1" \
    "$(curl --silent --max-time 30 --header "Host: $name.xn--mltidsvrk-52ar.dk" --output /dev/null \
      --write-out '%{redirect_url}' "$url/mail/?a=1")"
done
key=$(request "$url/appsettings.Development.json" | jq -er .Supabase.key)

session=$(request "$url/auth/v1/token?grant_type=password" --header "apikey: $key" \
  --header 'Content-Type: application/json' --data '{"email":"test@test.com","password":"tester"}')
token=$(jq -r '.access_token // empty' <<< "$session")
user=$(jq -r '.user.id // empty' <<< "$session")
check "the seeded user can log in" yes "$([ -n "$token" ] && echo yes || echo "no: $(jq -c 'del(.access_token)' <<< "$session")")"

auth=(--header "apikey: $key" --header "Authorization: Bearer $token")
check "the database has the seeded meals" true \
  "$(request "$url/rest/v1/meals?select=id,name" "${auth[@]}" | jq 'type == "array" and length > 2')"
check "picture upload works" 200 "$(printf 'x' | code "$url/storage/v1/object/meal-import-pictures/$user/smoke/$RANDOM.jpg" \
  "${auth[@]}" --header 'Content-Type: image/jpeg' --data-binary @-)"

check "a password reset is accepted" 200 "$(code "$url/auth/v1/recover" --header "apikey: $key" \
  --header 'Content-Type: application/json' --header "redirect_to: http://${APP_HOST:-${url#*//}}/reset-password" \
  --data '{"email":"test@test.com"}')"
sleep 2
mail=$(request "$url/mail/api/v1/message/latest")
check "the reset email uses our template" "Reset your password for The Meal Workshop" "$(jq -r .Subject <<< "$mail")"
check "the reset link returns to the app" yes "$(jq -r .HTML <<< "$mail" | grep -q 'reset-password' && echo yes || echo no)"

if [ -n "${STUDIO_PASSWORD:-}" ]; then
  host=${APP_HOST:-${url#*//}}
  studio() { curl --silent --show-error --max-time 30 --header "Host: studio.$host" "$@"; }
  check "/studio leads to Studio" "http://studio.$host/" \
    "$(request --output /dev/null --write-out '%{redirect_url}' "$url/studio")"
  login=()
  if [ "$STUDIO_PASSWORD" != off ]; then
    check "Studio asks for a password" 401 "$(studio --output /dev/null --write-out '%{http_code}' "$url/")"
    login=(--user "supabase:$STUDIO_PASSWORD")
  fi
  for _ in $(seq 20); do
    studio --fail --output /dev/null "${login[@]}" "$url/api/platform/profile" 2> /dev/null && break
    sleep 3
  done
  check "Studio reaches the database" true "$(studio "${login[@]}" "$url/api/platform/pg-meta/default/query" \
    --header 'Content-Type: application/json' --data '{"query":"select count(*) > 2 as ok from public.meals"}' | jq -c '.[0].ok? // .')"
fi
echo "All checks passed"
