#!/usr/bin/env bash
# Day 107 lab. Can Postgres tell everyone "something changed" without freezing its own commits?
# Real Postgres 16. Needs gcc, python3 with venv, internet for "pip install psycopg2-binary".
# Takes about 1 minute (parts share one server and measure speed, so they run one at a time). Run as a non-root user. Uses port 6433. Everything lives in a temp folder, removed at the end.
# Usage: PGBIN=/usr/lib/postgresql/16/bin bash 107-notify-lab.sh
export PATH="${PGBIN:-/usr/lib/postgresql/16/bin}:$PATH" PGUSER=postgres PGHOST=127.0.0.1 PGPORT=6433 PGDATABASE=postgres
W=$(mktemp -d /var/tmp/notifylab.XXXXXX); cd "$W" || exit 1
trap '[ -d "$W/pg" ] && pg_ctl -D "$W/pg" -m immediate stop >/dev/null 2>&1; cd /; rm -rf "$W"' EXIT
python3 -m venv v && v/bin/pip -q install --disable-pip-version-check psycopg2-binary || exit 1

# This machine's disk confirms a write in about 0.03 ms. Many cloud disks take around 1 ms.
# This shim adds 1 ms to every "is it safely on disk?" call, so the lab behaves like a network disk.
cat > slow.c <<'C'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <unistd.h>
int fdatasync(int fd){ static int(*r)(int); if(!r) r=dlsym(RTLD_NEXT,"fdatasync"); usleep(1000); return r(fd); }
C
gcc -shared -fPIC -o slow.so slow.c -ldl || exit 1
initdb -D pg -U postgres -A trust >/dev/null || exit 1
start(){ LD_PRELOAD="$1" pg_ctl -D pg -w -o "-p 6433 -k $W -c shared_buffers=1GB -c max_wal_size=8GB -c max_connections=1000 -c autovacuum=off" -l pg.log start >/dev/null || exit 1; }
start "$W/slow.so"
cat > schema.sql <<'Q'
create table changes(id bigserial primary key, xid xid8 not null default pg_current_xact_id(), at timestamptz not null default clock_timestamp(), body text);
create index on changes(xid,id);
Q
createdb other; for d in postgres other; do psql -qX -d $d -f schema.sql; done
printf "begin;\ninsert into changes(body) values('x');\nselect pg_notify('feed','x');\ncommit;\n" > notify.sql
printf "begin;\ninsert into changes(body) values('x');\nselect 'x';\ncommit;\n" > quiet.sql   # same round trips, no NOTIFY

cat > listen.py <<'PY'
import psycopg2, sys, time, select
# hold N listening connections: "feed" = really subscribed, "other" = subscribed to something else
n,ch=int(sys.argv[1]),sys.argv[2]; cs=[]
for i in range(n):
    c=psycopg2.connect(''); c.autocommit=True; c.cursor().execute(f'listen {ch}'); cs.append(c)
print('ready',flush=True)
while True:
    for c in select.select(cs,[],[],1)[0]: c.poll(); c.notifies.clear()
PY
listeners(){ mkfifo r; v/bin/python listen.py $1 $2 > r & L=$!; read -r _ < r; rm r; }
nolisten(){ kill $L; wait $L 2>/dev/null; sleep 0.3; }
bench(){ # file clients db
  pgbench -n -M prepared -f $1 -c $2 -j 2 -T 2 -d $3 2>/dev/null | awk '/latency average/{l=$4} /^tps/{printf "%7.0f commits/s, average %.1f ms", $3, l}'; }
row(){ printf "  %-58s %s\n" "$1" "$2"; }

echo "A. One listener, disk with 1 ms confirm"; listeners 1 feed
for c in 1 16 64; do row "$c writers, no NOTIFY" "$(bench quiet.sql $c postgres)"; row "$c writers, NOTIFY in every transaction" "$(bench notify.sql $c postgres)"; done
( pgbench -n -M prepared -f notify.sql -c 64 -j 2 -T 2 >/dev/null 2>&1 ) & P=$!; sleep 1
echo "  What the 64 were waiting for, sampled once:"
psql -XAtc "select '    '||count(*)||' x '||coalesce(wait_event_type||':'||wait_event,'running') from pg_stat_activity where application_name='pgbench' group by wait_event_type,wait_event order by count(*) desc limit 3"
psql -XAtc "select '    lock: '||locktype||', database '||database||', object '||classid::regclass||' '||objid||', '||mode||', waiting '||count(*) from pg_locks where not granted group by locktype,database,classid,objid,mode order by count(*) desc limit 1"; wait $P
echo "B. Coalesced doorbell: 64 quiet writers, one ringer sending 20 NOTIFY a second"
( pgbench -n -f <(echo "select pg_notify('feed','x');") -c 1 -R 20 -T 2 >/dev/null 2>&1 ) & P=$!; row "64 writers" "$(bench quiet.sql 64 postgres)"; wait $P
echo "C. Neighbours: 32 writers in this database, 32 in ANOTHER database on the same server"
row "NOTIFY writers, other database idle" "$(bench notify.sql 32 postgres)"
( bench notify.sql 32 other >/dev/null ) & P=$!; row "NOTIFY writers, other database also uses NOTIFY" "$(bench notify.sql 32 postgres)"; wait $P
( bench notify.sql 32 other >/dev/null ) & P=$!; row "writers without NOTIFY, other database uses NOTIFY" "$(bench quiet.sql 32 postgres)"; wait $P
nolisten
pg_ctl -D pg -w stop >/dev/null; start ""
echo "D. Same as A at 64 writers, but on this machine's fast disk"; listeners 1 feed
row "no NOTIFY" "$(bench quiet.sql 64 postgres)"; row "NOTIFY" "$(bench notify.sql 64 postgres)"; nolisten
echo "E. 300 connections listening to a DIFFERENT channel, 16 NOTIFY writers, fast disk"
row "0 bystanders" "$(bench notify.sql 16 postgres)"; listeners 300 other; row "300 bystanders" "$(bench notify.sql 16 postgres)"; nolisten
pg_ctl -D pg -w stop >/dev/null; start "$W/slow.so"

