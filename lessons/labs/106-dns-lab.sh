#!/usr/bin/env bash
# Day 106 lab. How can one empty DNS answer hide a healthy database, and what keeps clients alive?
# Real DNS servers: NSD (the authority, "head office phone book") and Unbound (the resolver, "local copy").
# Needs root, python3 with venv, and: apt-get install nsd unbound   (dnspython comes from pip)
# Takes about 1 minute: the parts run side by side. Uses ports 5301 to 5404 on 127.0.0.1. Everything lives in a temp folder, removed at the end.
W=$(mktemp -d /var/tmp/dnslab.XXXXXX); chmod 755 "$W"; cd "$W" || exit 1
trap 'for p in "$W"/*/*.pid; do [ -s "$p" ] && kill "$(cat "$p")" 2>/dev/null; done; cd /; rm -rf "$W"' EXIT
python3 -m venv v && v/bin/pip -q install --disable-pip-version-check dnspython || exit 1

cat > lab.py <<'PY'
import collections, os, random, signal, subprocess, sys, threading, time
import dns.message, dns.query, dns.rcode, dns.rdatatype
PART=sys.argv[1]; B=5300+10*int(sys.argv[2])   # each part has its own servers, ports and folder
W=os.path.join(os.getcwd(),PART); os.makedirs(W); os.chdir(W); serial=0
def sh(*a): return subprocess.run(a,capture_output=True,text=True)
def zone(ip, ttl, neg):
    """Write the zone. ip=None means the name exists but has no address: a valid, empty answer."""
    global serial; serial+=1
    with open('z.tmp','w') as f:
        f.write(f'$ORIGIN shop.test.\n@ {neg} IN SOA ns hostmaster {serial} 3600 600 86400 {neg}\n@ {ttl} IN NS ns\nns {ttl} IN A 127.0.0.1\n')
        f.write(f'db {ttl} IN TXT "owner"\n* {ttl} IN A 10.0.0.9\n')
        if ip: f.write(f'db {ttl} IN A {ip}\n')
    os.replace('z.tmp','shop.zone')
def pid(n): return int(open(n+'.pid').read())
def start_nsd():
    open('nsd.conf','w').write(f'''server:
  ip-address: 127.0.0.1@{B+1}
  username: ""
  chroot: ""
  zonesdir: "{W}"
  pidfile: "{W}/nsd.pid"
  xfrdfile: "{W}/xfrd.state"
  zonelistfile: "{W}/zone.list"
  logfile: "{W}/nsd.log"
  server-count: 1
  rrl-ratelimit: 0
remote-control:
  control-enable: no
zone:
  name: shop.test
  zonefile: shop.zone
'''); r=sh('nsd','-c','nsd.conf'); assert r.returncode==0,r; time.sleep(1)
def reload(): os.kill(pid('nsd'),signal.SIGHUP)
def start_resolver(port, stale):
    n=f'unbound{port}'
    open(n+'.conf','w').write(f'''server:
  interface: 127.0.0.1@{port}
  username: ""
  chroot: ""
  directory: "{W}"
  pidfile: "{W}/{n}.pid"
  logfile: "{W}/{n}.log"
  use-syslog: no
  module-config: "iterator"
  do-not-query-localhost: no
  local-zone: "test." nodefault
  num-threads: 1
  serve-expired: {'yes' if stale else 'no'}
  serve-expired-client-timeout: {'200' if stale else '0'}
remote-control:
  control-enable: no
stub-zone:
  name: shop.test
  stub-addr: 127.0.0.1@{B+1}
'''); r=sh('unbound','-c',n+'.conf'); assert r.returncode==0,r
def stop(n):
    try: os.kill(pid(n),signal.SIGTERM)
    except (FileNotFoundError,ProcessLookupError,ValueError): pass
    time.sleep(.6)
def ask(port, name='db.shop.test', timeout=.5):
    try:
        m=dns.query.udp(dns.message.make_query(name,'A'),'127.0.0.1',port=port,timeout=timeout)
        ips=[r.address for a in m.answer if a.rdtype==dns.rdatatype.A for r in a]
        return ips[0] if ips else ('EMPTY' if m.rcode()==0 else dns.rcode.to_text(m.rcode()))
    except Exception: return 'TIMEOUT'
