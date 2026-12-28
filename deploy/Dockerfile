# Every image that deploy/docker-compose.yml builds, one stage each. The build context is the repo root.
# The live site still runs on Azure and hosted Supabase (.github/workflows/deploy.yml) until it moves here.

FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY . .

FROM build AS build-web
RUN dotnet publish TheMealWorkshop/TheMealWorkshop.Web/TheMealWorkshop.Web.csproj -c Release -o /app
# The settings come from environment variables at startup (write-settings.sh). Remove the ones in git, with their
# precompressed copies, so this image can never reach the hosted production database.
RUN rm -f /app/wwwroot/appsettings.*

FROM build AS build-functions
RUN dotnet publish TheMealWorkshop/src/TheMealWorkshop.Functions/TheMealWorkshop.Functions.csproj -c Release -o /app

# The web app, and the one address in front of Supabase and the Functions.
FROM nginx:stable-alpine AS web
COPY deploy/nginx.conf /etc/nginx/conf.d/default.conf
COPY --chmod=755 deploy/write-settings.sh /docker-entrypoint.d/50-write-settings.sh
COPY supabase/templates /usr/share/nginx/email-templates
COPY --from=build-web /app/wwwroot /usr/share/nginx/html

FROM mcr.microsoft.com/azure-functions/dotnet-isolated:4-dotnet-isolated10.0 AS functions
ENV AzureWebJobsScriptRoot=/home/site/wwwroot \
    AzureFunctionsJobHost__Logging__Console__IsEnabled=true
COPY --from=build-functions /app /home/site/wwwroot

FROM supabase/postgres:17.6.1.136 AS db
COPY deploy/db-roles.sql /docker-entrypoint-initdb.d/init-scripts/99-roles.sql

# Applies supabase/migrations and seed.sql with the CLI version that deploy.yml uses for production.
FROM debian:stable-slim AS migrate
ADD --checksum=sha256:31ee8a152e9c8c8eddae072c6bc7c9119748a96c8cdaf21a6d31c9ce7e62cc18 \
    https://github.com/supabase/cli/releases/download/v2.111.0/supabase_linux_amd64.tar.gz /tmp/cli.tar.gz
RUN tar -xzf /tmp/cli.tar.gz -C /usr/local/bin && rm /tmp/cli.tar.gz
WORKDIR /work
COPY supabase supabase
# --include-all: a branch merged late can bring a migration older than the newest one already applied.
# SEED_FLAG is --include-seed in test environments and empty in prod.
CMD ["sh", "-c", "supabase db push --db-url \"$DATABASE_URL\" --include-all $SEED_FLAG --yes"]
