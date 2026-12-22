# Retired (2026-12-22)

Kong on 192.168.1.100 is DB-less now. decK can't write to a DB-less Kong, so `kong-config.sh`
and this `kong.yaml` are no longer used. They're kept as the record of the DB-mode setup and for a
rollback to DB mode.

Current config and apply script: [`../dbless-100/`](../dbless-100/). How it works:
[`../kong-rhel-100.md`](../kong-rhel-100.md#db-less-since-2026-12-22).
