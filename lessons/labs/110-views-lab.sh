#!/usr/bin/env bash
# Day 110 lab. How do you keep a total fresh without counting everything again?
# Real Postgres 16, all parts run on one server, one after another. Needs gcc. About 1 minute, 2 GB of disk.
# Run as a non-root user. Uses port 6434. Everything lives in a temp folder, removed at the end.
# Usage: PGBIN=/usr/lib/postgresql/16/bin bash 110-views-lab.sh
export PATH="${PGBIN:-/usr/lib/postgresql/16/bin}:$PATH" PGUSER=postgres PGHOST=127.0.0.1 PGPORT=6434 PGDATABASE=postgres
W=$(mktemp -d /var/tmp/viewslab.XXXXXX); cd "$W" || exit 1
trap '[ -d "$W/pg" ] && pg_ctl -D "$W/pg" -m immediate stop >/dev/null 2>&1; cd /; rm -rf "$W"' EXIT
# Add 1 ms to every "is it safely on disk?" call, so this behaves like a network disk.
cat > slow.c <<'C'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <unistd.h>
int fdatasync(int fd){ static int(*r)(int); if(!r) r=dlsym(RTLD_NEXT,"fdatasync"); usleep(1000); return r(fd); }
C
gcc -shared -fPIC -o slow.so slow.c -ldl || exit 1
initdb -D pg -U postgres -A trust >/dev/null || exit 1
LD_PRELOAD="$W/slow.so" pg_ctl -D pg -w -o "-p 6434 -k $W -c shared_buffers=2GB -c max_wal_size=8GB -c max_connections=200 -c autovacuum=off -c deadlock_timeout=200ms -c log_min_messages=fatal" -l pg.log start >/dev/null || exit 1
q(){ psql -XqAt "$@"; }
ms(){ q -c '\timing on' -c "$1" | sed -n 's/^Time: \([0-9.]*\) ms.*/\1/p'; }
row(){ printf "  %-62s %s\n" "$1" "$2"; }
bench(){ # file clients seconds
  pgbench -n -M prepared -f "$1" -c "$2" -j 2 -T "$3" 2>/dev/null | awk '/latency average/{l=$4} /^tps/{printf "%.0f writes/s, average %.1f ms", $3, l}'; }

echo "A. 10 million views of 20,000 scenes. What are the totals?"
q <<'Q'
create table views(id bigserial primary key, scene int not null, secs int not null);
insert into views(scene,secs) select 1+(random()*19999)::int, 1+(random()*59)::int from generate_series(1,10000000);
vacuum analyze views;
create materialized view mv as select scene,count(*) n,sum(secs) s from views group by scene;
create unique index on mv(scene);
create table totals(scene int primary key, n bigint not null, s bigint not null) with (fillfactor=50);
insert into totals select * from mv; vacuum analyze totals;
Q
row "count everything (ms)" "$(ms 'select count(*),sum(n) from (select scene,count(*) n,sum(secs) from views group by scene) x')"
row "add 1,000 new views, refresh the materialized view (ms)" "$(q -c 'insert into views(scene,secs) select 1+(random()*19999)::int,5 from generate_series(1,1000)'; ms 'refresh materialized view mv')"
row "same, REFRESH CONCURRENTLY (ms)" "$(ms 'refresh materialized view concurrently mv')"
q -c "create table batch as select 1+(random()*19999)::int scene, 5 secs from generate_series(1,1000)"
row "add only the 1,000 new views to a totals table (ms)" "$(ms 'insert into totals select scene,count(*),sum(secs) from batch group by scene on conflict(scene) do update set n=totals.n+excluded.n, s=totals.s+excluded.s')"
row "read one total from the totals table (ms)" "$(ms 'select n from totals where scene=7')"

echo "B. 64 writers, every view is for ONE popular scene, disk with 1 ms confirm"
q <<'Q'
create table raw(id bigserial primary key, scene int, secs int);
create table hot(scene int primary key, n bigint, s bigint) with (fillfactor=50); insert into hot values(1,0,0);
create table delta(id bigserial primary key, scene int, dn int, ds int);
Q
echo "begin; insert into raw(scene,secs) values(1,5); update hot set n=n+1,s=s+5 where scene=1; commit;" | sed 's/; /;\n/g' > now.sql
echo "begin; insert into raw(scene,secs) values(1,5); insert into delta(scene,dn,ds) values(1,1,5); commit;" | sed 's/; /;\n/g' > note.sql
row "update the total inside each write" "$(bench now.sql 64 3)"
row "leave a note (delta row), total it later" "$(bench note.sql 64 3)"
FOLD='with d as (delete from delta returning scene,dn,ds) insert into hot select scene,sum(dn),sum(ds) from d group by scene on conflict(scene) do update set n=hot.n+excluded.n, s=hot.s+excluded.s'
c=$(q -c 'select count(*) from delta'); row "folding those $c notes into the total (ms)" "$(ms "$FOLD")"
row "raw rows, total, after folding (must match)" "$(q -c 'select (select count(*) from raw), n from hot')"