def fresh():
    for n in (f'unbound{B+2}',f'unbound{B+3}'): stop(n)
    start_resolver(B+2,False); start_resolver(B+3,True); time.sleep(.8)

def race():
    print('[1] THE RACE. Two workers apply DNS plans, one of them stalls. 20,000 random trials each.')
    def trial(mode, rnd):
        # The live record points at one plan. Worker B is fast. Worker A checked "is my plan newer?" and then stalled.
        live=1; plans={1,2}; stalls=rnd.random()<.05
        checked_ok = 2>live                       # A checks: plan 2 is newer than plan 1. True.
        delay = rnd.uniform(0,60) if stalls else rnd.uniform(0,.5)
        b_time = rnd.uniform(0,30)                # when B arrives with plan 9
        def a_write():
            nonlocal live
            if mode!='compare-and-set': live=2 if checked_ok else live   # trusts the old check
            else: live=2 if 2>live else live      # compare-and-set: check at the moment of the write
        def b_write():
            nonlocal live
            plans.add(9); live=9
        cleanup=b_time+rnd.uniform(0,10)          # B then deletes plans that are many versions old
        def clean():
            if mode=='cleanup guard' and live==2: return
            plans.discard(1); plans.discard(2)
        for _,_,f in sorted([(delay,0,a_write),(b_time,1,b_write),(cleanup,2,clean)]): f()
        if live not in plans: return 'EMPTY'
        return 'stale plan live' if live==2 else 'ok'
    for mode in ('check once','cleanup guard','compare-and-set'):
        rnd=random.Random(106); c=collections.Counter(trial(mode,rnd) for _ in range(20000)); print(f'   {mode:16} {dict(c)}')

def timeline(title, ttl, neg, break_, fix, secs):
    """Ask once every 0.25 s. Break at second 5, fix at second 15."""
    zone('10.0.0.1',ttl,neg); stop('nsd'); start_nsd(); fresh()
    res={B+2:[],B+3:[]}; good={}; app=[]
    t0=time.perf_counter(); done=set()
    def poll(port):
        for i in range(secs*4):
            d=t0+i/4-time.perf_counter()
            if d>0: time.sleep(d)
            res[port].append((time.perf_counter()-t0, ask(port)))
    th=[threading.Thread(target=poll,args=(p,)) for p in res]; [t.start() for t in th]
    time.sleep(max(0,t0+5-time.perf_counter())); break_()
    time.sleep(max(0,t0+15-time.perf_counter())); fix(); [t.join() for t in th]
    print(f'  {title}')
    def show(label,r):
        bad=[t for t,a in r if not a.startswith('10.')]; kinds=collections.Counter(a for _,a in r if not a.startswith('10.'))
        print(f'    {label:34}'+(f'failed {min(bad):4.1f} s to {max(bad):4.1f} s   {dict(kinds)}' if bad else 'never failed'))
    show('normal resolver',res[B+2]); show('resolver that may serve stale',res[B+3])
    last=None; r=[]
    for t,a in res[B+2]:
        if a.startswith('10.'): last=a
        r.append((t,a if a.startswith('10.') else last or a))
    show('normal + app keeps last good',r)
def empty(ttl,neg): return lambda:(zone(None,ttl,neg),reload())
def full(ttl,neg): return lambda:(zone('10.0.0.1',ttl,neg),reload())
def die(): stop('nsd')
def back(): start_nsd()
SCENES={'a':('a) record becomes EMPTY. Address TTL 3 s, "no such address" TTL 3 s',3,3,empty(3,3),full(3,3),25),
 'b':('b) record becomes EMPTY. Address TTL 3 s, "no such address" TTL 30 s',3,30,empty(3,30),full(3,30),45),
 'c':('c) record becomes EMPTY. Address TTL 60 s (longer than the outage)',60,3,empty(60,3),full(60,3),25),
 'd':('d) the authority is DEAD, not wrong. Address TTL 3 s',3,3,die,back,25)}

