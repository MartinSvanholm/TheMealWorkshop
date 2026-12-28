#!/usr/bin/env bash
# Creates, updates and removes environments of the whole app on the home server, through Dokploy's API.
# .github/workflows/dev-environments.yml runs it; it also works by hand on a machine in the Tailscale network.
#
#   environment.sh up <name> <branch> [--fresh]   deploy a branch; --fresh empties the database first
#   environment.sh down <name>                    remove a pr-* environment and all its data
#   environment.sh env <host>                     print a new set of variables, Studio included (used by the CI test)
#
# up and down need DOKPLOY_URL, DOKPLOY_API_KEY and DOKPLOY_ENVIRONMENT_ID. up also needs APP_BASE_DOMAIN, and takes
# an optional ANTHROPIC_API_KEY for meal import from pictures.
set -euo pipefail

REPO_URL="https://github.com/MartinSvanholm/TheMealWorkshop.git"
DEPLOY_TIMEOUT_SECONDS=1800

die() { echo "Error: $*" >&2; exit 1; }

# api GET <procedure> <query> | api POST <procedure> <json>
api() {
  local method=$1 procedure=$2 data=${3:-} body status
  body=$(mktemp)
  # The key and the body go through stdin and a file, so they never show up in the process list.
  local args=(--silent --show-error --max-time 60 --output "$body" --write-out '%{http_code}' --config -)
  if [ "$method" = GET ]; then
    args+=(--get --data "$data")
  else
    printf '%s' "$data" > "$body.in"
    args+=(--header 'Content-Type: application/json' --data-binary "@$body.in")
  fi
  status=$(printf 'header = "x-api-key: %s"\n' "$DOKPLOY_API_KEY" | curl "${args[@]}" "$DOKPLOY_URL/api/$procedure") || status=000
  rm -f "$body.in"
  if [ "${status:0:1}" != 2 ]; then
    # Only the message: other fields can repeat the input, which holds secrets.
    echo "Dokploy answered $status to $procedure: $(jq -r '.message? // empty' "$body" 2>/dev/null)" >&2
    rm -f "$body"
    return 1
  fi
  cat "$body"
  rm -f "$body"
}

base64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# A Supabase API key: a JWT for the role, signed with the environment's own secret, valid for ten years.
jwt() {
  local role=$1 secret=$2 now unsigned
  now=$(date +%s)
  unsigned="$(printf '{"alg":"HS256","typ":"JWT"}' | base64url).$(
    printf '{"role":"%s","iss":"supabase","iat":%d,"exp":%d}' "$role" "$now" $((now + 315360000)) | base64url)"
  printf '%s.%s' "$unsigned" "$(printf '%s' "$unsigned" | openssl dgst -sha256 -hmac "$secret" -binary | base64url)"
}

# Prints the variables docker-compose.yml needs. Values already in $2 (the current variables) are kept, because the
# database remembers the password it was created with. $3 is the compose profile to run: studio or nothing.
# ALIAS_HOST is the same name under måltidsværk.dk, which nginx.conf redirects. On another domain it equals APP_HOST.
variables() {
  local host=$1 current=${2:-} profile=${3:-}
  keep() {
    local value
    value=$(sed -n "s/^$1=//p" <<< "$current" | head -n 1)
    printf '%s' "${value:-$(openssl rand -hex 32)}"
  }
  local jwt_secret
  jwt_secret=$(keep JWT_SECRET)
  cat <<EOF
APP_HOST=$host
ALIAS_HOST=${host/%maaltidsvaerk.dk/xn--mltidsvrk-52ar.dk}
STUDIO_HOST=studio.$host
COMPOSE_PROFILES=$profile
POSTGRES_PASSWORD=$(keep POSTGRES_PASSWORD)
JWT_SECRET=$jwt_secret
ANON_KEY=$(jwt anon "$jwt_secret")
SERVICE_ROLE_KEY=$(jwt service_role "$jwt_secret")
FUNCTIONS_KEY=$(keep FUNCTIONS_KEY)
FUNCTIONS_MASTER_KEY=$(keep FUNCTIONS_MASTER_KEY)
STUDIO_PASSWORD=${STUDIO_PASSWORD:-$(keep STUDIO_PASSWORD)}
PG_META_CRYPTO_KEY=$(keep PG_META_CRYPTO_KEY)
ANTHROPIC_API_KEY=${ANTHROPIC_API_KEY:-}
EOF
}

require_dokploy() {
  : "${DOKPLOY_URL:?}" "${DOKPLOY_API_KEY:?}" "${DOKPLOY_ENVIRONMENT_ID:?}"
  [[ $1 =~ ^(dev|pr-[0-9]+)$ ]] || die "the name must be dev or pr-<number>, not '$1'"
}