cat > feed.py <<'PY'
import psycopg2, random, select, statistics, threading, time
def conn(auto=True):
    c=psycopg2.connect(''); c.autocommit=auto; return c
def reset():
    conn().cursor().execute('truncate changes restart identity')
SAFE="select id,xid::text,extract(epoch from at)::float8 from changes where (xid,id)>(%s::xid8,%s) and xid<pg_snapshot_xmin(pg_current_snapshot()) order by xid,id"
NAIVE="select id,xid::text,extract(epoch from at)::float8 from changes where id>%s order by id"
class Reader:
    def __init__(s,safe=True): s.c=conn().cursor(); s.x='0'; s.i=0; s.safe=safe; s.seen=set(); s.lat=[]; s.reads=0
    def read(s):
        s.reads+=1
        s.c.execute(SAFE,(s.x,s.i)) if s.safe else s.c.execute(NAIVE,(s.i,))
        now=time.time()
        for i,x,at in s.c.fetchall(): s.seen.add(i); s.lat.append((now-at)*1000); s.i=i; s.x=x
def writers(n,secs,slow=0,ring=None):
    """n writers. A share `slow` of transactions stay open 5 to 30 ms after the insert."""
    def w(k):
        r=random.Random(k); c=conn(False); q=c.cursor(); end=time.time()+secs
        while time.time()<end:
            q.execute("insert into changes(body) values('x')")
            if r.random()<slow: time.sleep(r.uniform(.005,.03))
            c.commit(); dirty.set(); time.sleep(.004)
    ts=[threading.Thread(target=w,args=(k,)) for k in range(n)]; [t.start() for t in ts]; return ts
dirty=threading.Event()
def total(): c=conn().cursor(); c.execute('select count(*) from changes'); return c.fetchone()[0]

print('F. The bookmark trap: 8 writers for 4 s, 5% of transactions finish 5 to 30 ms late, reader polls every 20 ms')
reset(); a,b=Reader(False),Reader(True); ts=writers(8,4,.05)
while any(t.is_alive() for t in ts): a.read(); b.read(); time.sleep(.02)
time.sleep(.1); a.read(); b.read(); n=total()
print(f'  id > last_id:            {n-len(a.seen)} of {n} changes never seen\n  only finished xids:      {n-len(b.seen)} of {n} changes never seen')

print('G. A listener that disconnects for 1 s of a 3 s run (a deploy, a lost connection)')
reset(); l=conn(); l.cursor().execute('listen feed'); got=0; ring=conn().cursor(); r=Reader(); stop=False
def bell():
    while not stop:
        if dirty.is_set(): dirty.clear(); ring.execute("select pg_notify('feed','')")
        time.sleep(.05)
def direct(secs):   # a NOTIFY per row that carries the row id as the message
    c=conn(False); q=c.cursor(); end=time.time()+secs
    while time.time()<end: q.execute("insert into changes(body) values('x') returning id"); i=q.fetchone()[0]; q.execute("select pg_notify('feed',%s)",(str(i),)); c.commit(); time.sleep(.004)
t=threading.Thread(target=direct,args=(3,)); t0=time.time(); t.start(); down=False
while t.is_alive():
    e=time.time()-t0
    if 1<e<2:
        if not down: l.close(); down=True
        time.sleep(.01); continue
    if down and l.closed: l=conn(); l.cursor().execute('listen feed')
    if select.select([l],[],[],.05)[0]: l.poll(); got+=len(l.notifies); l.notifies.clear()
time.sleep(.1); l.poll(); got+=len(l.notifies); r.read(); n=total()
print(f'  message IS the data:     {n-got} of {n} changes lost\n  message is a doorbell, data read from the table after reconnect: {n-len(r.seen)} of {n} lost')

print('H. How late does the reader see a change? 8 writers, 3 s each')
def show(name,r,n): s=sorted(r.lat); print(f'  {name:<38} typical {s[len(s)//2]:6.0f} ms, slowest 1% {s[int(len(s)*.99)]:6.0f} ms, reads {r.reads}, missed {n-len(r.seen)}')
for name,every in (('poll every 1 s',1),('poll every 100 ms',.1)):
    reset(); r=Reader(); ts=writers(8,3)
    while any(t.is_alive() for t in ts): r.read(); time.sleep(every)
    time.sleep(.1); r.read(); show(name,r,total())
reset(); r=Reader(); l=conn(); l.cursor().execute('listen feed'); b=threading.Thread(target=bell); b.start(); ts=writers(8,3)
while any(t.is_alive() for t in ts):
    if select.select([l],[],[],1)[0]: l.poll(); l.notifies.clear(); r.read()
time.sleep(.15); r.read(); stop=True; b.join(); show('doorbell, at most 20 rings a second',r,total())
PY
v/bin/python feed.py

echo "I. A listener that stops reading: it listens, then sits in an open transaction"
psql -qXAt >/dev/null <<'Q' &
listen feed;
begin; select 1; select pg_sleep(4);
Q
sleep 0.5; echo "select pg_notify('feed', repeat('x',7900)||random()) from generate_series(1,2000);" > big.sql
pgbench -n -f big.sql -c 1 -t 50 >/dev/null 2>&1
psql -XAtc "select '  after 100,000 messages of 7.9 kB the shared 8 GB queue is '||round(pg_notification_queue_usage()::numeric*100,1)||'% full'"; wait
