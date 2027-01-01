#!/usr/bin/env bash
# Day 111 lab. How do you show page 50,000 without reading the 49,999 pages before it?
# Real Postgres 16, one server, all parts one after another. About 100 seconds, 3 GB of disk.
# Run as a non-root user. Uses port 6435. Everything lives in a temp folder, removed at the end.
# Usage: PGBIN=/usr/lib/postgresql/16/bin bash 111-pages-lab.sh
export PATH="${PGBIN:-/usr/lib/postgresql/16/bin}:$PATH" PGUSER=postgres PGHOST=127.0.0.1 PGPORT=6435 PGDATABASE=postgres
W=$(mktemp -d /var/tmp/pageslab.XXXXXX); cd "$W" || exit 1
trap '[ -d "$W/pg" ] && pg_ctl -D "$W/pg" -m immediate stop >/dev/null 2>&1; cd /; rm -rf "$W"' EXIT
initdb -D pg -U postgres -A trust >/dev/null || exit 1
pg_ctl -D pg -w -o "-p 6435 -k $W -c shared_buffers=3GB -c max_wal_size=8GB -c max_connections=100 -c autovacuum=off -c jit=off -c max_parallel_workers_per_gather=0 -c synchronous_commit=off" -l pg.log start >/dev/null || exit 1
q(){ psql -XqAt -v ON_ERROR_STOP=1 "$@"; }
row(){ printf "  %-58s %s\n" "$1" "$2"; }
# Run the query 3 times, keep the middle time. Also report how many rows the scan stepped over.
ms(){ for _ in 1 2 3; do q -c '\timing on' -c "$1" | sed -n 's/^Time: \([0-9.]*\) ms.*/\1/p'; done | sort -n | sed -n 2p; }
pages8k(){ q -c "explain (analyze,buffers,timing off,costs off) $1" | sed -n 's/.*Buffers: shared //p' | head -1; }

echo "Loading 10 million scenes for 200 teams..."
q <<'Q'
create table scenes(id bigint primary key, team int not null, created_at timestamptz not null, likes int not null, title text not null);
insert into scenes select g, 1+(hashint8(g)&2147483647)%200, timestamptz '2026-01-01' + g*interval '2.5 seconds' + (random()*999999)*interval '1 microsecond',
  (random()*1000)::int, 'scene '||g||repeat('x',80) from generate_series(1,10000000) g;
create index scenes_new on scenes(created_at desc, id desc);
vacuum analyze scenes;
Q

echo "A. One page of 20, at different depths"
COLS="id,title,created_at"
for off in 0 1000 100000 1000000 5000000; do
  O="select $COLS from scenes order by created_at desc, id desc limit 20 offset $off"
  cur=$(q -F "','" -c "select created_at,id from scenes order by created_at desc,id desc limit 1 offset $((off>0?off-1:0))")
  K="select $COLS from scenes where (created_at,id) < ('$cur') order by created_at desc, id desc limit 20"
  D="select $COLS from scenes join (select id from scenes order by created_at desc,id desc limit 20 offset $off) p using(id) order by created_at desc,id desc"
  row "skip $off: offset | ids first, then rows | cursor (ms)" "$(ms "$O") | $(ms "$D") | $(ms "$K")"
done
row "8 KB blocks touched at 1,000,000, offset" "$(pages8k "select $COLS from scenes order by created_at desc, id desc limit 20 offset 1000000")"
cur=$(q -F "','" -c "select created_at,id from scenes order by created_at desc,id desc limit 1 offset 999999")
row "8 KB blocks touched at 1,000,000, cursor" "$(pages8k "select $COLS from scenes where (created_at,id) < ('$cur') order by created_at desc, id desc limit 20")"

echo "B. Same cursor, written two ways, 5,000,000 rows deep"
IFS='|' read -r T I <<<"$(q -c "select created_at,id from scenes order by created_at desc,id desc limit 1 offset 4999999")"
row "(created_at,id) < (T,I)  (ms)" "$(ms "select $COLS from scenes where (created_at,id) < ('$T',$I) order by created_at desc,id desc limit 20")"
row "created_at < T or (created_at = T and id < I)  (ms)" "$(ms "select $COLS from scenes where created_at < '$T' or (created_at='$T' and id < $I) order by created_at desc,id desc limit 20")"
row "created_at <= T and (the or above)  (ms)" "$(ms "select $COLS from scenes where created_at <= '$T' and (created_at < '$T' or (created_at='$T' and id < $I)) order by created_at desc,id desc limit 20")"

echo "C. A rare filter: the newest 20 scenes with exactly 7 likes, for team 42"
F="select $COLS from scenes where team=42 and likes=7 order by created_at desc,id desc limit 20"
row "cursor index only (created_at,id) (ms)" "$(ms "$F")"
q -c "create index scenes_team on scenes(team, likes, created_at desc, id desc)"
row "index that starts with the filters (ms)" "$(ms "$F")"
q -c "drop index scenes_team"