echo "C. Folding while 32 writers keep writing: two ways to choose which notes to fold"
q -c "create table mark(last bigint); insert into mark values(0); create table t1(n bigint); insert into t1 values(0); create table t2(n bigint); insert into t2 values(0); truncate delta restart identity; create table delta2(like delta including all); create sequence real_n;"
cat > w.sql <<'Q'
begin;
insert into delta(scene,dn,ds) values(1,1,5);
insert into delta2(scene,dn,ds) values(1,1,5);
\sleep 2 ms
commit;
Q
pgbench -n -f w.sql -c 32 -j 2 -T 3 >/dev/null 2>&1 & P=$!
while kill -0 $P 2>/dev/null; do
 q -c "with m as (select last from mark), d as (select max(id) hi,count(*) c from delta,m where id>m.last), u as (update mark set last=d.hi from d where d.hi is not null) update t1 set n=n+d.c from d" \
   -c "with d as (delete from delta2 returning dn) update t2 set n=n+(select count(*) from d)"; sleep 0.05; done; wait $P
q -c "with m as (select last from mark), d as (select max(id) hi,count(*) c from delta,m where id>m.last), u as (update mark set last=d.hi from d where d.hi is not null) update t1 set n=n+d.c from d" -c "with d as (delete from delta2 returning dn) update t2 set n=n+(select count(*) from d)"
R=$(q -c 'select count(*) from delta')
row "true number of writes" "$R"
row "bookmark (id > last seen): total, missing" "$(q -c "select n, $R-n from t1")"
row "delete the notes you count, same transaction: total, missing" "$(q -c "select n, $R-n from t2")"

echo "D. The join trap: a view of paid orders = orders JOIN customers, kept by triggers"
join(){ # $1 = statement run first inside each trigger ('' or a lock)
q <<Q
set client_min_messages=warning;
drop table if exists o,c,jv cascade;
create table o(id int primary key, cust int); create table c(id int primary key); create table jv(o int, c int);
create or replace function fo() returns trigger language plpgsql as \$\$ begin $1 insert into jv select new.id,c.id from c where c.id=new.cust; return null; end \$\$;
create or replace function fc() returns trigger language plpgsql as \$\$ begin $1 insert into jv select o.id,new.id from o where o.cust=new.id; return null; end \$\$;
create trigger t after insert on o for each row execute function fo();
create trigger t after insert on c for each row execute function fc();
Q
{ for i in $(seq 200); do echo "begin; insert into o values($i,$i); select pg_sleep(0.005); commit;"; done; } > o.sql
{ for i in $(seq 200); do echo "begin; insert into c values($i); select pg_sleep(0.005); commit;"; done; } > c.sql
q -f o.sql >/dev/null & A=$!; q -f c.sql >/dev/null & B=$!; wait $A $B
q -c "select (select count(*) from o join c on c.id=o.cust)||' real, '||(select count(*) from jv)||' in the view'"; }
row "each side looks up the other, no lock" "$(join '')"
row "same, but one writer at a time (lock before looking)" "$(join 'perform pg_advisory_xact_lock(42);')"

echo "E. Two totals per write, 32 writers, 20 scenes: deadlocks in 3 s"
q -c "create table few(scene int primary key,n bigint); insert into few select g,0 from generate_series(1,20) g"
printf '\\set a random(1,20)\n\\set b random(1,20)\nbegin;\nupdate few set n=n+1 where scene=:a;\nupdate few set n=n+1 where scene=:b;\ncommit;\n' > any.sql
printf '\\set a random(1,20)\n\\set b random(1,20)\nbegin;\nupdate few set n=n+1 where scene=least(:a,:b);\nupdate few set n=n+1 where scene=greatest(:a,:b);\ncommit;\n' > sorted.sql
for f in any sorted; do a=$(q -c "select deadlocks from pg_stat_database where datname='postgres'"); r=$(pgbench -n --max-tries=100 -f $f.sql -c 32 -j 2 -T 3 2>/dev/null | awk '/^tps/{printf "%.0f writes/s", $3}'); sleep 1.2; b=$(q -c "select deadlocks from pg_stat_database where datname='postgres'"); row "$f order" "$((b-a)) deadlocks, $r"; done

