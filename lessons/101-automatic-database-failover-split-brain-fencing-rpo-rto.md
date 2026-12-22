# Day 101: How does a database replace its own dead primary without ending up with two? The 43 second network cut that cost GitHub 24 hours

**Date:** 2026-12-22
**Difficulty:** Advanced (builds on Raft Day 11, locks and fencing Day 24, WAL Day 17, regional failover Day 72, connection pooling Day 78)
**Topic:** Automatic failover of a primary and replica database. How to detect a dead primary, choose a new one, stop the old one, and move the traffic, without losing writes customers were told are saved.
**Stack relevance:** Rare.lab runs on one Supabase Postgres primary. Section 7 says what happens when it dies.
**Lab:** I ran this failure on two real Postgres 16 servers today. Script: [labs/101-split-brain-lab.sh](labs/101-split-brain-lab.sh). Results in Section 2.

**How to read the claims:**
- **LAB** = I ran it today and saw it.
- **SOURCE** = stated in search excerpts of the linked page. I could not open full pages, because this environment blocks those sites.
- **MEMORY** = standard knowledge I did not re-check today.
- **INFERENCE** = my own reasoning.

---

## 0. Where this picks up from your transcript

In the LeetCode mock interview, the candidate closes with this idea: keep replicas of the submissions database, and if the primary goes down, promote a replica so there is no single point of failure.

That is right, and it is where most interviews stop. Today is the follow-up a senior interviewer asks: **"Who decides the primary is down, and what if they are wrong?"**

Five words you need first:
- **Primary:** the one server that accepts writes.
- **Replica (standby):** a copy that replays the primary's log.
- **Failover:** promoting a replica to primary.
- **RPO (recovery point objective):** how much acknowledged data you may lose. Measured in seconds of writes.
- **RTO (recovery time objective):** how long writes may be down.

---

## 1. The company and the breaking number

**GitHub, 21 October 2018. A 43 second network cut became 24 hours and 11 minutes of degraded service.** (SOURCE)

- That is 87,060 seconds of trouble from 43 seconds of cause. About 2,000 to 1.

What happened, in order (SOURCE unless marked):
1. Engineers replaced failing 100G optical equipment. The US East network hub lost contact with the US East primary data center for 43 seconds.
2. GitHub used Orchestrator, a tool that watches MySQL servers and promotes replacements. Several Orchestrator nodes vote using Raft (Day 11).
3. The nodes in US West and in the US East public cloud could still see each other. They formed a majority and promoted databases in US West.
4. The East databases held a few seconds of writes that never reached West. Then West took new writes that East never saw.
5. Now each side had rows the other lacked. Moving back to East was not safe.
6. The apps in the East now had to cross the country for each write. They were not built for that delay.
7. GitHub chose data integrity over speed of recovery. It paused webhooks and Pages builds, and worked from backups and resynced replicas.

The number that should stay with you: **one of the busiest clusters had only 954 writes in the affected window** (SOURCE, The Register). Not millions. A small pile of rows was enough to block a simple switch back.

Also notice: the voting worked. GitHub's report says Orchestrator behaved as configured. The application could not support the layout it was configured to create.

---

## 2. Why the naive design dies, shown on a real database

**The demo design:** one primary, one replica, and a script. "Ping the primary. Three misses, promote the replica."

Analogy: a shop has one cashier with one cash book. An assistant photocopies the pages. If nobody hears from the cashier, the assistant opens a second till. But the cashier was only out of earshot, and is still selling.

### Run A: ordinary asynchronous replication (LAB)

Asynchronous means the primary says "saved" before the replica has the row. I called the servers `east` and `west`, wrote 200 rows, cut the link, and kept writing to `east`. Then I promoted `west`, as the script would.

| What I measured | Result |
|---|---|
| Rows `east` acknowledged after the cut | 50 |
| Servers accepting writes at the same time | 2 |
| Rows `west` accepted as the new primary | 300 |
| Row ids that exist on both sides with different content | 19 |
| Of those 50 acknowledged rows, how many survived rejoining `east` with `pg_rewind` | 0 |

Three separate failures are hiding in that table:

