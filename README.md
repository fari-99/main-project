# main-project
This project is the main of the project, has docker compose, setup env, global env, etc.

# Nginx Proxy Manager

Admin UI: `http://localhost:81`

- Email: `admin@test.com`
- Password: `password`

**Security note:** the password above is a weak placeholder. Change it to something stronger via the Admin UI (`Users` > edit user > `Change Password`) before relying on this for anything beyond local dev, and avoid committing real/production credentials to this file.

## Resetting the admin password

If you get locked out, reset the password directly in the container's sqlite database (there's no built-in CLI reset command):

1. Find the running container name: `docker ps --filter name=proxy-manager`
2. Exec into it and use its bundled `bcrypt` + `knex` to update the `auth` table:
    ```sh
    docker exec <container_name> sh -c "cd /app && node -e \"
    const bcrypt = require('bcrypt');
    const knex = require('knex')({client:'sqlite3', useNullAsDefault:true, connection:{filename:'/data/database.sqlite'}});
    (async () => {
      const hash = await bcrypt.hash('<new_password>', 13);
      await knex('user').where({id:1}).update({email:'<new_email>'});
      await knex('auth').where({user_id:1, type:'password'}).update({secret: hash, modified_on: knex.fn.now()});
      console.log('updated');
      process.exit(0);
    })().catch(e => { console.error(e); process.exit(1); });
    \""
    ```
3. Adjust `id:1` if resetting a different user (check with `knex('user').select('id','email')` first).
4. Verify by logging in, or via the API: `curl -X POST http://localhost:81/api/tokens -H "Content-Type: application/json" -d '{"identity":"<new_email>","secret":"<new_password>"}'`

# go-api RBAC (first-time setup)

go-api enforces permissions with Casbin on most modules. On a fresh install there are no users, roles or policies, so every gated route returns `403` until you seed them.

1. **Bootstrap**: either run the `rbac-seed` command (creates the `admin` role, an allow-all policy and a first admin user), or start the API with `RBAC_ENABLED=false` in `workspace/go-api/.env` to skip permission checks while you set things up through the API. Login is still required, and the app logs a warning at boot.
2. **Restart the API** after seeding. Policies are cached in memory, so changes made outside the API (the seed command, direct SQL) are not picked up until restart.
3. **Re-enable RBAC**: set `RBAC_ENABLED=true` (or remove it) and restart. Never leave it `false` in a shared or production environment.

Other things to know: a user's roles are fixed at login (re-login after changing roles), users with no roles are always denied, and the policy subject format is `{RoleName}-{UserType}` such as `admin-Customer`.

