# Self-hosted environments

The whole app (web, Supabase, Functions) on one home server, run by [Dokploy](https://dokploy.com). `prod` is the live
site, https://www.maaltidsvaerk.dk, since 28 December 2026. The test environments open only in the Tailscale network.

| Environment | Created and updated by | Data |
|---|---|---|
| `prod` | every push to `main` (see [Production](#production)) | real users' data, never emptied |
| `dev` | every push to `dev` | kept between deploys |
| `pr-<number>` | every push to a PR to `dev` that has the label `deploy`; removed when the PR closes or loses the label | fresh test data on every deploy |

`.github/workflows/dev-environments.yml` and `prod-environment.yml` do this with `deploy/environment.sh`.

Only the label **`deploy`** decides, whatever the branch is called. Add it when you create the PR
(`gh pr create --label deploy`) or later (`gh pr edit <number> --add-label deploy`). `/ship-project` adds it to every
project PR. Removing the label removes the environment and its data. PRs from forks never deploy.

| | With a domain (step 7 below) | Without |
|---|---|---|
| dev | `http://dev.example.dk` | `http://mealworkshop-dev.<server Tailscale IP>.sslip.io` |
| PR 146 | `http://146.dev.example.dk` | `http://mealworkshop-pr-146-app.<server Tailscale IP>.sslip.io` |
| Studio | `http://studio.dev.example.dk` | `http://studio.mealworkshop-dev.<server Tailscale IP>.sslip.io` |

Everything a test environment runs, except Studio, shares its address:

| Path | What |
|---|---|
| `/` | the web app. Log in as `test@test.com` / `tester` |
| `/mail/` | the mailbox that catches every email the environment sends |
| `/studio` | sends you to Supabase Studio (`dev` only, see below) |
| `/auth/v1/`, `/rest/v1/`, `/storage/v1/` | Supabase |
| `/functions/api/` | the Azure Functions |

`dev` also has **Supabase Studio**, the database admin page.
It opens without a password, because `environment.sh` sets `STUDIO_PASSWORD=off`: it is test data behind Tailscale. PR
environments leave it out to save memory. For one that needs it, set `COMPOSE_PROFILES=mail,studio` in the app's Environment tab in
Dokploy and deploy it there; the next push to the PR turns it off again.

Realtime and Edge Functions are left out: the app doesn't use them.

## Set up once

You connect three things: GitHub runs the deploy, Tailscale lets GitHub reach the server, and Dokploy does the work on the
server. Do this **before** merging the first PR with this folder, so that merge makes the first deploy. Names of menus can
differ a little between versions.

Keep a private note open while you do it. You collect these values and enter them in GitHub in step 5:

| Value | From | Looks like |
|---|---|---|
| Server's Tailscale IP | step 1 | `100.x.y.z` |
| Dokploy environment id | step 2 | a mix of letters and numbers |
| Dokploy API key | step 3 | a long random text |
| Tailscale client id and secret | step 4 | the secret starts with `tskey-client-` |

The API key and the secret give access to the server. Never put them in a file here, an issue or a chat.

### 1. Find the server's Tailscale IP

On the server (the VM that runs Dokploy), run:

```bash
tailscale ip -4
```

Check it: `http://<that IP>:3000` opens Dokploy on your own computer while Tailscale is connected.

### 2. Choose where the apps live in Dokploy

1. Open **Projects** and create a project, for example `TheMealWorkshop`. Use the one you have if it exists.
2. Open the project, open the environment menu at the top and create an environment called `development`.
3. Stay on that page with `development` selected and look at the address in the browser. Copy the id of the
   **environment**: the text after `environmentId=` or `environment/`, up to the next `&`, `/` or `?`. The other id in the
   address, after `project/`, is the wrong one.

Leave the environment empty. The workflow creates the apps, named `dev` and `pr-<number>`.

### 3. Create a Dokploy API key

1. Open your profile in Dokploy's settings and find **API/CLI Keys**.
2. Generate a key named `github-actions`. Choose your organization if it asks. Leave rate limiting off, because the
   workflow asks for the status every ten seconds. If you set an expiry date, deploys stop working on that date.
3. Copy the key now. Dokploy shows it only once.

### 4. Let GitHub into the Tailscale network

GitHub joins the network for a few minutes per deploy, as a device tagged `tag:ci`.

1. In the [Tailscale access controls](https://login.tailscale.com/admin/acls/file), check that the policy has both tags, and
   a rule that lets `tag:ci` reach only Dokploy:

   ```json
   "tagOwners": {
     "tag:server": ["autogroup:admin"],
     "tag:ci":     ["autogroup:admin"]
   },
   "grants": [
     { "src": ["autogroup:member"], "dst": ["*"], "ip": ["*"] },
     { "src": ["tag:ci"], "dst": ["tag:server"], "ip": ["tcp:3000"] }
   ],
   ```

2. On the **Machines** page, check that the server has the tag `tag:server`. Without it the rule doesn't apply to it.
3. Under **Settings**, open **OAuth clients** (it can be called **Trust credentials**) and create an OAuth client:
   - Scope: **Auth Keys**, with **Write**. Nothing else.
   - Tag: `tag:ci`.
4. Copy the client id and the client secret. The secret is shown only once.

### 5. Enter the values in GitHub

In the GitHub repo, open **Settings > Secrets and variables > Actions**. The page has two tabs, and each value must be in
the right one.

On the **Secrets** tab, press **New repository secret** for each of these:

| Name | Value |
|---|---|
| `HOME_SERVER_IP` | the IP from step 1, without `http://` or `:3000` |
| `DOKPLOY_API_KEY` | the key from step 3 |
| `TS_OAUTH_CLIENT_ID` | the client id from step 4 |
| `TS_OAUTH_SECRET` | the client secret from step 4 |
| `DEV_ANTHROPIC_API_KEY` | optional: a Claude API key. Without it, only importing meals from pictures doesn't work |

On the **Variables** tab, press **New repository variable** for each of these:

| Name | Value |
|---|---|
| `DOKPLOY_ENVIRONMENT_ID` | the id from step 2 |
| `HOME_SERVER_ENABLED` | `true`. Add this one last: it turns the deploys on |

### 6. Check that it works

1. Merge a PR to `dev`, or push to it.
2. In GitHub, open **Actions > Dev environments**. The run should turn green. The first one is slow, because the server
   downloads and builds everything.
3. In Dokploy, `dev` appears in the `development` environment. Its **Deployments** tab has the full log.
4. With Tailscale connected, open `http://mealworkshop-dev.<server Tailscale IP>.sslip.io` and log in as `test@test.com` /
   `tester`.

If it doesn't:

| What you see | Likely cause |
|---|---|
| The run is skipped | `HOME_SERVER_ENABLED` isn't `true`, or it is on the Secrets tab. For a PR: it lacks the `deploy` label |
| The Tailscale step fails | the client id or secret is wrong, the OAuth client lacks `tag:ci`, or the server lacks `tag:server` |
| `Dokploy answered 401` | the API key is wrong or has expired |
| `Dokploy answered 404 to environment.one` | `DOKPLOY_ENVIRONMENT_ID` is wrong; often it's the project's id |
| `Dokploy answered 000` | GitHub can't reach the server: check `HOME_SERVER_IP` and the `tag:ci` rule |
| `ended as 'error'` | the build or a migration failed; read the log in Dokploy |
| The deploy is green but the address doesn't open | Tailscale is off on your device, or your router blocks `sslip.io`: set another DNS server in Tailscale's DNS settings |

### 7. Optional: short addresses on your own domain

Everything goes under `dev`, so the rest of the domain stays free for production. With `example.dk` as the domain:

1. Where the domain's DNS is managed, add two records. `*.dev` covers the PRs and Studio, but not `dev` itself.

   | Type | Name | Value |
   |---|---|---|
   | `A` | `dev` | the server's Tailscale IP |
   | `A` | `*.dev` | the server's Tailscale IP |

   On Cloudflare, set both to **DNS only** (grey cloud).
2. Check them: `nslookup dev.example.dk` and `nslookup 146.dev.example.dk` answer with the Tailscale IP. It can take an
   hour or more.
3. In GitHub, on the **Variables** tab, add `HOME_SERVER_DOMAIN` with the value `dev.example.dk`.
4. Deploy again. The old addresses stop working, and you have to log in again on the new ones.

`måltidsværk.dk` works too: with the same two records on that domain, `146.dev.måltidsværk.dk` redirects to
`146.dev.maaltidsvaerk.dk`. The two names are written into `environment.sh` and `nginx.conf`.

The records make the server's Tailscale IP public. Only devices in your Tailscale network can connect to it.

## Production

`prod` is the same stack with these differences: no seeded data or test login, no mailbox or `/studio` path, new users
confirm their email, and mail goes out through a real mail service. Studio is at its own address, which must **not** be
published: it always asks for a password (username `supabase`, password `STUDIO_PASSWORD` in Dokploy). Studio skips all
access rules, so check a change twice, and change the schema only with migrations.

It needs these in GitHub, and doesn't deploy without `PROD_URL`:

| Kind | Name | Value |
|---|---|---|
| Variable | `PROD_URL` | `https://www.maaltidsvaerk.dk`. For a new setup, first `http://prod.example.dk`, to test it over Tailscale |
| Variable | `PROD_STUDIO_HOST` | `studio.prod.example.dk` |
| Variable | `DOKPLOY_PROD_ENVIRONMENT_ID` | the id of Dokploy's `production` environment |
| Variable | `PROD_SMTP_HOST`, `PROD_SMTP_PORT`, `PROD_SMTP_USER`, `PROD_SMTP_FROM` | from the mail service |
| Secret | `PROD_SMTP_PASSWORD` | from the mail service |
| Secret | `PROD_ANTHROPIC_API_KEY` | for meal import from pictures |

In DNS, `prod` and `*.prod` point to the server's Tailscale IP, like `dev` in step 7. Visitors come in through a
Cloudflare Tunnel, run by the `cloudflare-tunnel` service in Dokploy's `infrastructure` project. It publishes only
`www.maaltidsvaerk.dk`, to `http://dokploy-traefik:80`. Never publish a `studio`, `prod`, `dev` or `*` address.

- **Release:** merge `dev` to `main`. To deploy the same version again, run the **Prod environment** workflow on `main`.
- **Undo a bad release:** revert it on `dev` and release again. Migrations aren't undone, so write a new one if needed.
- **Backups:** Proxmox backs up the whole server VM every night to a disk in the same machine. There is no copy elsewhere yet.
- **Browser cache:** in Cloudflare, **Browser Cache TTL** should be **Respect Existing Headers**. Otherwise browsers keep
  old app files for hours after a release.

### The old setup

Azure and hosted Supabase still run as a fallback, and `.github/workflows/deploy.yml` keeps their code and schema up to
date. Their data is a copy from the move, so going back loses what users saved since. When it is shut down, remove
`deploy.yml`, its secrets, `MealImportFunction` in `appsettings.Production.json` and the Azure parts of the Functions README.

## Good to know

- Passwords and keys are generated per environment and stored only in Dokploy.
- Deploys fail when a migration fails. If a migration that `dev` already ran was edited or removed, run the workflow by
  hand on `dev` with **Empty the dev database first**. GitHub shows the **Run workflow** button only
  once the workflow file has reached `main`.
- `.github/workflows/deploy-stack.yml` starts the stack in CI and runs `deploy/smoke-test.sh` when it changes.
- To deploy by hand: `deploy/environment.sh up pr-123 project/my-branch --fresh`, and `down pr-123` to remove it.
