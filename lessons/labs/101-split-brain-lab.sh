#!/usr/bin/env bash
# Day 101 lab. Two real Postgres servers, one replication link you can cut.
# Run as a non-root user with Postgres 16+ and python3. Uses ports 6401, 6402, 6500.
# Everything lives in a fresh temp folder that is removed at the end.
# Usage: PGBIN=/usr/lib/postgresql/16/bin bash 101-split-brain-lab.sh
export PATH="${PGBIN:-/usr/lib/postgresql/16/bin}:$PATH" PGUSER=postgres
W=$(mktemp -d /var/tmp/splitlab.XXXXXX); cd "$W" || exit 1; F=
stop(){ [ -n "$F" ] && kill "$F" 2>/dev/null; for d in east west; do [ -d $d ] && pg_ctl -D $d -m immediate stop >/dev/null 2>&1; done; rm -rf "$W/east" "$W/west"; F=; }
trap 'stop; cd /; rm -rf "$W"' EXIT
cat > fwd.py <<'P'
# A dumb TCP forwarder. Killing it is the "network cut".
import socket,threading
s=socket.socket();s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1);s.bind(("127.0.0.1",6500));s.listen(9)
def p(a,b):
    try:
        while d:=a.recv(65536): b.sendall(d)
    except OSError: pass
    a.close();b.close()
while 1:
    c,_=s.accept();u=socket.create_connection(("127.0.0.1",6401))
    for x,y in((c,u),(u,c)): threading.Thread(target=p,args=(x,y),daemon=True).start()
P
q(){ psql -h 127.0.0.1 -p "$1" -d postgres -XqAt -c "$2" 2>&1; }
cut_link(){ kill "$F"; wait "$F" 2>/dev/null; F=; echo "-- link cut"; }
setup(){
  initdb -D east -U postgres -A trust -k >/dev/null
  printf "port=6401\nwal_log_hints=on\nunix_socket_directories='%s'\nwal_keep_size=256MB\n" "$W" >> east/postgresql.conf
  pg_ctl -D east -l east.log -w start >/dev/null
  python3 fwd.py & F=$!; sleep 1
  pg_basebackup -h 127.0.0.1 -p 6500 -D west -R -X stream
  sed -i "s/user=postgres/user=postgres application_name=west/" west/postgresql.auto.conf
  echo "port=6402" >> west/postgresql.conf
  pg_ctl -D west -l west.log -w start >/dev/null; sleep 2
  q 6401 "create table t(id bigserial primary key, side text)"
}

echo "=== RUN A: async replication, no fencing"; setup
for _ in $(seq 200); do q 6401 "insert into t(side) values('before')"; done; sleep 1
echo "west rows before cut: $(q 6402 'select count(*) from t')"
cut_link
for _ in $(seq 50); do q 6401 "insert into t(side) values('east-after-cut') returning 1"; done | grep -c '^1$' | sed 's/^/acknowledged by east during the cut: /'
q 6402 "select pg_promote()" >/dev/null
for _ in $(seq 300); do q 6402 "insert into t(side) values('west-new-primary')"; done
echo "read-only? east=$(q 6401 'select pg_is_in_recovery()') west=$(q 6402 'select pg_is_in_recovery()')"
echo "[east]"; q 6401 "select side,count(*),min(id),max(id) from t group by 1 order by 3"
echo "[west]"; q 6402 "select side,count(*),min(id),max(id) from t group by 1 order by 3"
echo "same id, different row: $(join -t'|' <(q 6401 'select id,side from t'|sort -t'|' -k1,1) <(q 6402 'select id,side from t'|sort -t'|' -k1,1) | awk -F'|' '$2!=$3' | wc -l)"
pg_ctl -D east -w -m fast stop >/dev/null
pg_rewind -D east --source-server="host=127.0.0.1 port=6402 user=postgres dbname=postgres" 2>&1 | tail -1
sed -i 's/6402/6401/' east/postgresql.conf; touch east/standby.signal
echo "primary_conninfo='host=127.0.0.1 port=6402 user=postgres'" >> east/postgresql.auto.conf
pg_ctl -D east -l east.log -w start >/dev/null; sleep 2
echo "[east after pg_rewind]"; q 6401 "select side,count(*) from t group by 1 order by 1"
stop

echo "=== RUN B: synchronous replication"; setup
q 6401 "alter system set synchronous_standby_names='west'"; q 6401 "select pg_reload_conf()" >/dev/null; sleep 2
for _ in $(seq 200); do q 6401 "insert into t(side) values('before')"; done
cut_link
PGOPTIONS="-c statement_timeout=1000" timeout -s KILL 6 psql -h 127.0.0.1 -p 6401 -d postgres -XqAt -c "insert into t(side) values('stmt-timeout-1s')" & wait $! 2>/dev/null
echo "client with statement_timeout=1s, killed by the lab at 6s, exit code $?"
echo "still waiting: $(q 6401 "select wait_event from pg_stat_activity where wait_event='SyncRep'")"
q 6401 "insert into t(side) values('cancelled') returning 1" > cancel.out & C=$!
sleep 1; q 6401 "select pg_cancel_backend(pid) from pg_stat_activity where wait_event='SyncRep'" >/dev/null; wait $C
echo "[cancelled client saw]"; cat cancel.out
echo "[east]"; q 6401 "select side,count(*) from t group by 1 order by 1"
q 6402 "select pg_promote()" >/dev/null
echo "[west after promotion]"; q 6402 "select side,count(*) from t group by 1 order by 1"