1. **Lost writes.** Fifty clients were told "saved". Those rows never reached the new primary.
2. **Split brain.** Two servers both believed they were primary. Nothing in Postgres stopped the old one, because nothing told it.
3. **Colliding ids.** `east` used ids 201 to 250. `west` began at 232, because Postgres logs sequence values ahead in batches of 32 (MEMORY). So ids 232 to 250 name two different rows. If id 240 is an invoice on one side and another customer's invoice on the other, a merge cannot be automatic.

`pg_rewind` is the standard tool to turn an old primary back into a replica. It did its job here, and its job is to **throw away** whatever the old primary had that the new one did not. Copy those rows out first if you might need them.

### Run B: synchronous replication (LAB)

Synchronous means the primary waits for the replica before saying "saved". Same cut.

- The insert hung. It did not return an error.
- **`statement_timeout=1s` did not end the wait.** The client was still stuck when I killed it at 6 seconds. My reading: Postgres has already finished the statement and is inside the commit (INFERENCE). Do not rely on that setting to protect you here.
- When I cancelled a waiting insert, Postgres returned success with a warning: *"The transaction has already committed locally, but might not have been replicated to the standby."*
- After promoting `west`, that cancelled row was gone.

So synchronous mode swaps lost writes for blocked writes, and it has a trapdoor. Many client libraries hide warnings. A cancelled commit can look saved and still vanish.

---

## 3. The architecture, top to bottom

```
Clients (browser, app, CI job)
  |  Job: retry safely. Send an idempotency key (Day 12), back off with jitter.
  |  Analogy: redial politely, and quote your order number.
  v
Edge / CDN
  |  Job: keep serving public reads while the database is changing hands.
  |  Analogy: the printed menu still works when the kitchen is closed.
  v
Load balancer -> stateless app tier
  |  Job: can be killed and restarted anywhere. Falls back to read-only mode.
  |  Analogy: waiters who write nothing on their own hands.
  v
Database proxy (the ONE door to the primary)
  |  Job: know who is primary now. Hold or refuse writes for a few seconds
  |  during the switch. Drop connections to the old primary.
  |  Analogy: a receptionist who redirects calls, so nobody memorizes extensions.
  v
Primary  --- log stream --->  Replica 1 (same region, SYNC, promotable)
  |                      \->  Replica 2 (same region, SYNC, promotable)
  |                       \-> Replica 3 (far region, ASYNC, promoted by a human)
  |  Job: one writer. Each replica has a role decided in advance.
  |  Analogy: the cash book, two live carbon copies, one posted to another city.
  v
Agents on every database server
  |  Job: renew the primary's lease. If the lease cannot be renewed, demote yourself.
  |  Analogy: a parking permit that expires. No renewal, move the car.
  v
Consensus store, 3 or 5 voters in 3 zones (etcd, Consul, Raft)
     Job: hold one fact: "who is primary, for which term". Majority decides.
     Analogy: the notary. Small, slow, trusted. Never sees customer data.

Off to the side: log archive + backups in object storage, for when all of this fails.
```

**The order of a safe failover:**
1. **Detect.** Several observers agree the primary is gone, not just one.
2. **Fence.** Make sure the old primary cannot accept writes.
3. **Choose.** Pick the replica with the newest log, among those allowed to be primary.
4. **Promote.** Start a new term (Postgres calls it a timeline).
5. **Redirect.** Move the proxy. Kill old connections.
6. **Repair.** Rewind or rebuild the old primary as a replica.

The naive script does 1 badly, skips 2, and does not know 5 exists.

**How big should you build it? (INFERENCE)**

| Tier | Setup | What breaks next |
|---|---|---|
| 1,000 users | One database, tested backups | A dead disk means hours down |
| 100,000 users | One synchronous standby in another zone, managed failover | One slow standby can stall every write |
| 10 million+ users | Three or more nodes, quorum commit, proxy, sharded clusters | Many shards fail over at once and hit cold caches together |

---

## 4. The transferable mechanisms

**1. Suspicion is not death.**
- Over a network, "crashed", "slow" and "cable unplugged" look the same: silence.
- So a timeout is a bet. Short timeout means quick recovery and more false alarms. Long timeout means the reverse.
- Orchestrator improves the odds by also asking the replicas whether *they* can see the primary (MEMORY). If the replicas are still receiving data, the watcher is the one with the problem.