import socket
def proxy_count():   # a tiny relay in front of NSD that counts queries
    s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.bind(('127.0.0.1',B+4)); s.settimeout(.2)
    n=[0]; run=[True]
    def loop():
        u=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); u.settimeout(1)
        while run[0]:
            try: d,a=s.recvfrom(4096)
            except socket.timeout: continue
            n[0]+=1; u.sendto(d,('127.0.0.1',B+1))
            try: s.sendto(u.recv(4096),a)
            except socket.timeout: pass
        s.close()
    t=threading.Thread(target=loop); t.start(); return n,run,t
def load(ttl, unique):
    zone('10.0.0.1',ttl,ttl); stop('nsd'); start_nsd(); stop(f'unbound{B+2}'); start_resolver(B+2,False)
    c=open(f'unbound{B+2}.conf').read().replace(f'@{B+1}',f'@{B+4}'); stop(f'unbound{B+2}'); open(f'unbound{B+2}.conf','w').write(c)
    n,run,t=proxy_count(); sh('unbound','-c',f'unbound{B+2}.conf'); time.sleep(.8); ask(B+2); n[0]=0
    lat=[]; T=time.perf_counter()
    def w(k):
        for i in range(k,8000,8):
            d=T+i/400-time.perf_counter()
            if d>0: time.sleep(d)
            a=time.perf_counter(); ask(B+2, f'u{i}.shop.test' if unique else 'db.shop.test'); lat.append(time.perf_counter()-a)
    ws=[threading.Thread(target=w,args=(k,)) for k in range(8)]; [x.start() for x in ws]; [x.join() for x in ws]
    run[0]=False; t.join(); return n[0]
LOADS={'l0':(0,False),'l1':(1,False),'l5':(5,False),'l60':(60,False),'u60':(60,True)}

def recover(cap, secs=60):
    q=collections.deque(); waiting=[(0.0,i) for i in range(20000)]; done=set(); wasted=0; out=[]
    import heapq; heapq.heapify(waiting); rnd=random.Random(6)
    for ms in range(secs*1000):
        now=ms/1000
        while waiting and waiting[0][0]<=now:
            _,i=heapq.heappop(waiting)
            if i in done: continue
            if cap and len(q)>=cap: heapq.heappush(waiting,(now+rnd.uniform(1,5),i)); continue   # refused fast, come back later
            q.append((now,i)); heapq.heappush(waiting,(now+5,i))                                  # gives up after 5 s, asks again
        if q:
            t,i=q.popleft()
            if now-t<=5 and i not in done: done.add(i)
            else: wasted+=1
        if ms%1000==999 and (ms//1000+1) in (5,10,20,30,60): out.append(f'{ms//1000+1}s: {len(done):,}')
    return out,wasted,len(q)
if PART=='race': race()
elif PART in SCENES: timeline(*SCENES[PART])
elif PART in LOADS:
    ttl,u=LOADS[PART]; print(f'   TTL {ttl:2} s, {"a new name every time" if u else "one shared name":22}: {load(ttl,u):5,} of 8,000 lookups reached the authority')
else:
    for name,cap in (('accept everything',0),('refuse when 3,000 are waiting',3000)):
        o,w,l=recover(cap); print(f'   {name:30} renewed by {o}  wasted work {w:,}, still queued {l:,}')
for n in ('nsd',f'unbound{B+2}',f'unbound{B+3}'): stop(n)
PY
i=0; for p in race a b c d l0 l1 l5 l60 u60 recover; do v/bin/python lab.py $p $i >"$p.txt" 2>&1 & i=$((i+1)); done; wait
cat race.txt
echo; echo '[2] THE OUTAGE. The database is healthy the whole time. DNS breaks at second 5 and is fixed at second 15.'; cat a.txt b.txt c.txt d.txt
echo; echo '[3] WHAT TTL COSTS. 400 lookups/s through one resolver for 20 s, first lookup not counted. How many reach the authority?'; cat l0.txt l1.txt l5.txt l60.txt u60.txt
echo; echo '[4] THE RECOVERY. Simulation: DNS is fixed, and 20,000 servers all ask to renew at once.'
echo '    The renewer finishes 1,000 a second. Each server gives up after 5 s and asks again. Old copies stay in the queue.'; cat recover.txt
