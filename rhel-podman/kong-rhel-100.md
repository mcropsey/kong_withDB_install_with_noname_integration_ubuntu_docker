# Kong on 192.168.1.100 (Rocky Linux 9.8 + rootful Podman) — YAML config + Noname image

> **CURRENT SETUP (since 2026-12-22): DB-LESS.** Kong reads one file. Everything below the
> [DB-less section](#db-less-since-2026-12-22) is the history of the DB-mode/decK setup it replaced.
>
> ```bash
> sudo vi /opt/kong/kong.yml        # edit (spaces, never Tab)
> /opt/kong/kong-apply.sh check     # optional: check only, changes nothing
> /opt/kong/kong-apply.sh           # check, back up, reload Kong (no downtime), verify
> ```

**192.168.1.100** (`hv-rocky-linux-3`) is the gateway that **runs Noname**. It was built
earlier with the original guides ([`../kong.md`](../kong.md) +
[`../noname_kong_install.md`](../noname_kong_install.md)): DB mode, plugin code mounted from
`/opt`, plugin turned on with curl. On **2026-10-30** it was converted, with no config
changes, to:

1. **YAML as the source of truth**: [`deck-100/kong.yaml`](deck-100/kong.yaml), applied with
   decK, the same as .91 and .103.
2. **Noname built into an image** (`kong-noname:3.6-5.0.1`, the vendor's method), with no
   host mount. See [`noname-kong-install-rhel.md`](noname-kong-install-rhel.md).

Jenkins on this host (`:8080`, under **Docker**, separate from Kong's Podman) was not
touched.

> **Admin API is locked (2026-12-14).** Port `8001` is **not** reachable from the network any
> more. Use `./kong-config.sh` (it logs in for you) or the `/kong-admin` route with the
> password. Steps and why: [Admin API lockdown](#admin-api-lockdown-2026-12-14).

## DB-less (since 2026-12-22)

Converted from DB mode + decK so that changes are just "edit one YAML file, run one script".

| | Now |
|---|---|
| Mode | `KONG_DATABASE=off`, config from `KONG_DECLARATIVE_CONFIG=/etc/kong/declarative/kong.yml` |
| The file you edit | **`/opt/kong/kong.yml`** (root, 644: `sudo vi`). Repo copy: [`dbless-100/kong.yml`](dbless-100/kong.yml) |
| What Kong reads | `/opt/kong/active/kong.yml`, mounted read-only at `/etc/kong/declarative/`. Only `kong-apply.sh` writes it, after validating, so a broken edit never reaches Kong, not even at reboot |
| Apply | [`/opt/kong/kong-apply.sh`](dbless-100/kong-apply.sh): `kong config parse` in a throwaway container of the same image → backup to `/opt/kong/backups/` → copy to `active/` → `kong reload` → waits until Kong is healthy **and** `/status` reports a new `configuration_hash`, else puts the previous file back. Comment-only edits are detected (parsed YAML compared) and need no reload. `restore <backup.yml>` loads an older copy |
| Env | `/opt/kong/kong-dbless.env` (root 600, no secrets; repo copy [`dbless-100/kong-dbless.env`](dbless-100/kong-dbless.env)). Same trusted-IP / X-Forwarded-For settings as before |
| Container | `sudo podman run -d --name kong --network kongnet --restart unless-stopped -p 80:8000 --env-file /opt/kong/kong-dbless.env -v /opt/kong/active:/etc/kong/declarative:ro --health-cmd "kong health" --health-interval 10s --health-timeout 10s --health-retries 10 localhost/kong-noname:3.9.4-5.0.3-src1` |
| Admin API | loopback-only inside the container, **no route to it at all** (the `/kong-admin` route, its consumer and password were decK-only and are gone). DB-less Kong also refuses entity writes. Read it from the host with `sudo nsenter -t "$(sudo podman inspect kong --format '{{.State.Pid}}')" -n curl -s 127.0.0.1:8001/routes` |
| Noname | global `- name: nonamesecurity`, no `config:`. Engine URL and key come from `schema.lua` in the image **on every load**, so the DB-mode stored-config/PATCH problem is gone. New plugin zip: build a new image tag, recreate the container with it (same command), done |

Why the extra `active/` copy instead of mounting `/opt/kong/kong.yml` directly: vim and `sed -i`
save by writing a new file, and a single-file bind mount keeps showing the container the old one.

**Rollback to DB mode** (Postgres `kong-db` was left running, untouched, with the full config):
`sudo podman stop kong && sudo podman rename kong kong-dbless && sudo podman rename kong-dbmode kong && sudo podman update --restart unless-stopped kong && sudo podman start kong`.
`kong-dbmode` and `kong-5.0.1-old` are set to `--restart no` so they can't grab port 80 at boot.

[`deck-100/`](deck-100/) and `kong-config.sh` are **retired**: decK can't write to a DB-less Kong.

## Before → after

| | Before | After |
|---|---|---|
| Kong image | `docker.io/library/kong:3.6` | **`localhost/kong-noname:3.6-5.0.1`** (built from `kong:3.6` + plugin v5.0.1); since the fix below, **`3.6-5.0.1-src4`**. **Current (2026-12-22): `localhost/kong-noname:3.9.4-5.0.3-src1`**, see [Plugin 5.0.3](#plugin-503--new-michaelc-lab-integration-2026-12-22) |
| Plugin code | bind mount `/opt/kong/plugins/nonamesecurity` → container (`:ro`) | **inside the image**, no mounts |
| `KONG_PLUGINS` | `bundled,nonamesecurity` | same |
| Config changes | curl against the Admin API | **edit `deck-100/kong.yaml` → `./kong-config.sh apply`** |
| Noname instance | global, created with `curl POST /plugins` | same record, now declared in YAML as `- name: nonamesecurity` |
| Config content | 9 services, 9 routes, 9 rate limits + global `nonamesecurity` | **identical** (decK diff 0 / 0 / 0) |

Unchanged: Postgres container `kong-db` + volume, network `kongnet`, ports `80`/`8001` (8001 was closed on 2026-12-14, see [Admin API lockdown](#admin-api-lockdown-2026-12-14)), DB
password in `/opt/kong/kong-db-password` (root, 600), `podman-restart.service` enabled
(containers come back at boot). SELinux is **disabled** and firewalld **inactive** on this
host, as they were before.

## What was done

1. **decK v1.69.0** → `/usr/local/bin/deck` (sha256 checked). Repo cloned to
   `~/kong_withDB_install_with_noname_integration_ubuntu_docker`.
2. **Full backup first:** `deck gateway dump` → `~/kong-backups/kong-pre-deck-20261030-224356.yaml`
   (mode 600: it includes Noname's settings, **source key** included).
3. Wrote [`deck-100/kong.yaml`](deck-100/kong.yaml) (9 apps + `plugins: - name: nonamesecurity`).
   `./kong-config.sh diff` = **0 / 0 / 0**, so the YAML describes the live gateway exactly.
   Nothing was changed by taking over.
4. **Built the image** from the plugin files the gateway was already running:
   `~/kong-noname-build/` = the repo's [`../noname-image/Dockerfile`](../noname-image/Dockerfile)
   + a copy of `/opt/kong/plugins/nonamesecurity` (folder mode 700) →
   `sudo podman build --format docker -t kong-noname:3.6-5.0.1 .`. The 6 `.lua` files in the
   image are **sha256-identical** to `/opt`, readable (`-rw-r--r--`), and Kong's
   `HEALTHCHECK` is kept.
5. **Recreated `kong`** from the image with the same settings and no mount. The Admin API
   was back in **3 s**. Every app answered the same before and after (all 200,
   jenkins 403 = Jenkins' own anonymous-access reply).

Checks after the switch: `(healthy)`. `enabled_in_cluster` = `rate-limiting, nonamesecurity`.
Rate-limit headers present. 0 `[error]`/`[crit]`/`[NONAME]` log lines under traffic. The
Noname engine is reachable from the host (200). decK diff 0 before and after a
`podman restart kong`. The LAN reaches the gateway (from .98).

> Check the **API Security UI** (Settings > Integrations) to confirm that .100's traffic is
> still arriving after the switch.

### Fix later on 2026-10-30: no traffic reaching Noname

**Symptom:** Kong proxied normally and `nonamesecurity` was enabled, but nothing showed in the
API Security UI. Nothing was logged either (debug off).

**Cause:** the `kong` container had no `KONG_LUA_SSL_TRUSTED_CERTIFICATE`, so Kong had no CA
bundle for Lua TLS. The plugin verifies the engine's certificate (`NN_SSL_VERIFY = true`), and
every batch failed with `20: unable to get local issuer certificate`. This was true **before**
the image switch too (the mount-based container had the same env). Network, DNS and the
engine's certificate (Amazon RSA 2048 M04, all three IPs) were fine.

**Fix:**

1. New integration profile downloaded to `~/noname-security-kong-policy/` (source index
   3 → **4**, new source key, same v5.0.1). The old plugin folder was moved to
   `~/kong-backups/nonamesecurity-src3-<timestamp>`.
2. Built `kong-noname:3.6-5.0.1-src4`. `kong-noname:3.6-5.0.1` (old profile) is kept.
3. Deleted the old `nonamesecurity` instance (it still held index 3 / the old key in Postgres).
4. Re-created `kong` from `-src4` with `-e KONG_LUA_SSL_TRUSTED_CERTIFICATE=system` (now built
   into [`kong-recreate-podman.sh`](kong-recreate-podman.sh)).
5. Registered the instance again (index 4, new key). `./kong-config.sh diff` = 0 / 0 / 0.

**Verified:** `enabled_in_cluster` = `rate-limiting, nonamesecurity`. A Lua request to the
engine using Kong's CA store returns **200** (it failed before). Proxy 200s with rate-limit
headers. crAPI traffic is flowing, with 0 `[error]`/`[crit]` lines.

---

## Changing config (routes, services, plugins…)

The same YAML workflow as the other gateways. The cookbook is in
[`../ubuntu-docker/deck-yaml-config.md`](../ubuntu-docker/deck-yaml-config.md#cookbook).
Apply is a **full sync**: anything not in `deck-100/kong.yaml` is deleted, **including the
`nonamesecurity` entry if someone removes it**. Keep that entry.

.100 has **no GitHub credentials**, so edit on .98 (or ubuntu-1..3) and push, then on .100:

```bash
ssh mcropsey@192.168.1.100
cd ~/kong_withDB_install_with_noname_integration_ubuntu_docker && git pull
cd rhel-podman/deck-100
./kong-config.sh diff          # read it: nothing unexpected deleted
./kong-config.sh apply         # backs up to ~/kong-backups, asks y/N, syncs
```

Run it **on .100**. Port `8001` is closed, so `KONG_ADDR=http://192.168.1.100:8001` from
another host no longer works (see [Admin API lockdown](#admin-api-lockdown-2026-12-14)).

> **Warning:** live Kong on .100 has drifted from this `kong.yaml` (route hosts, rate limits,
> `-mikec` routes, `litellm-mikec`, `pentest-*` consumers). `diff` first and read every
> `deleting` line. The safe way to change live Kong is: `kong-config.sh backup` → edit that
> dump → `KONG_YAML=<dump> ./kong-config.sh diff` → `apply`.

## Rebuilding the Noname image (new plugin version, or a `schema.lua` change)

Most Noname settings (timeouts, batch size, prevention on/off…) are managed in the **API
Security UI** and need no rebuild. Rebuild only for **a new plugin version / new integration
profile** (new zip) or a **`schema.lua`-only setting** (e.g. `NN_DEBUG_ENABLED`). The YAML
entry never changes.

```bash
ssh mcropsey@192.168.1.100
cd ~/kong-noname-build

# 1. new files: replace the WHOLE folder from the new zip (never merge)
rm -rf kong/plugins/nonamesecurity
cp -r ~/<unzipped-new-download>/kong/plugins/nonamesecurity kong/plugins/
chmod -R go-rwx ~/kong-noname-build
grep NN_VERSION kong/plugins/nonamesecurity/schema.lua            # e.g. 5.0.2
#    (schema.lua-only change: edit kong/plugins/nonamesecurity/schema.lua here instead)

# 2. build a NEW tag (keep the old one for rollback)
sudo podman build --format docker -t kong-noname:3.6-5.0.2 .      # schema edit: e.g. 3.6-5.0.1-b

# 3. switch: recreates kong with the same settings, auto-rolls back if it doesn't come up
~/kong_withDB_install_with_noname_integration_ubuntu_docker/rhel-podman/kong-recreate-podman.sh kong-noname:3.6-5.0.2

# 4. confirm
sudo podman exec kong grep NN_VERSION /usr/local/share/lua/5.1/kong/plugins/nonamesecurity/schema.lua
cd ~/kong_withDB_install_with_noname_integration_ubuntu_docker/rhel-podman/deck-100 && ./kong-config.sh diff   # 0 / 0 / 0
```

**New integration profile** (not just a new version): the instance in Postgres keeps the old
`NN_SOURCE_INDEX`/`NN_SOURCE_KEY`. After step 3, `curl -s -u "kong-admin:$(sudo cat /opt/kong/kong-admin-password)" -X DELETE http://localhost/kong-admin/plugins/<id>`
for the `nonamesecurity` instance, then `./kong-config.sh apply` to create it again with the
new values. Details in the Ubuntu guide's *Updating* section.

[`kong-recreate-podman.sh`](kong-recreate-podman.sh) reads the DB password from
`/opt/kong/kong-db-password`, recreates `kong` with the same ports/env and
`KONG_PLUGINS=bundled,nonamesecurity` and `KONG_LUA_SSL_TRUSTED_CERTIFICATE=system`, and
waits up to 60 s for the Admin API. If it
doesn't come up, it prints the log and **puts the previous container back** (image,
plugins and mounts). Tested on .103: a deliberately broken switch rolled back by itself in
about 70 s, and a normal switch took about 10 s.

## Rollback options

| To | Do |
|---|---|
| previous Noname build | `kong-recreate-podman.sh kong-noname:<previous-tag>` |
| the old mount-based setup | the original command (stock `kong:3.6` + `-v /opt/kong/plugins/nonamesecurity:...:ro`), still valid because `/opt/kong/plugins/nonamesecurity` was left in place |
| config before decK | `./kong-config.sh restore ~/kong-backups/kong-pre-deck-20261030-224356.yaml` |
| no Noname at all | remove the `nonamesecurity` entry from `kong.yaml` → apply **first**, then `PLUGINS=bundled kong-recreate-podman.sh docker.io/library/kong:3.6` |

## Files on .100

| Path | What |
|---|---|
| `~/kong-noname-build-5.0.3/` | **current** image build folder: Dockerfile + plugin 5.0.3 (michaelc-lab **source key**, mode 700) |
| `~/kong-noname-build/` | previous build folder, plugin 5.0.1 / mikec-lab (**source key**), kept for rollback |
| `/opt/kong/plugins/nonamesecurity/` | the old mount source. No longer used by the container, kept for rollback |
| `~/noname-security-kong-policy/` | an older unzipped vendor download (source index 4, v5.0.1), superseded |
| `~/kong-backups/nonamesecurity-src3-*` | the previous profile's plugin folder (**source key**) |
| `/opt/kong/kong-db-password` | Postgres password (root, 600) |
| `~/kong-backups/` | decK dumps, one before every apply (**contain the source key**) |
| `~/kong_withDB_install_with_noname_integration/` | old clone of the original repo, not used |
| `~/kong_withDB_install_with_noname_integration_ubuntu_docker/` | this repo, which the YAML is applied from |

Never push the `kong-noname` image, and never commit the plugin folder or the backups.

## Plugin 5.0.3 + new michaelc-lab integration (2026-12-22)

New integration profile: engine `https://michaelc-lab.nonamesec.com/engine`, source type 7,
index 1, new source key, plugin **5.0.3** (was 5.0.1 → `mikec-lab`). Kong stayed 3.9.4.

1. Built `localhost/kong-noname:3.9.4-5.0.3-src1` from `~/kong-noname-build-5.0.3` (same
   Dockerfile, new `kong/plugins/` folders from the zip). When copying from a Mac, use
   `COPYFILE_DISABLE=1` or delete the `._*` AppleDouble files before building.
2. Backups: `~/kong-backups/pre-5.0.3-20261222-131940/` (pg_dump + `podman inspect`) and a decK dump.
3. Recreated `kong` with the same flags plus the healthcheck:
   `sudo podman run -d --name kong --network kongnet --restart unless-stopped -p 80:8000 --env-file /opt/kong/kong.env --health-cmd "kong health" --health-interval 10s --health-timeout 10s --health-retries 10 <image>`.
   The old container is kept stopped as `kong-5.0.1-old`.
4. **The new image alone changes nothing.** In DB mode the plugin row in Postgres holds every
   `schema.lua` default from when the plugin was created (key, engine URL, version). The 3 changed
   fields (`NN_ENGINE_URL`, `NN_SOURCE_KEY`, `NN_VERSION`) were PATCHed on the plugin through `/kong-admin`.
5. **Then restart Kong.** The plugin caches one sender per `source_type:source_index` in each worker
   (`handler.lua`). A PATCH that keeps type 7 / index 1 is not picked up by running workers: they
   kept sending to the old engine with the old key, with no errors. `sudo podman restart kong`
   rebuilt it. To check which engine Kong really talks to:
   `sudo nsenter -t "$(sudo podman inspect kong --format '{{.State.Pid}}')" -n ss -tn '( dport = :443 )'`
   and compare with `getent ahostsv4 michaelc-lab.nonamesec.com`. (The plugin's debug messages are
   `info` level, so they're hidden at Kong's default `notice`.)
6. `deck-100/kong.yaml` was re-synced to the live gateway the same day. It had drifted: old
   `*.cropseyitsolutions.com` hosts, retired `.99`/k8s backends, no `*-mikec` routes, no litellm.
   decK diff afterwards: only an inert leftover consumer `pentest-writecheck-161`.

Rollback: `sudo podman stop kong && sudo podman rename kong kong-5.0.3 && sudo podman rename kong-5.0.1-old kong && sudo podman start kong`,
then PATCH the 3 fields back (Postgres is shared) and restart Kong.

## Admin API lockdown (2026-12-14)

**Why.** The Admin API (`:8001`) had **no password** and was published on `0.0.0.0`. An SSRF
in one of the apps behind Kong could reach it from the inside and reconfigure the gateway.
Kong OSS has no Admin API password option (RBAC is Enterprise only), so:

| | Before | After |
|---|---|---|
| `KONG_ADMIN_LISTEN` | `0.0.0.0:8001` | **`127.0.0.1:8001`** (loopback inside the container) |
| Port 8001 on the host | published (`-p 8001:8001`) | **not published** |
| How to administer | `curl localhost:8001` / `deck` | **`./kong-config.sh`**, or the `/kong-admin` route with basic-auth |
| decK | `deck --kong-addr http://localhost:8001` | `kong-config.sh` (adds the password itself) |

**The admin route** (declared in [`deck-100/kong.yaml`](deck-100/kong.yaml), do not remove it):

- service `kong-admin` → `http://127.0.0.1:8001` (Kong proxies to its own Admin API)
- route `kong-admin`: path `/kong-admin` (stripped), hosts `localhost` and
  `kong-admin-mikec.cropseyit.com` only. Neither host is in Cloudflare, and a request to
  `http://192.168.1.100/` (IP as host) gets 404.
- plugin `basic-auth` on the route (`hide_credentials: true`), consumer `kong-admin`
- password: `/opt/kong/kong-admin-password` on .100 (root, 600). It is **never** in this repo.
  `kong-config.sh` passes it to decK as `DECK_KONG_ADMIN_PASSWORD`.

**Use it:**

```bash
# on .100
cd ~/kong_withDB_install_with_noname_integration_ubuntu_docker/rhel-podman/deck-100
./kong-config.sh diff
curl -s -u "kong-admin:$(sudo cat /opt/kong/kong-admin-password)" http://localhost/kong-admin/status

# from another LAN host
curl -s -u kong-admin:<password> -H 'Host: kong-admin-mikec.cropseyit.com' http://192.168.1.100/kong-admin/status
```

Expected:

| Request | Result |
|---|---|
| `curl http://192.168.1.100:8001/` from any other host | connection refused |
| `/kong-admin/...` with no password, or the wrong one | `401` |
| `/kong-admin/status` with the password | `200` + JSON |
| `https://crapi.cropseyit.com/kong-admin/status` (public) | `404` (the route only matches its own hosts) |

**Keep it locked:**

- [`kong-recreate-podman.sh`](kong-recreate-podman.sh) always runs Kong with
  `KONG_ADMIN_LISTEN=127.0.0.1:8001` and **no** `-p 8001:8001`, and checks health with
  `podman exec kong kong health`. Do not add the port back.
- The older guides ([`../kong.md`](../kong.md), [`../noname_kong_install.md`](../noname_kong_install.md))
  still show `-p 8001:8001`. On .100, use `kong-recreate-podman.sh` instead of their `podman run` lines.
- Brand-new DB (no `kong-admin` route yet, so `kong-config.sh` can't log in): run decK in a
  container that shares Kong's network, where `127.0.0.1:8001` is reachable:

  ```bash
  cd ~/kong_withDB_install_with_noname_integration_ubuntu_docker/rhel-podman/deck-100
  sudo podman run --rm --network container:kong docker.io/kong/deck:v1.69.0 \
    gateway ping --kong-addr http://127.0.0.1:8001
  ```

  Expected output:

  ```
  Successfully connected to Kong!
  Kong version:  3.9.4
  ```

  Then apply `kong.yaml` the same way (this creates the `kong-admin` route). **Only on a brand-new,
  empty DB**: on a live gateway this full sync deletes everything not in `kong.yaml`.

  ```bash
  sudo podman run --rm --network container:kong -v "$PWD":/w:Z \
    -e DECK_KONG_ADMIN_PASSWORD="$(sudo cat /opt/kong/kong-admin-password)" \
    docker.io/kong/deck:v1.69.0 gateway sync /w/kong.yaml --kong-addr http://127.0.0.1:8001
  ```

**Rollback** (re-opens 8001, only in an emergency): the previous container is kept, stopped, as
`kong-pre-adminlock`:

```bash
sudo podman stop kong && sudo podman rename kong kong-adminlock
sudo podman rename kong-pre-adminlock kong && sudo podman start kong
```