**2. Lease plus self-demotion.**
- The primary holds a permit with an expiry time, and renews it.
- If it is cut off, it cannot renew, so it must stop itself before anyone else may start.
- This beats "send the old primary a stop command", because in a partition that message cannot arrive.
- Patroni, a popular failover manager for Postgres, works this way. Its settings must satisfy `loop_wait + 2 x retry_timeout <= ttl` (SOURCE). With the usual 10, 10 and 30 (MEMORY): 10 + 20 = 30. The rule leaves the primary time to retry and still step down before its lease runs out.

**3. Fencing.**
- A lease trusts the old primary to behave. Fencing does not. You cut its power, network or storage access, or make every write carry a term number and reject old terms (Day 24).
- Rule: if you cannot prove the old one has stopped, wait out its lease.

**4. Quorum commit.**
- Tell the client "saved" only when enough nodes have the write that any future majority must include one of them. With 3 nodes, that is 2.
- Then an acknowledged write survives losing any one node.
- Waiting for "any 1 of 2 replicas" also avoids one slow replica stalling everything.

**5. Failover domain.**
- Decide in advance which replicas may be promoted without a human. Usually: same region, yes. Across the country, no.
- GitHub's responders changed the Orchestrator configuration during the incident to stop promotions across regions (SOURCE).

**6. One door with a pause button.**
- Apps connect to a stable proxy, never to a server address. Raw DNS is weaker, because clients cache old answers. AWS warns that the Java runtime does this (SOURCE).
- A good proxy holds new requests for a few seconds. Users see a slow save, not an error.

---

## 5. The trade-offs

**Consistency or availability, per data type.** In a partition you must give up one. Decide per table, before the bad day.

| Data | Choice during a partition | Why |
|---|---|---|
| Payments, permissions, published pointers | Consistency. Refuse the write | A wrong answer costs more than an error |
| Comments, drafts | Consistency on the server, with a local copy in the client | Retry later with an idempotency key |
| View counts, analytics | Availability. Accept and queue | Losing a few is fine |
| Public reads | Availability. Serve cached or stale | Old content beats a blank page |

**Cost against latency:**
- **Same region, synchronous.** Around 1 ms extra per commit (MEMORY). Cheap insurance. RPO is close to zero.
- **Cross-country, synchronous.** Around 60 to 70 ms extra per commit (MEMORY). A request with 20 writes in a row pays 1.2 seconds or more. This is why far replicas are usually asynchronous.
- **Cross-country, asynchronous.** Fast, but promotion loses whatever was in flight. At 500 writes per second and 2 seconds of lag, that is 1,000 lost writes.

**What real products offer (SOURCE):**

| Product | Replication | Typical failover |
|---|---|---|
| GitHub's 2018 MySQL setup | Semi-synchronous, 500 ms timeout, "best effort" | 10 to 13 seconds in most cases |
| Amazon RDS Multi-AZ, one standby | Synchronous | 1 to 2 minutes |
| Amazon RDS Multi-AZ, two readable standbys | Semi-synchronous | Under 35 seconds |

Look at "500 ms timeout, best effort". Semi-synchronous waits for one replica, but after 500 ms it stops waiting and carries on as asynchronous (MEMORY). So the guarantee switches itself off exactly when the network is bad. That is a legitimate choice. You just have to know you made it.

**The choice this design makes:** consistency for writes and availability for reads. Automatic failover inside a region. A human decision across regions.

---

## 6. The systems-thinking lens

### The loop: the cure is a bigger shock than the illness

```
short network blip
   -> failover fires
   -> connections drop, new primary has a cold cache
   -> queries slow down, clients retry, load rises
   -> health checks on the new primary time out
   -> failover fires AGAIN  (flapping)
   -> each round can fork the data a little more
```

This is a **metastable failure**: the trigger is gone, but the system keeps itself broken (Day 13). GitHub's version was not flapping. It was a one-way door. The network healed in 43 seconds, but the forked data did not heal by itself.

### Fixes that break the loop
- **Cooldown.** After one automatic failover, block another on that cluster for a set time. A second one needs a human.
- **Deeper evidence before acting.** Ask the replicas, not only the watcher.
- **Limited scope.** Automation never moves a primary somewhere the app cannot run.
- **Backoff with jitter, plus a cap on connections** at the proxy, so the cold primary can warm up.
- **Stop when the data forks.** Freeze writes, save both sides, then reconcile. More speed only makes the pile larger.

