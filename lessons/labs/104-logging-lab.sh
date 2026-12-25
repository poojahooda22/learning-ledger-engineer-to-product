#!/usr/bin/env bash
# Day 104 lab. How do you store a flood of logs, and stop the logs from hurting the app?
# Real Postgres and the real ClickHouse engine (chdb, ClickHouse as a Python library).
# Needs python3 with venv, internet for "pip install chdb", and Postgres 16+.
# Run as a non-root user. Uses port 6431. Everything lives in a temp folder, removed at the end.
# Usage: PGBIN=/usr/lib/postgresql/16/bin bash 104-logging-lab.sh
export PATH="${PGBIN:-/usr/lib/postgresql/16/bin}:$PATH" PGUSER=postgres PGHOST=127.0.0.1 PGPORT=6431
W=$(mktemp -d /var/tmp/loglab.XXXXXX); cd "$W" || exit 1
trap '[ -d "$W/pg" ] && pg_ctl -D "$W/pg" -m immediate stop >/dev/null 2>&1; cd /; rm -rf "$W"' EXIT
python3 -m venv v && v/bin/pip -q install --disable-pip-version-check chdb==4.6.0 || exit 1
initdb -D pg -U postgres -A trust >/dev/null && pg_ctl -D pg -w -o "-p 6431 -k $W -c shared_buffers=1GB -c max_wal_size=8GB" -l pg.log start >/dev/null || exit 1

cat > store.py <<'PY'
import json, os, random, subprocess, time
from chdb import session
N=1_000_000; random.seed(104)
# --- one wide event per request, 500 tenants, 1 day, time ordered. Tenant sizes are skewed. ---
paths=['/scene/load','/scene/save','/asset/get','/manifest','/export']; regions=['bom','iad','fra','sin','gru']
with open('logs.ndjson','w') as f:
    for i in range(N):
        t=1766534400+i*86400//N; bad=random.random()<.01
        f.write(json.dumps(dict(ts=t,tenant=int(500*random.random()**3),level='error' if bad else 'info',
          status=500 if bad else 200,path=random.choice(paths),region=random.choice(regions),
          ms=int(random.lognormvariate(3,1)),request_id='%032x'%random.getrandbits(128),
          msg='upstream timeout while reading scene' if bad else 'request completed'),separators=(',',':'))+'\n')
