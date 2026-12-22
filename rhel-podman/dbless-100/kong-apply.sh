#!/usr/bin/env bash
# Apply /opt/kong/kong.yml to the DB-less Kong on this host (rootful Podman).
#
#   /opt/kong/kong-apply.sh          check the file, back up the running config, load it, verify
#   /opt/kong/kong-apply.sh check    only check the file (changes nothing)
#   /opt/kong/kong-apply.sh restore <backup.yml>   load an older copy (from /opt/kong/backups)
#
# How it works: Kong mounts /opt/kong/active/ read-only and reads active/kong.yml. This script
# validates your edited /opt/kong/kong.yml with a throwaway container from the SAME image, copies
# it into active/, and reloads Kong (no downtime). If Kong isn't healthy and serving the new config
# afterwards, the previous copy is put back automatically.
set -euo pipefail

SRC=/opt/kong/kong.yml
ACTIVE_DIR=/opt/kong/active
ACTIVE=$ACTIVE_DIR/kong.yml
BACKUPS=/opt/kong/backups
CTR=kong
PLUGINS=bundled,nonamesecurity,fake-lambda-custom-plugin

SUDO=""; [ "$(id -u)" -eq 0 ] || SUDO="sudo"
P() { $SUDO podman "$@"; }

image() { P inspect "$CTR" --format '{{.ImageName}}'; }

check() {   # check <file>
  local f=$1
  [ -r "$f" ] || { echo "can't read $f" >&2; return 1; }
  if grep -nP '\t' "$f"; then echo "ERROR: tab characters above; YAML needs spaces" >&2; return 1; fi
  echo "checking $f with $(image) ..."
  P run --rm -v "$f":/tmp/k.yml:ro -e KONG_DATABASE=off -e KONG_PLUGINS="$PLUGINS" \
    --entrypoint kong "$(image)" config parse /tmp/k.yml 2>&1 | grep -v -i ulimit
  return "${PIPESTATUS[0]}"
}

admin() {   # admin <path>: GET on the loopback-only Admin API, via the container's network namespace
  $SUDO nsenter -t "$(P inspect "$CTR" --format '{{.State.Pid}}')" -n curl -s -m 5 "http://127.0.0.1:8001$1"
}
config_hash() { admin /status | python3 -c 'import json,sys; print(json.load(sys.stdin).get("configuration_hash",""))' 2>/dev/null || true; }

healthy_with_new() {   # wait until Kong is healthy AND reports a config hash different from $1
  local old=$1 i h
  for i in $(seq 1 30); do
    if P healthcheck run "$CTR" >/dev/null 2>&1; then
      h=$(config_hash)
      [ -n "$h" ] && [ "$h" != "$old" ] && [ "$h" != "00000000000000000000000000000000" ] && return 0
    fi
    sleep 1
  done
  return 1
}

same_config() {   # same_config <a> <b>: true when both files parse to the same data (comments/layout ignored)
  python3 -c 'import sys,yaml; a,b=(yaml.safe_load(open(p)) for p in sys.argv[1:3]); sys.exit(0 if a==b else 1)' "$1" "$2"
}

load() {   # load <file>: copy into active/ and reload Kong, rolling back on failure
  local f=$1 ts prev
  check "$f"
  $SUDO mkdir -p "$BACKUPS" "$ACTIVE_DIR"
  ts=$(date +%Y%m%d-%H%M%S)
  prev=""
  if [ -f "$ACTIVE" ]; then
    if $SUDO cmp -s "$f" "$ACTIVE"; then echo "no changes: Kong already runs this config"; return 0; fi
    prev=$BACKUPS/kong-$ts.yml
    $SUDO cp -p "$ACTIVE" "$prev"
    echo "running config backed up to $prev"
    diff -u "$prev" "$f" | sed -n '3,200p' || true
  fi
  if [ -n "$prev" ] && same_config "$prev" "$f"; then
    $SUDO install -m 644 "$f" "$ACTIVE.new" && $SUDO mv "$ACTIVE.new" "$ACTIVE"
    echo "only comments/formatting changed: file updated, no reload needed"
    return 0
  fi
  local old; old=$(config_hash)
  $SUDO install -m 644 "$f" "$ACTIVE.new" && $SUDO mv "$ACTIVE.new" "$ACTIVE"
  P exec "$CTR" kong reload >/dev/null
  if healthy_with_new "$old"; then
    echo "applied: Kong is healthy and loaded the new config ($(admin /routes | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["data"]))') routes)"
  else
    echo "ERROR: Kong did not come back healthy on the new config" >&2
    if [ -n "$prev" ]; then
      $SUDO cp -p "$prev" "$ACTIVE"; P exec "$CTR" kong reload >/dev/null || P restart "$CTR" >/dev/null
      echo "rolled back to $prev" >&2
    fi
    exit 1
  fi
}

case ${1:-apply} in
  apply)   load "$SRC" ;;
  check)   check "$SRC" && echo "OK (nothing changed)" ;;
  restore) [ -f "${2:-}" ] || { echo "usage: $0 restore <backup.yml>" >&2; exit 2; }
           load "$2" ;;
  *)       sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