The seed command, the full list of gated and ungated routes and the known issues are documented in [workspace/go-api/README.md](workspace/go-api/README.md#️-rbac--permissions).

# API Firewall (go-api)

The `api-firewall` container ([wallarm/api-firewall](https://github.com/wallarm/api-firewall)) is a reverse proxy in front of go-api. Call `http://localhost:${GOAPI_FIREWALL_PORT}` instead of `${GO_API_PORT}` to go through it. Blocked requests get `403`.

It does two kinds of checks:

1. **OpenAPI validation**: requests must match `workspace/go-api/docs/swagger/openapi.json`. Unknown paths, wrong methods, wrong field types and a missing `Authorization` header on protected routes are blocked. go-api regenerates the spec on every rebuild and the firewall re-reads it every 10s, so no restart is needed.
2. **ModSecurity rules**: custom rules in `servers/api-firewall/`, currently a leaked-token denylist.

Settings live in the `api-firewall` service in `docker-compose.yml`. Request validation can be switched to `LOG_ONLY` or `DISABLE` with `APIFW_REQUEST_VALIDATION` in `.env`. Check what was blocked and why with `docker logs projects-api-firewall`.

## ModSecurity (leaked-token denylist)

The firewall runs [Coraza](https://github.com/corazawaf/coraza), a ModSecurity-compatible engine, with only our own rules (no OWASP CRS).

```
servers/api-firewall/
├── modsec.conf               # base config: SecRuleEngine On, no body buffering
├── rules/
│   └── tokens-denylist.conf  # every *.conf here is loaded
└── tokens-denylist.txt       # leaked tokens, one per line
```

The denylist rule checks every place go-api accepts a token:

- `Authorization` header
- `access_token` cookie
- `refresh_token` cookie
- `?token=` query param (WebSocket upload)

### Block a leaked token

1. Add the full raw token to `servers/api-firewall/tokens-denylist.txt` on its own line. The `Bearer ` prefix is not needed.
2. Restart the firewall: `docker restart projects-api-firewall`. Rules and lists are only read at startup.
3. Confirm: a request with that token returns `403`, and the logs show `Denylisted token`.

Remove a token once it has expired, then restart again.

### Check another cookie, header or query param

Add it to the variable list in `servers/api-firewall/rules/tokens-denylist.conf`, then restart:

```
SecRule REQUEST_HEADERS:Authorization|REQUEST_COOKIES:access_token|REQUEST_COOKIES:refresh_token|ARGS_GET:token|REQUEST_HEADERS:X-API-Key \
```

### Add a new rule

Create another `*.conf` file in `servers/api-firewall/rules/` and restart. Every rule needs a unique `id:`. The token rule uses `10001`, so pick new ids from `10002` up. If a rule needs to read request bodies, set `SecRequestBodyAccess On` in `modsec.conf`.

### Things to know

- **Restart after every change.** Rules and `tokens-denylist.txt` are not hot-reloaded, unlike the OpenAPI spec.
- **Matching is substring and case-insensitive** (`@pmFromFile`). Only put full tokens in the file, because a short string would block every request that contains it.
- **Tokens in `?token=` show up in the logs** as part of the blocked URL.
- **This is for emergencies.** It blocks known leaked tokens at the edge until they expire. It is not a replacement for revoking sessions in go-api.

# Go CLI (go-api task commands)

go-api's background commands (`cmd/tasks/commands.go <command>`, e.g. `handler-file-management-event`) run from their own image, `servers/go-cli-global`, not from `go-global`. It includes ffmpeg for media transcoding.

```
servers/go-cli-global/
├── Dockerfile                  # targets: dev (supervisord) and prod (one command per container)
├── Dockerfile.dockerignore     # keeps .env, storages and .git out of the prod image
├── scripts/
│   ├── entrypoint.sh           # dev: export env, first build, start supervisord
│   └── rebuild.sh              # dev: build the binary, restart the running programs
└── supervisor/
    ├── supervisord.conf        # includes the watcher (rebuild on .go change)
    └── conf.d/                 # one [program:x] per command, mounted into the container
```

## Development: one container, supervisord

The `go-cli` service in `docker-compose.yml` runs every program in `supervisor/conf.d/`. `handler-file-management-event` starts automatically. The notification consumers have `autostart=false`.

The supervisor web UI is at `http://localhost:9001` (`SUPERVISOR_PORT`). Log in with `SUPERVISOR_WEB_USER` / `SUPERVISOR_WEB_PASSWORD` from `.env` (default `admin` / `admin`). From there you can start, stop and restart programs, and tail each program's log.

The same actions from the terminal:

```bash
docker exec projects-go-cli supervisorctl status
docker exec projects-go-cli supervisorctl start handler-notifications-event
docker logs -f projects-go-cli          # every program logs here
```

Each program logs to `/var/log/go-cli/<program>.log` inside the container (10MB, 3 backups). The `docker-logs` program forwards those files to `docker logs`, with a `==> <program>.log <==` line whenever the output switches to another program.

When a `.go` file changes, the binary is rebuilt and every running program is restarted. Stopped programs stay stopped. If the build fails, the programs keep running the previous binary.

To add a command, add a `[program:<command>]` block to a file in `conf.d/` (copy one from `file-management.conf`), then run `docker exec projects-go-cli supervisorctl update`. It shows up in the web UI right away. Its output reaches `docker logs` only after `supervisorctl restart docker-logs`. You only need to restart the container after changing `.env` or `global.env`.

## Production: one command per container

The `prod` target compiles `cmd/tasks/commands.go` into a small Debian image whose entrypoint is that binary, so the command goes in as the container's CMD. The build context is the app repo:

```bash
docker build -f servers/go-cli-global/Dockerfile --target prod -t go-cli workspace/go-api
docker run --env-file prod.env go-cli handler-file-management-event
```

Each command gets its own service, all using the same image:

```yaml
go-cli-file-management:
  image: go-cli
  command: ["handler-file-management-event"]
  env_file: ./prod.env
  restart: unless-stopped
  volumes:
    - ./storages:/data/storages  # same storage as go-api; set LOCAL_STORAGE_PATH=/data/storages in prod.env
go-cli-notifications:
  image: go-cli
  command: ["handler-notifications-event"]
  env_file: ./prod.env
  restart: unless-stopped
```

Config comes from the container env only. The image contains no `.env` file.

# Upload storage

User uploads from go-api live in `./storages`, mounted at `/data/storages` in `go-api` and `go-cli` (`LOCAL_STORAGE_PATH=/data/storages`). That path is outside the source tree on purpose: the go-api file watcher and `swag` must never see uploaded files, and the watcher also ignores `storages/` (`servers/go-global/scripts/reflex*.conf`).

No other service shares that folder. Elasticsearch keeps its data in `./elasticsearch-data` and sftp uses `./sftp-data`. Both folders are git-ignored. The upload rules themselves (allowed types, limits) are in the go-api README (`workspace/go-api/README.md`, "File Uploads").

## Upload storage security TODO

- [ ] **Rebuild the go-api image** after pulling these changes: `docker compose build go-api`, then `docker compose up -d go-api go-cli`. `reflex.conf` is copied into the image with `ADD`, so the `storages/` exclude only takes effect after a rebuild.
- [ ] **ClamAV container.** Add a `clamav/clamav` service (about 1 GB, and the signatures take a minute to load) for the go-api scan hook. See the go-api README.
- [ ] **Sandbox the ffmpeg worker** (`go-cli`). Run it as a non-root user (add `USER` to the `prod` target). Set `mem_limit`/`pids_limit`, use `read_only: true` with a tmpfs, mount storage read-only for input, and allow no network beyond RabbitMQ and the DB. ffmpeg parses untrusted uploads, and today a parser exploit would get root with access to every upload and the `.env` secrets.
- [ ] **Memory limits** for `go-api` and `go-cli` (`mem_limit`), so one runaway process can't take down the host. Leave room for `go build` in dev.
- [ ] **Don't publish the go-api port outside dev.** `${GO_API_PORT}` is mapped on all interfaces, which bypasses nginx and the API firewall's ModSecurity rules. It's unchanged for now because the nginx template proxies via a hostname that may resolve to the host.
- [ ] **Ransomware resilience.** In production use `STORAGE_DRIVER=s3` with bucket versioning and Object Lock, plus scheduled backups of local storage and the database.

# Debugging Golang Service

Debugging golang is important, because we have many services using golang right now, so we need a fast way to debug it.

Note: 
- this can be used by GoLand and VSCode (currently only GoLand testable)
- **NEVER** merge `debug` branch to live branch (ex: `master`, `release-candidate`, and `staging`), because debugger open some of security risk.

## How to use (Local GoLand)

### On main-project (this repo)

1. if repo Nusantara branch `debugs` not yet merge to `master`, you can checkout there.
2. on `docker-compose.yml` pick container you want to debug and set
    1. dockerfile: Dockerfile to dockerfile: Dockerfile.debug
    2. on ports: add `-"40001:40000"` (NOTE: `40001` are port exposed to host **YOU CAN CHANGE THIS**, and `40000` are **default** port used for debugger to listen on container **DON’T CHANGE THIS!**)
3. rebuild the container (remember, because we use new docker file on docker compose, we need to rebuild the container)
4. check logs until it show message API server listening at: [::]:40000

### On GoLand

1. open your repo that you want to debug using GoLand
2. on `Run` tab, pick `Edit Configuration` to open `Run/Debug Configurations` windows
3. in `Run/Debug Configuration` windows, click `+` and add `Go Remote` to open new `Go Remote` configuration
4. fill `Name` with whatever you want
5. fill `Host` as `localhost`
6. fill `Port` as `40001` (note: you need to check with the docker compose ports you are using, if not the same it will not connect)
7. click `Apply`
8. click `Ok`
9. On Run tab, pick `Debug <your configuration name>`