raw=os.path.getsize('logs.ndjson'); subprocess.run('gzip -kc logs.ndjson > logs.gz',shell=True,check=True)
print(f'rows {N:,}  raw JSON {raw/1e6:.0f} MB ({raw/N:.0f} bytes/row)  gzip {os.path.getsize("logs.gz")/1e6:.0f} MB')
def psql(q): return subprocess.run(['psql','-qAtX','-v','ON_ERROR_STOP=1','-c',q],check=True,capture_output=True,text=True).stdout.strip()
def med(fn,k=5):
    r=[]
    for _ in range(k): s=time.perf_counter(); fn(); r.append((time.perf_counter()-s)*1000)
    return sorted(r)[k//2]
print('\n[1] STORAGE AND INGEST')
s=time.perf_counter(); psql('create table plain(doc jsonb)'); psql("\\copy plain from 'logs.ndjson'"); a=time.perf_counter()-s
s=time.perf_counter(); psql('create table idx(doc jsonb); create index on idx using gin(doc)'); psql("\\copy idx from 'logs.ndjson'"); b=time.perf_counter()-s
for n,t in(('plain',a),('idx',b)):
    z=int(psql(f"vacuum analyze {n}") or psql(f"select pg_total_relation_size('{n}')"))
    print(f'Postgres jsonb {"every field indexed" if n=="idx" else "no index":20} {z/1e6:6.0f} MB  {N/t:9,.0f} rows/s')
ch=session.Session('ch'); q=lambda s,f='CSV': ch.query(s,f)
cols='ts DateTime,tenant UInt32,level LowCardinality(String),status UInt16,path LowCardinality(String),region LowCardinality(String),ms UInt32,request_id FixedString(32),msg String'
q('set use_query_condition_cache=0'); q('create database l')
q(f'create table l.logs({cols}) engine=MergeTree partition by toDate(ts) order by (tenant,ts)')
s=time.perf_counter(); q(f"insert into l.logs select * from file('{os.getcwd()}/logs.ndjson',JSONEachRow,'{cols}')"); t=time.perf_counter()-s
q('optimize table l.logs final')
z=int(str(q("select sum(bytes_on_disk) from system.parts where active and database='l' and table='logs'")))
print(f'ClickHouse columns, sorted            {z/1e6:6.0f} MB  {N/t:9,.0f} rows/s')
print('  bytes per row by column:',str(q("select arrayStringConcat(groupArray(concat(name,' ',toString(round(data_compressed_bytes/%d,2)))),', ') from (select * from system.columns where database='l' and table='logs' order by data_compressed_bytes desc)"%N)).strip())
print('\n[2] QUERIES (median of 5; Postgres timing includes starting psql)')
W="tenant=250"
print(f' error rate per path, all tenants:  Postgres {med(lambda:psql("select doc->>$$path$$,count(*) filter(where (doc->>$$status$$)::int=500) from plain group by 1")):.0f} ms   ClickHouse {med(lambda:str(q("select path,countIf(status=500) from l.logs group by path"))):.0f} ms')
rid=json.loads(open('logs.ndjson').readlines()[N//2])['request_id']
print(f' find one request_id:               Postgres+index {med(lambda:psql(f"""select doc from idx where doc @> '{{"request_id":"{rid}"}}'""")):.0f} ms   ClickHouse {med(lambda:str(q(f"select * from l.logs where request_id=\'{rid}\'"))):.0f} ms')
def granules(w):
    e=str(q(f'explain indexes=1 select count() from l.logs where {w}','TSVRaw')); return [x.strip() for x in e.splitlines() if 'Granules' in x][-1]
print(f' index pages read, tenant 250:      {granules("tenant=250")}')
print(f' index pages read, one request_id:  {granules(chr(114)+"equest_id="+chr(39)+rid+chr(39))}')
q(f"create table l.b as l.logs"); q("alter table l.b add index r request_id type bloom_filter(0.01) granularity 1"); q("insert into l.b select * from l.logs"); q('optimize table l.b final')
print(f' same, with a Bloom filter index:   ',end='')
e=str(q(f"explain indexes=1 select count() from l.b where request_id='{rid}'",'TSVRaw')); print([x.strip() for x in e.splitlines() if 'Granules' in x][-1])
bz=int(str(q("select sum(secondary_indices_compressed_bytes) from system.parts where active and database='l' and table='b'"))); print(f'   Bloom filter size {bz/1e6:.1f} MB')
print('\n[3] BATCHING: 900 rows, background merging switched off so we can count the pieces')
def parts(): return str(q("select count() from system.parts where active and database='l' and table='t'")).strip()
def one(i): q(f"insert into l.t values (1766534400,{i%500},'info',200,'/manifest','bom',9,'{i:032x}','ok')")
q('create table l.t as l.logs'); q('system stop merges l.t')
s=time.perf_counter(); q("insert into l.t select 1766534400,number%500,'info',200,'/manifest','bom',9,leftPad(toString(number),32,'0'),'ok' from numbers(900)")
print(f' one batch of 900:     {(time.perf_counter()-s)*1000:6.0f} ms   parts on disk {parts()}')
q('truncate table l.t'); s=time.perf_counter()
for i in range(900): one(i)
print(f' 900 single inserts:   {(time.perf_counter()-s)*1000:6.0f} ms   parts on disk {parts()}')
for i in range(100): one(i)
for lo in (1000,1200,1400):                       # ClickHouse slows writers down past 1,000 parts
    while int(parts())<lo: q(f"insert into l.t settings parts_to_delay_insert=100000 values (1766534400,1,'info',200,'/m','bom',9,'{lo:032x}','ok')")
    s=time.perf_counter()
    for i in range(3): one(i)
    print(f' 3 more inserts at {lo:,} parts: {(time.perf_counter()-s)/3*1000:5.0f} ms each')
print('\n[4] SAMPLING: keep every error, keep 1% of successes, store the weight')
print(' rows kept, true total, estimated total, true errors, errors kept:',str(q("""with (cityHash64(request_id)%100=0) as lucky select countIf(status=500 or lucky),count(),
 sumIf(if(status=500,1,100),status=500 or lucky),countIf(status=500),countIf(status=500) from l.logs""")).strip())
print(' plain 1% of everything keeps this many errors:',str(q("select countIf(status=500) from l.logs where cityHash64(request_id)%100=0")).strip())
PY
v/bin/python -u store.py || exit 1

cat > flow.py <<'PY'
import collections, queue, random, threading, time
print('\n[5] A STALLED LOG SINK: 16 app threads, 5 ms of work per request, sink freezes from second 1 to 4')
def run(mode):
    t0=time.perf_counter(); el=lambda:time.perf_counter()-t0; done=[0]*6; dropped=[0]; lock=threading.Lock(); Q=queue.Queue(1000)
    def sink():                                   # writes one line; frozen during the stall
        while 1<el()<4: time.sleep(.005)
    def shipper():
        while el()<5.2:
            try: Q.get(timeout=.05); sink()
            except queue.Empty: pass
    def app():
        while el()<5:
            time.sleep(.005)
            if mode=='direct': sink()
            elif mode=='block': Q.put(1)
            else:
                try: Q.put_nowait(1)
                except queue.Full:
                    with lock: dropped[0]+=1
            with lock: done[min(5,int(el()))]+=1
    T=[threading.Thread(target=f) for f in [app]*16+[shipper]]
    [x.start() for x in T]; [x.join() for x in T]
    return done[:5],dropped[0]
for m,n in(('direct','write directly'),('block','queue of 1,000, wait when full'),('drop','queue of 1,000, drop when full')):
    d,x=run(m); print(f' {n:32} requests finished per second {d}  log lines dropped {x}')
print('\n[6] ONE NOISY TENANT (simulation): pipe drains 1,000 lines a tick, buffer holds 5,000')
print('    99 quiet tenants send 5 lines a tick each. Tenant 0 sends 5, then 20,000 from tick 20 to 80.')
def flood(fair):
    random.seed(1); sent=collections.Counter(); lost=collections.Counter(); fifo=collections.deque(); per=collections.defaultdict(int)
    for tick in range(100):
        a=[t for t in range(1,100) for _ in range(5)]+[0]*(20000 if 20<=tick<80 else 5); random.shuffle(a)
        for t in a:
            sent[t>0]+=1
            if fair:
                if per[t]<50: per[t]+=1           # each tenant owns 50 slots: 100 x 50 = 5,000
                else: lost[t>0]+=1
            elif len(fifo)<5000: fifo.append(t)
            else: lost[t>0]+=1
        if fair:
            left=1000
            while left and any(per.values()):     # round robin
                for t in list(per):
                    if per[t] and left: per[t]-=1; left-=1
        else:
            for _ in range(min(1000,len(fifo))): fifo.popleft()
    return [f'{100*lost[k]/sent[k]:.1f}%' for k in(True,False)]
for f,n in((False,'one shared buffer'),(True,'a small quota per tenant')):
    a,b=flood(f); print(f' {n:26} quiet tenants lost {a:>6}   noisy tenant lost {b}')
PY
v/bin/python -u flow.py