# With the domain dev.example.dk: dev.example.dk itself and 146.dev.example.dk. sslip.io takes the first four numbers in
# a name as the IP, so there a PR number may not be right before the IP: mealworkshop-pr-146-app.100.1.2.3.sslip.io.
hostname_for() {
  case $APP_BASE_DOMAIN in
    *.sslip.io) echo "mealworkshop-$1$([ "$1" = dev ] || echo -app).$APP_BASE_DOMAIN" ;;
    *) [ "$1" = dev ] && echo "$APP_BASE_DOMAIN" || echo "${1#pr-}.$APP_BASE_DOMAIN" ;;
  esac
}

find_compose() {
  local environment
  environment=$(api GET environment.one "environmentId=$DOKPLOY_ENVIRONMENT_ID") || return 1
  jq -r --arg name "$1" '[.compose[] | select(.name == $name)][0].composeId // empty' <<< "$environment"
}

up() {
  # Test data behind Tailscale, so Studio opens without a password.
  local STUDIO_PASSWORD=off
  local name=$1 branch=$2 fresh=false profile='' id current created title before deadline status last=''
  [ "${3:-}" = --fresh ] && fresh=true
  [ "$name" = dev ] && profile=studio
  require_dokploy "$name"
  : "${APP_BASE_DOMAIN:?}"

  id=$(find_compose "$name")
  if [ -z "$id" ]; then
    echo "Creating environment $name"
    created=$(api POST compose.create "$(jq -n --arg name "$name" --arg environment "$DOKPLOY_ENVIRONMENT_ID" \
      '{name: $name, appName: "mealworkshop-\($name)", environmentId: $environment, composeType: "docker-compose"}')")
    id=$(jq -r .composeId <<< "$created")
  fi

  current=$(api GET compose.one "composeId=$id" | jq -r '.env // ""')
  api POST compose.update "$(variables "$(hostname_for "$name")" "$current" "$profile" | jq -Rs \
    --arg id "$id" --arg url "$REPO_URL" --arg branch "$branch" \
    '{composeId: $id, sourceType: "git", customGitUrl: $url, customGitBranch: $branch,
      composePath: "deploy/docker-compose.yml", autoDeploy: false, env: .}')" > /dev/null

  # Dokploy renames a deployment to its commit message when it finishes, so recognise ours by its id being new.
  before=$(api GET deployment.allByCompose "composeId=$id" | jq -c '[.[].deploymentId]')
  title="$branch ${GITHUB_SHA:-manual}"
  api POST compose.deploy "$(jq -n --arg id "$id" --arg title "$title" --argjson fresh "$fresh" \
    '{composeId: $id, title: $title, freshVolumes: $fresh}')" > /dev/null
  echo "Deploying $branch to $name. The full log is in Dokploy."

  deadline=$(($(date +%s) + DEPLOY_TIMEOUT_SECONDS))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    sleep "${POLL_SECONDS:-10}"
    # One failed poll isn't a failed deploy.
    status=$(api GET deployment.allByCompose "composeId=$id" \
      | jq -r --argjson before "$before" \
        '[.[] | select(.deploymentId as $d | $before | index($d) | not)][0].status // "queued"') || continue
    [ "$status" = "$last" ] || echo "Status: $status"
    last=$status
    case $status in
      done) echo "Environment $name is ready at http://$(hostname_for "$name")"; return ;;
      error | cancelled) die "the deploy of $name ended as '$status'; see its log in Dokploy" ;;
    esac
  done
  die "the deploy of $name didn't finish in $((DEPLOY_TIMEOUT_SECONDS / 60)) minutes"
}

down() {
  local name=$1 id
  require_dokploy "$name"
  [ "$name" != dev ] || die "dev is permanent; remove it in Dokploy if you mean it"
  id=$(find_compose "$name")
  if [ -z "$id" ]; then
    echo "Environment $name doesn't exist"
    return
  fi
  api POST compose.delete "$(jq -n --arg id "$id" '{composeId: $id, deleteVolumes: true}')" > /dev/null
  echo "Removed environment $name"
}

case "${1:-}" in
  up) [ $# -ge 3 ] || die "usage: environment.sh up <name> <branch> [--fresh]"; up "$2" "$3" "${4:-}" ;;
  down) [ $# -eq 2 ] || die "usage: environment.sh down <name>"; down "$2" ;;
  env) [ $# -eq 2 ] || die "usage: environment.sh env <host>"; variables "$2" "" studio ;;
  *) die "usage: environment.sh up|down|env ..." ;;
esac
