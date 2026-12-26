#!/usr/bin/env bash
# Day 105 lab. How can one routine ANALYZE take down a database that nobody changed?
# Real Postgres. Needs python3 with venv, internet for "pip install psycopg2-binary", Postgres 16+.
# Takes about 90 seconds. Run as a non-root user. Uses port 6432. Everything lives in a temp folder, removed at the end.
# Usage: PGBIN=/usr/lib/postgresql/16/bin bash 105-plan-flip-lab.sh
export PATH="${PGBIN:-/usr/lib/postgresql/16/bin}:$PATH" PGUSER=postgres PGHOST=127.0.0.1 PGPORT=6432
W=$(mktemp -d /var/tmp/planlab.XXXXXX); cd "$W" || exit 1
trap '[ -d "$W/pg" ] && pg_ctl -D "$W/pg" -m immediate stop >/dev/null 2>&1; cd /; rm -rf "$W"' EXIT
python3 -m venv v && v/bin/pip -q install --disable-pip-version-check psycopg2-binary || exit 1
initdb -D pg -U postgres -A trust >/dev/null && pg_ctl -D pg -w -o "-p 6432 -k $W -c shared_buffers=1GB -c max_wal_size=8GB -c autovacuum=off -c jit=off -c max_parallel_workers_per_gather=0" -l pg.log start >/dev/null || exit 1

cat > lab.py <<'PY'
import psycopg2, queue, re, statistics, threading, time
def conn():
    c=psycopg2.connect(''); c.autocommit=True; return c
db=conn().cursor()
def q(s):
    db.execute(s); return db.fetchall() if db.description else None
# --- 3,000,000 embeds. 1 in 1,500 has a pinned scene; for the rest the column is NULL.
# --- The sample is cut to 3,000 rows (target 10), so the odds match 30,000 rows sampled
# --- (the Postgres default) from a table of 30 million with 20,000 non-null values.
q("""create table embeds(id bigint primary key, tenant int, pinned_scene bigint);
insert into embeds select i, i%500, case when i%1500=0 then i/1500 end from generate_series(1,3000000) i;
create index embeds_pinned on embeds(pinned_scene) where pinned_scene is not null;
create table views(id bigint primary key, scene bigint, day date);
insert into views select i, 1+(i::bigint*7919)%100000, date '2026-12-26'-(i%300)::int from generate_series(1,600000) i;
create index views_day on views(day);
alter table embeds alter pinned_scene set statistics 10; alter table embeds alter id set statistics 10; alter table embeds alter tenant set statistics 10;""")
q("vacuum analyze")
REPORT="select count(*) from embeds e join views v on v.scene=e.pinned_scene where e.pinned_scene is not null and v.day='2026-12-26'"
def plan(s=REPORT):
    t='\n'.join(r[0] for r in q('explain '+s)); return 'Nested Loop' if 'Nested Loop' in t else 'Hash Join' if 'Hash Join' in t else 'Merge Join' if 'Merge Join' in t else 'other'
def est(): return int(re.search(r'rows=(\d+)',q("explain select * from embeds where pinned_scene is not null")[0][0])[1])
def ms(s=REPORT,k=5):
    r=[]
    for _ in range(k): a=time.perf_counter(); q(s); r.append((time.perf_counter()-a)*1000)
    return statistics.median(r)
def until_missed(want):   # repeat ANALYZE until its random sample does / does not contain a pinned row
    n=0
    while True:
        q('analyze embeds'); n+=1
        if (q("select null_frac from pg_stats where tablename='embeds' and attname='pinned_scene'")[0][0]==1)==want: return n
def lottery(k=100):
    e=[];p=[];t=[]
    for _ in range(k): q('analyze embeds'); e.append(est()); p.append(plan()); t.append(ms(k=1))
    miss=sum(x<=1 for x in e)
    print(f'   {k} ANALYZE runs: {miss} saw no pinned rows. Estimates {min(e)} to {max(e):,}, truth 2,000.')
    for n in sorted(set(p)): x=[b for a,b in zip(p,t) if a==n]; print(f'   {n:12} chosen {len(x):3} times, median {statistics.median(x):7.1f} ms, worst {max(x):7.1f} ms')