Adding replicas breaks none of these loops. It adds more candidates for a wrong promotion.

### The senior question
Not "do we have failover?" Ask: **"When did we last fail over on purpose, at peak, and what did it cost?"** A failover path that is never used is an untested deploy.

---

## 7. Map to Rare.lab's stack

I know your stack from your prompt, not from inspecting it. Check these against the real setup.

**What already protects you:**
- **Published scenes on R2 are immutable and named by their content.** Two versions can never collide under one name, so there is no split brain for scene bytes. Compare that with ids 232 to 250 in the lab.
- **Embeds that read only R2 and the edge do not need Postgres.** If the primary is down for an hour, customers' sites should keep rendering. This holds only if the runtime makes no Supabase call on load. Verify it.

**Where the next ceiling is: one Postgres primary.**
- Supabase read replicas are asynchronous (SOURCE). I found no documentation of automatic promotion, so do not count a read replica as failover.
- Supabase's postmortem for its 12 February 2026 outage in us-east-2 reports 3 hours 42 minutes of downtime, and says it does not offer automatic cross-region failover for customer databases (SOURCE).
- Supabase's Multigres adds three Postgres nodes across zones with automatic failover. It is in alpha, and existing projects cannot be converted (SOURCE). Good to watch and test. I would not move production to an alpha.

**What I would do, in order:**
1. **Block the network path to Supabase in a test and load an embed.** It should render. This takes an afternoon and protects the thing your customers see.
2. **Give the editor a read-only mode with local drafts.** Save to IndexedDB, show "saved on this device", then sync. Never show "saved" before the server confirms.
3. **Put an idempotency key on publish.** Users will retry during a failover. The scene hash is a natural key.
4. **Use UUIDs, not counters, for rows customers see.** Counters are what collided in the lab. UUIDs do not prevent split brain, but they make repair a merge instead of a puzzle.
5. **Rebuild pointers from R2.** If each publish also writes a small immutable record to R2 (scene id, hash, time), you can recover publishes that Postgres lost.
6. **Time a restore from backup.** That number is your real RTO today.

---

## 8. Check yourself

Answer before you open them.

<details><summary>1. You have two data centers and put two voters in A and one in B. A loses power. What happens?</summary>

B has one vote of three, which is not a majority. Nobody can be elected, so writes stop. Moving the extra voter to B only swaps which site can stop you. You need a third location for the tie-breaking vote. It can be tiny, because it stores no customer data.
</details>

<details><summary>2. GitHub had a real majority vote. Why did the data still fork?</summary>

The vote protected one fact: who is primary. The rows themselves were replicated separately, and not held back until a majority had them. Consensus on the leader is not consensus on the data.
</details>

<details><summary>3. Your team turns on synchronous replication with one standby. What new outage did you create?</summary>

If the standby dies, every write on a healthy primary hangs. Use two standbys and wait for any one. Alternatively, let the manager drop to asynchronous, and accept that your RPO is no longer zero during that time.
</details>

---

## 9. References, explained in plain language

**GitHub, "October 21 post-incident analysis" (2018).** The main source. GitHub walks through the 43 second cut, the vote that moved primaries West, and why it could not simply move back. It openly states that it chose correct data over a fast recovery. It says no user data was lost, while a few seconds of database writes still needed manual reconciliation. *Read it for:* how an honest timeline is written.

**GitHub, "MySQL High Availability at GitHub" (June 2018), with InfoQ's summary and the slides.** Published four months before the outage. It explains the move away from DNS and virtual IPs, toward Orchestrator for decisions, Consul for announcing the new primary, and a load balancer for redirecting traffic. InfoQ notes that a data center being isolated and causing split brain was listed as needing more work. *Read it for:* a risk that was written down, then happened.

**The Register, "GitHub lost a network link for 43 seconds" (2018).** A short, joking news piece. It is where I confirmed the 954 writes figure. *Read it for:* a five minute version.

**Patroni docs, "Replication modes".** Patroni manages Postgres failover. The page explains how much you can lose in asynchronous mode: a byte limit you set (`maximum_lag_on_failover`), plus whatever was written in the last lease period. It also warns that even its strict synchronous mode can lose transactions, because of how Postgres implements waiting. That matches Run B. *Read it for:* honest wording about guarantees.