echo "F. One hot total, 8 writers, and somebody's slow report holding an old snapshot"
echo "update hot set n=n+1 where scene=1;" > u.sql
fresh(){ q -c "truncate hot" -c "insert into hot values(1,0,0)"; }
run6(){ for i in 1 2 3; do printf "%s " "$(pgbench -n -M prepared -f u.sql -c 8 -j 2 -T 3 2>/dev/null | awk '/^tps/{printf "%.0f", $3}')"; done; }
size(){ q -c "select pg_size_pretty(pg_relation_size('hot'))"; }
q -c "alter system set synchronous_commit=off" -c "select pg_reload_conf()" >/dev/null   # remove the disk wait, so we see only the cost of old versions
fresh; row "no report: updates/s in three 3 s windows" "$(run6)"; row "  table size, time to read the one total (ms)" "$(size), $(ms 'select n from hot where scene=1')"
fresh; psql -Xqc "begin isolation level repeatable read; select count(*) from hot; select pg_sleep(60); commit" >/dev/null 2>&1 & H=$!; sleep 0.5
row "report open: updates/s in three 3 s windows" "$(run6)"; row "  table size, time to read the one total (ms)" "$(size), $(ms 'select n from hot where scene=1')"
q -c "select pg_terminate_backend(pid) from pg_stat_activity where query like 'begin isolation%' and pid<>pg_backend_pid()" >/dev/null; wait $H 2>/dev/null
row "report ended: updates/s in three 3 s windows" "$(run6)"

echo "G. Taking things away: delete one view. Which totals can be fixed by subtracting?"
q <<'Q'
create table s(id int primary key, secs int); insert into s select g, g from generate_series(1,1000000) g;
create table agg as select count(*) n,sum(secs) s,max(secs) m from s;
delete from s where id=1000000;
update agg set n=n-1, s=s-1000000;
Q
row "count, sum, max after subtracting" "$(q -c 'select n,s,m from agg')"
row "count, sum, max for real" "$(q -c 'select count(*),sum(secs),max(secs) from s')"

echo "H. The Supabase version from section 6: retries, exact reads, and who can read what"
q >/dev/null <<'Q'
set client_min_messages=warning;
create role authenticated nologin;
create table embed_events(event_id uuid primary key, scene int not null, at timestamptz not null default now());
create table embed_notes(id bigserial primary key, scene int not null, dn int not null);
create table embed_totals(scene int primary key, n bigint not null);
create function record_view(e uuid, sc int) returns void language sql as $$
  with fresh as (insert into embed_events(event_id,scene) values(e,sc) on conflict do nothing returning scene)
  insert into embed_notes(scene,dn) select scene,1 from fresh $$;
create function fold_notes() returns void language plpgsql as $$ begin
  if not pg_try_advisory_xact_lock(110) then return; end if;
  with d as (delete from embed_notes where id in (select id from embed_notes order by id limit 50000) returning scene,dn),
       g as (select scene,sum(dn) n from d group by scene order by scene)
  insert into embed_totals as t select scene,n from g on conflict(scene) do update set n=t.n+excluded.n;
end $$;
select record_view('00000000-0000-0000-0000-000000000001',7);
select record_view('00000000-0000-0000-0000-000000000001',7);
select fold_notes();
select record_view('00000000-0000-0000-0000-000000000001',7);
select record_view('00000000-0000-0000-0000-000000000002',7);
Q
row "2 real views, one sent 3 times: folded, plus waiting notes" "$(q -c "select (select n from embed_totals where scene=7), (select coalesce(sum(dn),0) from embed_notes where scene=7)")"
q <<'Q'
create table secret(team int, n int); insert into secret values(1,10),(2,20);
alter table secret enable row level security;
create policy mine on secret for select to authenticated using (team=1);
create materialized view secret_mv as select * from secret;
grant select on secret, secret_mv to authenticated;
Q
row "team 1 sees: rows in the table, rows in the materialized view" "$(q -c 'set role authenticated' -c 'select (select count(*) from secret),(select count(*) from secret_mv)')"