echo "D. 'Showing 1 to 20 of N'"
row "exact count(*) (ms)" "$(ms 'select count(*) from scenes')"
row "stop counting at 1,001 (ms)" "$(ms 'select count(*) from (select 1 from scenes limit 1001) x')"
row "the planner's estimate (ms)" "$(ms "select reltuples::bigint from pg_class where relname='scenes'")"

echo "E. Is every row shown exactly once? A reader walks 10,000 rows, 20 a page"
q <<'Q'
create table seen(id bigint);
create table small(id bigint primary key, created_at timestamptz not null, likes int not null);
create index on small(created_at desc,id desc); create index on small(likes desc,id desc);
create or replace procedure fill(per_stamp int) language sql as $$
  truncate small, seen;
  insert into small select g, timestamptz '2026-01-01'+((g-1)/per_stamp)*interval '137 microseconds', g%500 from generate_series(1,10000) g $$;
create or replace function verdict() returns text language sql as $$
  select format('missed %s, shown twice %s',(select count(*) from small where id<=10000 and id not in (select id from seen)),
                (select count(*) from (select id from seen where id<=10000 group by id having count(*)>1) x)) $$;
-- mode: what changes between pages
create or replace procedure walk_offset(mode text) language plpgsql as $$
declare n int; o int:=0; nid bigint:=20000; begin loop
  insert into seen select id from small order by created_at desc,id desc limit 20 offset o;
  get diagnostics n=row_count; exit when n=0; o:=o+20;
  if mode='insert' then nid:=nid+1; insert into small values(nid,'2027-01-01',0);
  elsif mode='delete' then delete from small where id=(select id from seen where id in (select id from small) order by id desc limit 1); end if;
end loop; end $$;
create or replace procedure walk_cursor(mode text, kind text) language plpgsql as $$
declare t timestamptz:='infinity'; i bigint:=9e18; l int:=2147483647; n int; nid bigint:=20000; begin loop
  create temp table pg on commit drop as select * from small where
    case kind when 'time only' then created_at < t when 'likes' then (likes,id) < (l,i) else (created_at,id) < (t,i) end
    order by case when kind='likes' then likes end desc, created_at desc, id desc limit 20;
  get diagnostics n=row_count; insert into seen select id from pg;
  if kind='likes' then select likes,id into l,i from pg order by likes,id limit 1;
  else select created_at,id into t,i from pg order by created_at,id limit 1; end if;
  if kind='js date' then t:=date_trunc('milliseconds',t); end if;
  drop table pg; exit when n=0;
  if mode='insert' then nid:=nid+1; insert into small values(nid,'2027-01-01',0);
  elsif mode='delete' then delete from small where id=(select id from seen where id in (select id from small) order by id desc limit 1);
  elsif mode='likes' then update small set likes=likes+(random()*100)::int where id in (select 1+(random()*9999)::int from generate_series(1,20)); end if;
end loop; end $$;
Q
t(){ row "$1" "$(q -c "call fill($2)" -c "select setseed(0.5)" -c "$3" -c 'select verdict()' | tail -1)"; }
t "offset, one new scene arrives per page" 1 "call walk_offset('insert')"
t "offset, one seen scene deleted per page" 1 "call walk_offset('delete')"
t "cursor (time,id), one new scene per page" 1 "call walk_cursor('insert','both')"
t "cursor (time,id), one seen scene deleted per page" 1 "call walk_cursor('delete','both')"
t "cursor on time only, imports of 50 share one time" 50 "call walk_cursor('none','time only')"
t "cursor (time,id), imports of 50 share one time" 50 "call walk_cursor('none','both')"
t "cursor (time,id), time cut to milliseconds (JS Date)" 1 "call walk_cursor('none','js date')"
t "cursor (likes,id), 20 scenes gain likes per page" 1 "call walk_cursor('likes','likes')"

echo "F. 16 shards, page of 20 after skipping 10,000. Rows each way must send to the merger"
q <<'Q'
do $$ begin for s in 0..15 loop
 execute format('create table shard%s as select id,title,created_at from scenes where id>9000000 and (hashint8(id)&15)=%s',s,s);
 execute format('create index on shard%s(created_at desc,id desc)',s); end loop; end $$;