**PostgreSQL mailing list and PgCon 2020 notes on synchronous replication edge cases.** Postgres developers discuss the trapdoor from Run B: cancel a waiting commit and it stays saved locally only. The thread says some cloud vendors, including AWS RDS, ignore the cancel request. A patch to make this configurable was proposed, and I found no proof it was merged. *Read it for:* how experts disagree about what "cancel" should mean.

**AWS docs and blogs on RDS Multi-AZ.** These describe the managed version: a standby in another zone, and a DNS record that switches to it. They give the timings in Section 5 and warn about clients that cache DNS. *Read it for:* what you get by paying instead of building.

**Bailis and Kingsbury, "The Network is Reliable" (2014 paper).** The title is a joke. It collects real network failures from many companies, including one where a switch loop isolated a pair of gateways and caused split brain. It cites a Microsoft study where redundant networking improved median traffic during failures by only 43 percent. *Read it for:* proof that partitions are normal events.

**Supabase, incident report for 12 February 2026, plus the Multigres and read replica docs.** A new monitoring service accidentally turned on an AWS setting that blocks public internet access for a whole region. Every database was healthy, but nobody could reach them (the healthy part is my INFERENCE). *Read it for:* your own provider's limits, in its own words.

**Your pasted video: LeetCode system design mock interview.** Full summary in [Day 74](074-leetcode-online-judge-end-to-end.md). Short version: she lists requirements, defines the data and API, runs user code in isolated containers, adds a cache for the leaderboard and a queue for spikes, and ends by adding replicas that can be promoted. To level up that last answer, say: "Promotion is automatic within the region, decided by a majority across three zones. The old primary loses its lease first. Submissions use quorum commit, so nothing we confirmed is lost."

**To watch.** I found no confirmed video link for the GitHub talk, so I am not giving you a guessed one. Search YouTube for "MySQL High Availability at GitHub Shlomi Noach". The slides are linked below.

---

## 10. One-line takeaway

Promoting a replica is easy. Proving the old primary has stopped, and that the new one holds every write you confirmed, is the whole job.

---

## Sources

- GitHub, October 21 post-incident analysis: https://github.blog/news-insights/company-news/oct21-post-incident-analysis/
- GitHub, MySQL High Availability at GitHub: https://github.blog/engineering/infrastructure/mysql-high-availability-at-github/
- InfoQ on GitHub's MySQL HA: https://www.infoq.com/news/2018/07/github-mysql-high-availability
- InfoQ on the incident: https://www.infoq.com/news/2018/11/github-incident-analysis
- Slides, MySQL High Availability at GitHub: https://speakerdeck.com/shlominoach/mysql-high-availability-at-github
- The Register: https://www.theregister.com/2018/10/31/github_lost_a_network_link_for_43_seconds_went_titsup_for_a_day/
- Patroni, Replication modes: https://patroni.readthedocs.io/en/latest/replication_modes.html
- Patroni, Dynamic configuration: https://patroni.readthedocs.io/en/latest/dynamic_configuration.html
- PgCon 2020, Edge cases of synchronous replication: https://wiki.postgresql.org/wiki/PgCon_2020_Developer_Unconference/Edge_cases_of_synchronous_replication_in_HA_solutions
- pgsql-hackers thread on locally committed transactions: https://www.postgresql.org/message-id/CAAhFRxgcBy-UCvyJ1ZZ1UKf4Owrx4J2X1F4tN_FD%3Dfh5wZgdkw%40mail.gmail.com
- AWS, RDS Multi-AZ under the hood: https://aws.amazon.com/blogs/database/amazon-rds-under-the-hood-multi-az
- AWS, RDS Multi-AZ features: https://aws.amazon.com/rds/features/multi-az
- AWS, RDS failover docs: https://docs.aws.amazon.com/en_en/AmazonRDS/latest/UserGuide/Concepts.MultiAZ.Failover.html
- The Network is Reliable: https://cacm.acm.org/?p=63409 (summary: https://blog.acolyer.org/2014/12/18/the-network-is-reliable/)
- Supabase, incident on February 12, 2026: https://supabase.com/blog/supabase-incident-on-february-12-2026
- Supabase, Multigres private alpha: https://supabase.com/blog/multigres-private-alpha
- Supabase, Read replicas: https://supabase.com/docs/guides/platform/read-replicas
