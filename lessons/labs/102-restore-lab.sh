#!/usr/bin/env bash
# Day 102 lab. A replica is not a backup, and a backup is not a restore.
# One Postgres primary, one live replica, one base backup, one log archive.
# Run as a non-root user with Postgres 16+. Uses ports 6411 to 6414.
# Everything lives in a fresh temp folder that is removed at the end.
# Usage: PGBIN=/usr/lib/postgresql/16/bin bash 102-restore-lab.sh
export PATH="${PGBIN:-/usr/lib/postgresql/16/bin}:$PATH" PGUSER=postgres
W=$(mktemp -d /var/tmp/restorelab.XXXXXX); cd "$W" || exit 1; mkdir archive
trap 'for d in main replica side gap; do [ -d "$W/$d" ] && pg_ctl -D "$W/$d" -m immediate stop >/dev/null 2>&1; done; cd /; rm -rf "$W"' EXIT
q(){ psql -h 127.0.0.1 -p "$1" -d postgres -XqAt -v ON_ERROR_STOP=1 -c "$2"; }
ms(){ date +%s%3N; }

initdb -D main -U postgres -A trust >/dev/null
cat >> main/postgresql.conf <<C
port=6411
listen_addresses='127.0.0.1'
unix_socket_directories='$W'
wal_level=replica
archive_mode=on
archive_command='test ! -f $W/archive/%f && cp %p $W/archive/%f'
C
pg_ctl -D main -l main.log -w start >/dev/null
q 6411 "create table layers(id bigserial primary key, tenant int, body text, at timestamptz default clock_timestamp())"
q 6411 "create index on layers(tenant)"
q 6411 "insert into layers(tenant,body) select g%100, repeat(md5(g::text),8) from generate_series(1,1000000) g"
q 6411 "checkpoint"

echo "=== 1. The nightly job that lies"
pg_dump -h 127.0.0.1 -p 6499 postgres 2>/dev/null | gzip > nightly.sql.gz
echo "exit code cron sees: $?   file size: $(stat -c %s nightly.sql.gz) bytes   lines inside: $(zcat nightly.sql.gz | wc -l)"
( set -o pipefail; pg_dump -h 127.0.0.1 -p 6499 postgres 2>/dev/null | gzip > nightly2.sql.gz; echo "same job with pipefail, exit code: $?" )

echo "=== 2. Take a real base backup, start a replica"
t=$(ms); pg_basebackup -h 127.0.0.1 -p 6411 -D base -c fast -X none 2>/dev/null; echo "base backup: $(( $(ms)-t )) ms, $(du -sm base | cut -f1) MB"
pg_basebackup -h 127.0.0.1 -p 6411 -D replica -R -c fast 2>/dev/null; echo "port=6412" >> replica/postgresql.conf
echo "archive_mode=off" >> replica/postgresql.conf
pg_ctl -D replica -l replica.log -w start >/dev/null
# a day of normal work after the backup
for i in 1 2 3 4 5; do q 6411 "update layers set body=reverse(body) where id%5=$((i-1))"; done
q 6411 "insert into layers(tenant,body) select g%100,'after-backup' from generate_series(1,5000) g"
echo "tenant 42 rows before the accident: $(q 6411 'select count(*) from layers where tenant=42')"
FP="select md5(string_agg(id||body,',' order by id)) from layers where tenant=42"
before=$(q 6411 "$FP"); sleep 1
SAFE=$(q 6411 "select clock_timestamp()"); sleep 1

echo "=== 3. The accident"
q 6411 "delete from layers where tenant=42"; t=$(ms)
until [ "$(q 6412 'select count(*) from layers where tenant=42')" = 0 ]; do :; done
echo "replica had lost the rows too, within $(( $(ms)-t )) ms of the primary returning (includes my polling)"
q 6411 "insert into layers(tenant,body) select g%42,'other-customers-kept-working' from generate_series(1,3000) g"
q 6411 "select pg_switch_wal()" >/dev/null; sleep 2
echo "log archived since start: $(ls archive | grep -Ec '^[0-9A-F]{24}$') files, $(du -sm archive | cut -f1) MB"

restore(){ # folder port archive
  cp -a base "$1"; chmod 700 "$1"; touch "$1/recovery.signal"
  cat >> "$1/postgresql.conf" <<C
port=$2
archive_mode=off
restore_command='cp $3/%f %p'
recovery_target_time='$SAFE'
recovery_target_action='promote'
C
  pg_ctl -D "$1" -l "$1.log" -w -t 120 start >/dev/null 2>&1
  for _ in $(seq 600); do
    [ "$(q "$2" 'select pg_is_in_recovery()' 2>/dev/null)" = f ] && return 0
    pg_ctl -D "$1" status >/dev/null 2>&1 || return 1; sleep .1
  done; return 1; }

echo "=== 4. Point-in-time restore, on a SIDE server"
t=$(ms); restore side 6413 "$W/archive" && echo "restore finished in $(( $(ms)-t )) ms"
grep -E "recovery stopping|redo (starts|done)|selected new timeline" side.log | sed 's/.*LOG: *//'
echo "tenant 42 on side server: $(q 6413 'select count(*) from layers where tenant=42')"
echo "newer rows of other customers on side server: $(q 6413 "select count(*) from layers where body='other-customers-kept-working'") (a full rollback would drop these)"

echo "=== 5. Copy back only the lost rows"
t=$(ms)
psql -h 127.0.0.1 -p 6413 -d postgres -Xq -c "copy (select * from layers where tenant=42) to stdout" | psql -h 127.0.0.1 -p 6411 -d postgres -Xq -c "copy layers from stdin"
echo "surgical copy: $(( $(ms)-t )) ms"
echo "tenant 42 on primary: $(q 6411 'select count(*) from layers where tenant=42')   newer rows kept: $(q 6411 "select count(*) from layers where body='other-customers-kept-working'")"
[ "$before" = "$(q 6411 "$FP")" ] && echo "fingerprint before accident = after repair: MATCH" || echo "fingerprint MISMATCH"

echo "=== 6. Same restore with ONE archived log file missing"
cp -a archive archive-gap
start=$(sed -n 's/^START WAL.*file \([0-9A-F]*\)).*/\1/p' base/backup_label)
victim=$(ls archive | grep -E '^[0-9A-F]{24}$' | awk -v s="$start" '$0>s' | sed -n 5p); rm "archive-gap/$victim"
echo "removed 1 of $(ls archive | grep -E '^[0-9A-F]{24}$' | awk -v s="$start" '$0>=s' | wc -l) files needed or later"
restore gap 6414 "$W/archive-gap" && echo "restore succeeded" || echo "restore FAILED"
grep -E "FATAL" gap.log | sed 's/.*FATAL: */FATAL: /' | sort -u | head -3