print('[1] THE ANALYZE LOTTERY. Same data, same query, 100 fresh samples'); lottery()
print('    chance a 3,000-row sample misses all 2,000 rows: %.1f%%'%(100*(1-1/1500)**3000))
until_missed(True); print('\n    the bad plan:'); [print('   ',r[0]) for r in q('explain (analyze, costs on, timing off) '+REPORT)]

print('\n[2] LIVE TRAFFIC. 400 cheap lookups/s + 40 reports/s, 8 connections, client gives up after 1 s')
print('    Bad ANALYZE at second 3, good ANALYZE at second 7. Answers in time, per second.')
def run(name, report_timeout=None, bulkhead=False, secs=12):
    until_missed(False); qs={'l':queue.Queue()}; qs['r']=queue.Queue() if bulkhead else qs['l']
    ok={'l':[0]*(secs+40),'r':[0]*(secs+40)}; stop=threading.Event(); T0=time.perf_counter()+.5; lk=threading.Lock()
    def worker(src):
        c=conn().cursor()
        while not stop.is_set():
            try: kind,t=src.get(timeout=.1)
            except queue.Empty: continue
            try:
                if kind=='l': c.execute('select tenant from embeds where id=%s',(int(t*1e6)%3000000+1,))
                else:
                    if report_timeout: c.execute(f'set statement_timeout={report_timeout}')
                    c.execute(REPORT)
                good=True
            except psycopg2.errors.QueryCanceled: good=False
            if kind=='r' and report_timeout: c.execute('set statement_timeout=0')
            if good and time.perf_counter()-T0-t<1:
                with lk: ok[kind][int(t)]+=1
    ws=[threading.Thread(target=worker,args=(qs['r'] if bulkhead and i<2 else qs['l'],),daemon=True) for i in range(8)]
    for w in ws: w.start()
    def flips():
        time.sleep(max(0,T0+3-time.perf_counter())); until_missed(True)
        time.sleep(max(0,T0+7-time.perf_counter())); until_missed(False)
    f=threading.Thread(target=flips); f.start(); worst=0
    for i in range(secs*440):
        t=i/440; d=T0+t-time.perf_counter()
        if d>0: time.sleep(d)
        k='r' if i%11==0 else 'l'; qs[k].put((k,t)); worst=max(worst,qs['l'].qsize())
    f.join(); time.sleep(1.2); stop.set(); [w.join() for w in ws]
    print(f'  {name}\n    lookups {ok["l"][:secs]}\n    reports {ok["r"][:secs]}\n    longest lookup queue {worst}')
run('A. shared pool, no limits'); run('B. reports get statement_timeout 100 ms',100); run('C. reports get their own 2 connections',bulkhead=True)

print('\n[3] MAKE IT ROBUST'); 
q('alter table embeds alter pinned_scene set statistics 1000')
a=time.perf_counter(); q('analyze embeds'); print(f'  bigger sample (target 1000 = 300,000 rows), ANALYZE took {(time.perf_counter()-a)*1000:.0f} ms'); lottery(20)
q('alter table embeds alter pinned_scene set statistics 10'); q('create index views_day_scene on views(day,scene)'); q('vacuum analyze views')
print('  small sample again, plus an index on views(day, scene)'); lottery(60)

print('\n[4] THE LIMIT TRAP. Newest 20 scenes for one tenant')
q("""create table scenes(id bigint primary key, tenant int, created timestamptz, body text);
insert into scenes select i, case when i<=30000 then 7 else 1000+i%500 end, timestamptz '2025-01-01'+i*interval '10 s', repeat('x',100) from generate_series(1,3000000) i;
create index s_tenant on scenes(tenant); create index s_created on scenes(created);"""); q('vacuum analyze scenes')
for label in ('two separate indexes','one index on (tenant, created)'):
    for t in (1001,7):
        s=f'select * from scenes where tenant={t} order by created desc limit 20'; r=[x[0] for x in q('explain (analyze,buffers) '+s)]
        ix=re.search(r'using (\w+)|on (s_\w+)',' '.join(r)); rm=re.search(r'Rows Removed by Filter: (\d+)',' '.join(r))
        print(f'  {label:31} tenant {t:5}: {ms(s):8.2f} ms, index {ix[1] or ix[2]}, rows read and thrown away {int(rm[1]) if rm else 0:,}')
    q('create index if not exists s_both on scenes(tenant,created)')
PY
v/bin/python lab.py
