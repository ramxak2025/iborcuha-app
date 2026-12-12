#!/bin/sh
set -eu
umask 077

backup_dir=/var/backups/iborcuha
stamp=$(date -u +%Y%m%dT%H%M%SZ)
temp=$(mktemp "$backup_dir/.pending.XXXXXXXX")
trap 'rm -f -- "$temp"' EXIT HUP INT TERM

if [ -n "${PGSERVICE:-}" ]; then
  pg_dump --format=custom --file="$temp"
else
  case "$DATABASE_URL" in
    postgresql:///*|postgres:///*) pg_dump --dbname="$DATABASE_URL" --format=custom --file="$temp" ;;
    *) printf '%s\n' 'Set PGSERVICE and PGSERVICEFILE for PostgreSQL TCP backups.' >&2; exit 1 ;;
  esac
fi
pg_restore --list "$temp" >/dev/null
mv -- "$temp" "$backup_dir/iborcuha-$stamp.dump"
find "$backup_dir" -type f -name 'iborcuha-*.dump' -mtime +14 -delete