analyze;
Q
cur=$(q -F "','" -c "select created_at,id from scenes order by created_at desc,id desc limit 1 offset 9999")
for s in $(seq 0 15); do q -c "select * from shard$s order by created_at desc,id desc limit 10020"; done > off.txt
for s in $(seq 0 15); do q -c "select * from shard$s where (created_at,id)<('$cur') order by created_at desc,id desc limit 20"; done > cur.txt
row "offset: rows, bytes" "$(wc -l <off.txt), $(wc -c <off.txt)"
row "cursor: rows, bytes" "$(wc -l <cur.txt), $(wc -c <cur.txt)"
row "same 20 rows after merging?" "$([ "$(sort -t'|' -k3,3r off.txt | sed -n '10001,10020p' | md5sum)" = "$(sort -t'|' -k3,3r cur.txt | head -20 | md5sum)" ] && echo yes || echo NO)"

echo "H. The Supabase version: RLS on, a team's own list, 30,000 rows deep"
q <<'Q'
create table proj(id uuid primary key default gen_random_uuid(), team int not null, created_at timestamptz not null, title text not null);
insert into proj(team,created_at,title) select 1+g%4, timestamptz '2026-01-01'+g*interval '1 second 137 microseconds','p'||g from generate_series(1,200000) g;
create index on proj(team, created_at desc, id desc); analyze proj;
alter table proj enable row level security;
create policy own on proj for select using (team = (select current_setting('app.team')::int));
create function next_page(p_team int, p_time timestamptz default 'infinity', p_id uuid default 'ffffffff-ffff-ffff-ffff-ffffffffffff')
returns setof proj language sql stable as $$
  select * from proj where team = p_team and (created_at, id) < (p_time, p_id)
  order by created_at desc, id desc limit 20 $$;
create role web login; grant select on proj to web;
Q
IFS='|' read -r T I <<<"$(q -c "select created_at,id from proj where team=1 order by created_at desc,id desc limit 1 offset 29999")"
export PGUSER=web PGOPTIONS="-c app.team=1"
body="from proj where team=1 and created_at <= '$T' and (created_at < '$T' or (created_at='$T' and id < '$I')) order by created_at desc,id desc limit 20"
row "database function, row comparison (ms)" "$(ms "select * from next_page(1,'$T','$I')")"
row "filters you can write in supabase-js (ms)" "$(ms "select * $body")"
row "supabase-js .range() equivalent, offset 30000 (ms)" "$(ms "select * from proj where team=1 order by created_at desc,id desc limit 20 offset 30000")"
row "all three return the same 20?" "$([ "$(q -c "select id from next_page(1,'$T','$I')"|md5sum)" = "$(q -c "select id $body"|md5sum)" ] && [ "$(q -c "select id from next_page(1,'$T','$I')"|md5sum)" = "$(q -c "select id from proj where team=1 order by created_at desc,id desc limit 20 offset 30000"|md5sum)" ] && echo yes || echo NO)"
row "blocks touched, function form vs offset" "$(pages8k "select * from proj where team=1 and (created_at,id) < ('$T','$I') order by created_at desc,id desc limit 20") vs $(pages8k "select * from proj where team=1 order by created_at desc,id desc limit 20 offset 30000")"
row "rows seen when asking for team 2 with a forged cursor" "$(q -c "select count(*) from next_page(2)")"
row "time as JSON keeps microseconds" "$(q -c "select to_json(timestamptz '2026-01-01 00:00:00.000137+00')")"
export PGUSER=postgres; unset PGOPTIONS

echo "G. 10 shared connections, 400 requests/s arriving. A few are a crawler on a deep page (skip 2,000,000)"
echo '\set i random(1,10000000)
select title from scenes where id=:i;' > quick.sql
echo "select $COLS from scenes order by created_at desc,id desc limit 20 offset 2000000;" > deep.sql
cur=$(q -F "','" -c "select created_at,id from scenes order by created_at desc,id desc limit 1 offset 1999999")
echo "select $COLS from scenes where (created_at,id)<('$cur') order by created_at desc,id desc limit 20;" > seek.sql
g(){ # label, other script, weight out of 400
  rm -f lg.*; pgbench -n -M simple -c 10 -j 1 -T 7 -R 400 --random-seed=7 -l --log-prefix=lg -f quick.sql@$((400-$3)) -f "$2"@"$3" >/dev/null 2>&1
  # log: client txn latency script epoch us lag. Latency includes time spent waiting for a free connection.
  cat lg.* | awk '$4==0 && $3!="failed" && $3!="skipped"{print $3/1000}' | sort -n | awk -v l="$1" '{a[NR]=$1} END{printf "  %-58s typical %.1f ms, slowest 1%% over %.0f ms, answered %d\n",l,a[int(NR/2)+1],a[int(NR*.99)],NR}'; }
g "quick requests, no crawler" quick.sql 1
g "crawler 1% of requests (4/s), offset" deep.sql 4
g "crawler 4% of requests (16/s), offset" deep.sql 16
g "crawler 10% of requests (40/s), offset" deep.sql 40
g "crawler 10% of requests (40/s), cursor" seek.sql 40
