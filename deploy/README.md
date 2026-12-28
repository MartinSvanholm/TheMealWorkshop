# Self-hosted environments

The whole app (web, Supabase, Functions) on one home server, run by [Dokploy](https://dokploy.com). For testing only:
production runs on Azure and hosted Supabase. Reachable only inside the Tailscale network.

| Environment | Created and updated by | Data |
|---|---|---|
| `dev` | every push to `dev` | kept between deploys |
| `pr-<number>` | every push to a `project/*` branch with an open PR to `dev`; removed when the PR closes | fresh test data on every deploy |

`.github/workflows/dev-environments.yml` does this with `deploy/environment.sh`. An environment is at
`http://mealworkshop-<name>.<server Tailscale IP>.sslip.io`, and everything it runs shares that address:

| Path | What |
|---|---|
| `/` | the web app. Log in as `test@test.com` / `tester` |
| `/mail/` | the mailbox that catches every email the environment sends |
| `/studio` | sends you to Supabase Studio (`dev` only, see below) |
| `/auth/v1/`, `/rest/v1/`, `/storage/v1/` | Supabase |
| `/functions/api/` | the Azure Functions |

`dev` also has **Supabase Studio**, the database admin page, at `http://mealworkshop-dev-studio.<server Tailscale IP>.sslip.io`.
The username is `supabase`; the password is `STUDIO_PASSWORD` in the app's Environment tab in Dokploy. PR environments
leave it out to save memory. For one that needs it, set `COMPOSE_PROFILES=studio` in that tab and deploy it there; the
next push to the PR turns it off again.

Realtime and Edge Functions are left out: the app doesn't use them.

## Set up once

1. Dokploy: open the environment that should hold these apps. Its id is in the page address, after `environment`.
2. Dokploy: create an API key in your profile.
3. Tailscale: create an OAuth client with the **Auth Keys: Write** scope and the tag `tag:ci`.
4. GitHub, **Settings > Secrets and variables > Actions**:

| Kind | Name | Value |
|---|---|---|
| Secret | `HOME_SERVER_IP` | the server's Tailscale IP |
| Secret | `DOKPLOY_API_KEY` | from step 2 |
| Secret | `TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET` | from step 3 |
| Secret | `DEV_ANTHROPIC_API_KEY` | optional: meal import from pictures |
| Variable | `DOKPLOY_ENVIRONMENT_ID` | from step 1 |
| Variable | `HOME_SERVER_ENABLED` | `true`; anything else turns the workflow off |

## Good to know

- Passwords and keys are generated per environment and stored only in Dokploy.
- Deploys fail when a migration fails. If a migration that `dev` already ran was edited or removed, run the workflow by
  hand on `dev` with **Empty the dev database first**.
- `.github/workflows/deploy-stack.yml` starts the stack in CI and runs `deploy/smoke-test.sh` when it changes.
- To deploy by hand: `deploy/environment.sh up pr-123 project/my-branch --fresh`, and `down pr-123` to remove it.
