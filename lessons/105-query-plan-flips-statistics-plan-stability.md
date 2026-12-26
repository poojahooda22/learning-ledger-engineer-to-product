# Day 105: How can one routine statistics refresh take down a database that nobody changed?

**Date:** 2026-12-26
**Difficulty:** Advanced (builds on overload Day 13, tail latency Day 76, connection pooling Day 78, Postgres vacuum Day 88)
**Topic:** Query plan flips. Why a database can suddenly choose a slow route, and how to stop one slow query from taking everything with it.
**Stack relevance:** Supabase is Postgres, so this can happen to you with no deploy and no traffic spike. Section 6 has the checks.
**Lab:** real Postgres 16 on 4 CPU cores. Script: [labs/105-plan-flip-lab.sh](labs/105-plan-flip-lab.sh). It takes about 80 seconds.

**How to read the claims:**
- **LAB** = I ran it today, twice. Numbers are from the second run unless I say otherwise. The data is invented.
- **SOURCE** = stated in search excerpts of the linked page. I could not open the full pages, because this environment blocks those sites.
- **MEMORY** = standard knowledge I did not re-check today.
- **INFERENCE** = my own reasoning or arithmetic.

---

## 0. Seven words you need

- **Query plan:** the route the database picks to answer your SQL. You say what you want. It decides how to get it.
- **Planner:** the part that picks the route. *A maps app: it compares routes by estimated time, before anyone drives.*
- **Statistics:** a small summary of each column, such as "40% empty" or "these are the most common values". *The app's traffic data.*
- **ANALYZE:** the job that refreshes those statistics, from a **random sample** of rows. Postgres runs it by itself (auto-analyze).
- **Null fraction:** the share of rows where a column is empty.
- **Plan flip:** same SQL, same data, and a different route from one minute to the next.
- **Join:** matching rows from two tables. Two ways matter today:
  - **Nested loop:** for each row on the left, go and search the right. *Great for 1 guest. Terrible for 2,000 guests, if each search means reading the whole guest book.*
  - **Hash join:** read one side once, build a lookup table, then match everything in one pass. *Sort the name badges first, then hand them out.*

The whole lesson is one tension: **the planner is fast because it guesses, and a guess can change while your code does not.**

---

## 1. The company and the breaking number

**Clerk, 19 February 2026. Clerk runs sign-in for other companies' apps. Over 95% of its traffic was refused, for about 90 minutes.** (SOURCE)

The chain, in order (SOURCE):

1. Postgres ran a routine auto-analyze.
2. The new statistics made one query look different. The planner assumed part of it would return **zero** non-empty values. It really returned **over 17,000**.
3. The planner switched to a route that suits zero rows.
4. Slow queries held on to their workers. New requests queued behind them.
5. Over 95% of requests got a 429 ("too many requests") without being handled.
6. A person ran `ANALYZE` again by hand. The old route came back, and so did the service.

At first the team also looked at a customer whose traffic had spiked. That customer was retrying hard, but only because Clerk was already failing.

**The breaking number: an estimate of 0 against a truth of 17,000.**

**How can a sample miss 17,000 rows?** By default, Postgres looks at about 30,000 rows, however big the table is (SOURCE). My arithmetic (INFERENCE, since I do not know Clerk's table size):

| Rows in the table | Share that is non-empty | Chance that one sample sees none of the 17,000 |
|---|---|---|
| 10 million | 1 in 600 | effectively 0 |
| 100 million | 1 in 5,900 | 0.6% |
| 300 million | 1 in 17,600 | 18% |
| 500 million | 1 in 29,400 | 36% |

*It is tasting one spoon from a bigger and bigger pot. The number of chillies stays the same. Sooner or later, a spoonful says "not spicy".*

**So growth alone moves you from "never" to "any day now".**

---

## 2. Why the naive design dies

**The demo version:** one app, one pool of database connections, no time limits, default settings. The query was tested once and was fast.

I built a small copy with the same odds: 3 million rows, 2,000 of them non-empty, and a sample of 3,000 rows. That matches a default 30,000-row sample on a table of 30 million rows.

1. **The route is a lottery.** I ran ANALYZE 100 times on unchanged data. Six samples saw no non-empty rows, and those six picked the bad route (LAB). Theory says 13.5%. My first run gave 13.

   | Route chosen | Times | Median time |
   |---|---|---|
   | Hash join | 91 | **1.5 ms** |
   | Merge join (also fine) | 3 | 1.7 ms |
   | Nested loop | 6 | **1,818 ms** |

   That is about 1,200 times slower. The bad route compared 4 million pairs of rows to find 40 answers.

2. **The draws keep coming.** Auto-analyze runs again after roughly 10% of a table has changed (the Postgres default; managed services may differ) (SOURCE). At 13.5% per draw, five draws give you about a 50% chance of one bad one (INFERENCE).

3. **One bad query starves the good ones.** I sent 400 cheap lookups and 40 reports a second through 8 shared connections. After the flip, successful lookups fell from **400 a second to 0** (LAB). The lookups had not changed at all. Their connections were taken.

   *One cashier line serves everyone. A customer paying in single coins now stops people who only want to buy gum.*

**Why it falls so fast (INFERENCE).** Connections needed = arrivals per second x seconds each one takes. This is called **Little's law**.
- Good route: 40 x 0.0015 = 0.06 of a connection.
- Bad route: 40 x 1.8 = **72 connections**. You have 8.

---

## 3. The architecture, top to bottom

```
Clients (browser, phone, embed)
  |  Job: retry a few times, waiting longer each time, with some randomness.
  |  Analogy: if the line is busy, call back later. Do not press redial.
  v
Edge / CDN
  |  Job: serve published content without touching the database.
  |  Analogy: photocopies at the front desk.
  v
Load balancer and admission control
  |  Job: when full, refuse the least important work first, and quickly.
  |  Analogy: a doorman who lets ambulances through.
  v
Stateless app tier
  |  Job: label each query by feature. Set a time limit for each kind.
  |  Analogy: every job sheet names its department and its deadline.
  v
Cache
  |  Job: answer repeat reads, and give an old answer when the database is slow.
  |  Analogy: yesterday's price list beats a closed shop.
  v
Connection pools, one per kind of work   <-- this wall contains the damage
  |  Job: cap how many connections one feature may hold.
  |  Analogy: separate ticket windows for quick questions and long forms.
  v
Postgres primary
  |  Planner: statistics --> estimates --> cheapest-looking route
  |  Job: have indexes that make even the wrong route tolerable.
  |  Analogy: a town where the detour is also a decent road.
  v
Read replicas / warehouse
  |  Job: take heavy reports away from user traffic.
  |  Analogy: the accountant works in the back room.
  v
Plan watcher
     Job: record time and route per query. Alarm when a route changes and gets slower.
     Analogy: a log of which road each van took.
```

**Replicas do not save you from this.** A physical read replica copies the primary's data files, and the statistics are in there too. It inherits the same bad guess. So does the standby you fail over to (MEMORY). Moving away from the sick machine moves you to its twin.

**One request, end to end.** A user opens an app that signs in through Clerk, during the outage.
1. The request reaches Clerk's servers. Every worker is waiting on a slow query.
2. The queue is full, so this request is refused with a 429. It never reached the database.
3. The user's app retries, and adds one more request to the pile.

**With the walls above:** the affected feature fails within its time limit. Sign-in uses another pool and keeps working.

**What breaks at three sizes (INFERENCE):**

| Rows in the table | What happens | What to do |
|---|---|---|
| 1,000 | The sample is the whole table. Every route is fast | Nothing |
| 100,000 | The sample is nearly a third. Estimates are good | Add an index for each common search |
| 10 million and up | Rare values start to vanish from samples | Bigger samples on key columns, limits, separate pools, plan alarms |

---

## 4. The transferable mechanisms

**1. Estimate first, then act.**
- The planner turns statistics into row counts, then counts into cost, and takes the lowest cost.
- Errors multiply across joins. A famous study tested real optimizers with 113 queries on movie data. Bad row counts did far more harm than bad cost formulas (SOURCE).
- **To debug, compare two numbers.** Run `explain (analyze, buffers)` and look at `rows=` in the estimate and in the actual result. Find the first step where they are far apart. In my lab it read `rows=1` against `rows=2000`.

**2. Sample more, only where it matters.**
- I raised the sample for that one column to 300,000 rows. In 20 runs, estimates stayed between **1,800 and 2,160**, and no run flipped (LAB). ANALYZE took 0.3 seconds.
- This changes the odds. It does not remove the dice.

**3. Make the worst route acceptable.** This is the strongest fix.
- I kept the small, unreliable sample, and added one index on `views(day, scene)`.
- 11 of 60 samples still saw nothing, and the planner still chose the nested loop. It now took **1.6 ms** instead of 1,818 ms (LAB).
- *You cannot stop the maps app from guessing wrong. You can pave the detour.*

**4. Limit time, and separate the pools.** The same flip, from second 3 to second 7 (LAB):

| Setup | Successful lookups in each second |
|---|---|
| Shared pool, no limits | 400, 400, 400, **160, 0, 0, 165**, 400 ... |
| Reports cancelled after 100 ms | 400 every second |
| Reports get their own 2 connections | 400 every second |

- Reports failed in all three. These walls protect the neighbours. They do not cure the patient.
- The time limit has a catch: 40 x 0.1 s still uses 4 of 8 connections. At 80 reports a second it would use all 8 (INFERENCE). A separate pool has a hard cap at any rate. Use both.
- Separate pools are called **bulkheads**, after the walls that stop one leak from sinking a ship.

**5. Watch out for "newest 20".**
- `where tenant = X order by created desc limit 20` has a trap. With separate indexes, the planner may walk the newest rows and hope to meet tenant X soon. It assumes tenant X's rows are spread evenly.
- For an active tenant: 0.85 ms. For a tenant whose rows are all old: **223 ms**, after reading and throwing away **2,970,000 rows** (LAB).
- One index on `(tenant, created)` made both take about **0.1 ms**.
- *Looking for a customer's receipt from January by starting at today's pile.*

**6. Pin or roll back the route.**
- **SQL Server** can notice that a query got slower after its route changed, and force the last good route (SOURCE).
- **Aurora Postgres** can hold new routes until they are approved (SOURCE).
- **Postgres 19**, released on 19 November 2026, ships `pg_plan_advice` and `pg_stash_advice`. Together they describe a route and apply it to a chosen query. The documentation warns that this also limits the planner (SOURCE).
- A pinned route can go stale too. Treat it as a bandage with a review date.

---

## 5. The trade-offs, and the loop behind the failure

### Consistency or availability, per type of data

CAP is about network splits. The everyday version is this: when the database is slow, do you give an old answer, or no answer?

| Data | When the database is struggling | Why |
|---|---|---|
| Published scene | Serve the cached copy (availability) | It never changes once published |
| Dashboard and view counts | Show the last known number, with its time (availability) | Ten minutes old is fine |
| Existing sign-in | Accept a valid short-lived token (availability) | Sign-out may take minutes to apply (Day 103) |
| Permission change, billing | Refuse and explain (consistency) | A wrong answer costs trust or money |

**This design's choice:** keep the important reads alive with older data. Fail the heavy queries quickly.

### Adaptive or predictable

- **Let the planner choose:** the best average speed, with a rare terrible day.
- **Pin the route:** steady, and slowly out of date as data grows.
- **DynamoDB's answer:** offer simple lookups with no clever planner. Its paper says customers often value consistent performance over a better median (SOURCE). You give up flexible queries.

### Cost against latency

- **Bigger samples** make ANALYZE and planning slower. Raise them per column, not everywhere.
- **Extra indexes** slow down every write and use disk. Buy them for your most frequent queries.
- **Separate pools** leave some connections idle. That idle space is the insurance.

### The systems-thinking lens: a small slowdown that feeds itself

```
A bad sample
   -> the planner picks a slow route
   -> each query holds its connection about 1,000 times longer
   -> the pool runs out, and everything queues
   -> clients time out and retry
   -> more queries arrive
   -> (back to "the pool runs out")
```

This is a **reinforcing loop**. The bad sample is only the trigger. If retries are heavy enough, the overload can outlive the trigger. That is a **metastable failure**. One study of 22 such failures found that retries were the sustaining cause in over half (SOURCE).

My lab clients never retried, and service returned within about a second of the good ANALYZE. Do not expect real clients to be so polite.

**Adding capacity does not break the loop.** You would need 72 connections, and they would then fight over 4 CPU cores. What breaks it:

1. **A hard cap per feature** cuts the link between "one query is slow" and "everything is slow".
2. **A time limit** cuts the link between "slow" and "holds the connection for ever".
3. **A retry budget** with backoff cuts the link between "timeout" and "more load".
4. **A robust index** removes the trigger's power.

**A trap for whoever is on call:** the traffic graph rises during this failure, so it looks like an attack or a noisy customer. Ask first: *did the time per query change before the traffic did?*

---

## 6. Map to Rare.lab's stack

I know your stack from your prompt, not from inspecting it. Check each point against the real project.

**What already protects you:**
- **Published scenes are immutable files on R2.** If a published embed loads only from R2, a Postgres flip cannot break it. Keep that path free of database calls. It is your best bulkhead.
- **Supabase sets time limits by role.** The documentation lists 3 seconds for `anon` and 8 seconds for `authenticated` (SOURCE).

**Those limits are looser than they look.** At 8 seconds each, only 2 bad queries a second would hold 16 connections (INFERENCE).

**Your next ceiling: the editor's list and dashboard queries, once one table passes about 10 million rows.** Think of versions, assets or events. Three things in your setup raise the risk:
- **Row level security (RLS)** adds a hidden filter to every query. When that filter calls a function such as `auth.uid()`, the planner may not know the value in advance. It then has to assume an average user (MEMORY). Your biggest customer is not average.
- **Mostly empty columns**, such as `deleted_at`, `published_at` or `forked_from`. These are the same shape as Clerk's trigger.
- **"Newest 20 in this workspace"** is probably your most common query, and it is mechanism 5 exactly.

**What I would do, in order:**

1. **Fix the common list query.** This also helps RLS:
   ```sql
   create index concurrently on scenes (workspace_id, updated_at desc);
   ```
2. **Find your mostly empty columns:**
   ```sql
   select tablename, attname, null_frac
   from pg_stats
   where schemaname = 'public' and null_frac > 0.99;
   ```
   A value of exactly `1` means the sample saw nothing at all. Check whether that is true.
3. **Raise the sample on those columns only:**
   ```sql
   alter table scenes alter column forked_from set statistics 1000;
   analyze scenes;
   ```
4. **Give reports their own role**, with a short time limit and a small pool. Never share the editor's connections:
   ```sql
   alter role reporting set statement_timeout = '2s';
   alter role reporting connection limit 3;
   ```
5. **Save a snapshot of `pg_stat_statements` every few minutes.** Supabase turns this extension on by default (SOURCE). Alarm when a query's average time jumps tenfold while its call count stays flat. That pattern points to a flip.
6. **Write a one-page runbook.** Find the query using the most total time. Compare estimated and actual rows. Run `analyze` on its tables. If it stays slow, switch that feature off with a flag (Day 68).

**One warning about step 6:** a fresh ANALYZE is another draw from the same lottery. It ended Clerk's outage, and it will usually work. It is first aid, so follow it with step 1 or 3.

**What not to do yet:** pin plans, or move to another database for this. A good index and a separate pool cover most of the risk at your size.

---

## 7. Check yourself

<details><summary>1. Nobody deployed. Traffic is normal. Database CPU jumped to 100% at 08:11. What do you check first?</summary>

Which query's average time changed, using `pg_stat_statements`. Then check when its tables were last analyzed: `select relname, last_autoanalyze from pg_stat_user_tables`. If that time matches 08:11, suspect a flip. Compare estimated and actual rows to confirm it.
</details>

<details><summary>2. A teammate suggests failing over to the replica. Will that help?</summary>

Probably not. A physical replica carries the same statistics, so it makes the same bad choice. You would add a failover's risks (Day 101) and keep the problem. Run ANALYZE, or limit the query, first.
</details>

<details><summary>3. You set a 100 ms time limit on reports. Reports arrive at 200 a second, and the shared pool has 10 connections. Is the rest of the app safe?</summary>

No. If every report hits the limit, you need 200 x 0.1 = 20 connections. You have 10. The limit reduces the damage, but only a separate pool puts a cap on it.
</details>

---

## 8. References, explained in plain language

**Clerk, "Postmortem: Clerk System Outage (February 19, 2026)".** The company's own account of the chain in section 1. It plans alerts for plan flips. *Read it for:* how an outage can start with no deploy, no attack and no hardware fault.

**Postgres FM podcast, "Plan flips".** Two Postgres specialists discuss flips, using Clerk as the example. They argue the postmortem stops asking "why" too early, and that the automatic ANALYZE deserves a closer look. *Listen for:* what an expert asks after the first explanation.

**GoCardless, "Debugging the Postgres query planner".** A payments company met the same family of bug. Postgres misjudged how many different payouts a table held, by about 100 times, because related rows sat next to each other on disk. That skewed the sample. *Read it for:* a patient, step-by-step investigation.

**PlanetScale, "When the Postgres query planner goes rogue".** One query pattern suddenly took almost 50% of a cluster's running time. They first capped that query's resources, then looked for the cause. PlanetScale sells that capping feature. *Read it for:* the right order of work: contain first, diagnose second.

**pganalyze, "The impact of ORDER BY + LIMIT on index usage".** The "newest 20" trap, with an example that took over 10 minutes instead of 0.029 ms. pganalyze sells Postgres monitoring. *Read it for:* mechanism 5 explained in five minutes.

**Research paper: "How Good Are Query Optimizers, Really?" (VLDB 2015), and the 2025 follow-up "Still Asking".** The authors ran 113 realistic queries on several databases. Wrong row counts were the main cause of bad routes. Ten years later, they report that it is still largely true. *Read the introduction and conclusions* to see that this is an open problem, and not a Postgres bug.

**Research paper: "Metastable Failures in the Wild" (OSDI 2022).** A study of public incident reports. It explains why some systems stay down after the cause has gone. *Read it for:* the difference between a trigger and the loop that sustains it.

**Research paper: "Amazon DynamoDB" (USENIX ATC 2022), and Marc Brooker's blog post on predictability.** The case for a database that does less, but always takes the same time. Brooker works at AWS. *Read the blog post first*, because it is short.

**Postgres mailing list: "autoanalyze creates bad plan, manual analyze fixes it?" (2020).** Clerk's story, six years earlier and from another user: a route about 10 times slower, fixed by a manual ANALYZE. In a separate 2021 thread, Tom Lane, a long-time core Postgres developer, says of bad plan choices that there is no good answer yet. *Read them for:* comfort. Experts hit this too.

**Postgres mailing list: "How to observe plan_cache_mode transition from custom to generic plan?".** Another way to flip. A prepared statement may switch, after five runs, to one general route for all values. That can hurt when one tenant is huge. *Read it if* you use prepared statements and one customer is mysteriously slow.

**PostgreSQL 19 documentation, `pg_plan_advice` and `pg_stash_advice`, plus Snowflake's "A New Postgres Feature You Will Probably Never Need".** The manual, and a view that argues for caution. *Read the second one before* using the first.

**Microsoft, "Automatic tuning", and AWS, "Aurora query plan management".** Two commercial answers to flips: roll back automatically, or approve in advance. *Read them for:* the idea. Both treat a route like a deploy, with a rollback.

**Video: Robert Haas, "PostgreSQL Optimizer Methodology" (Carnegie Mellon seminar, 2021).** A Postgres developer explains how the planner uses statistics and picks joins. I read only the description. *Watch it when* you are ready for an hour of depth.

**Video: Tomas Vondra, "Where do the performance cliffs come from?" (POSETTE 2024).** Why a tiny change can make a query suddenly much slower. I read only the description. *Watch it for:* the wider idea behind today's lesson.

**Supabase docs: timeouts, RLS performance, `index_advisor`.** Your real limits and tools. The RLS page says to index the columns your policies use. `index_advisor` suggests indexes for a query. *Read the timeouts page* before you change any limit.

**I looked for Reddit, Hacker News and Stack Overflow threads too.** The searches returned none that matched, so I list none.

**Your pasted video: LeetCode system design mock interview.** Full summary in [Day 74](074-leetcode-online-judge-end-to-end.md). One link to today: they compute the leaderboard by querying the submissions table for a contest. That is a filter plus a sort, on a table where one live contest is far bigger than the rest. A strong line for the interview: "I would index by contest and score, so the route stays good for a huge contest. I would also give leaderboard reads their own connection pool, so a slow leaderboard can never block code submissions."

---

## 9. One-line takeaway

Your query's speed depends on a guess that is refreshed without asking you, so pave the bad route, cap what one query can hold, and set an alarm for when the route changes.

---

## Sources

- Clerk postmortem, 19 February 2026: https://clerk.com/blog/2026-02-19-system-outage-postmortem
- Postgres FM, Plan flips: https://postgres.fm/episodes/plan-flips
- GoCardless, Debugging the Postgres query planner: https://gocardless.com/blog/debugging-the-postgres-query-planner
- PlanetScale, When the Postgres query planner goes rogue: https://planetscale.com/blog/when-the-postgres-query-planner-goes-rogue
- pganalyze, ORDER BY + LIMIT: https://pganalyze.com/blog/5mins-postgres-planner-order-by-limit
- How Good Are Query Optimizers, Really?: https://15721.courses.cs.cmu.edu/spring2020/papers/22-costmodels/p204-leis.pdf
- Still Asking (2025): https://ir.cwi.nl/pub/35880/35880.pdf
- Metastable Failures in the Wild: https://www.usenix.org/conference/osdi22/presentation/huang-lexiang
- DynamoDB paper, USENIX ATC 2022: https://usenix.org/system/files/atc22-elhemali.pdf
- Marc Brooker, predictability: https://brooker.co.za/blog/2022/01/19/predictability/
- Autoanalyze creates bad plan (2020): https://postgresql.org/message-id/CAJSLCQ0rVeA1i%2BvkoHP%2Bf4jDb5scAsybhDw7nX4od%2BiQyEd6PQ%40mail.gmail.com
- Tom Lane, plan choice thread (2021): https://www.postgresql.org/message-id/981778.1631716477@sss.pgh.pa.us
- Custom and generic plans thread: https://www.postgresql.org/message-id/3968ca671180b32b8199b2a1c1fbf9a43fa14d60.camel@cybertec.at
- ANALYZE sample size: https://thebuild.com/blog/all-your-gucs-in-a-row-defaultstatisticstarget/
- Postgres autovacuum settings: https://postgresql.org/docs/current/runtime-config-vacuum.html
- PostgreSQL 19 release notes: https://www.postgresql.org/docs/19/release-19.html
- pg_plan_advice: https://www.postgresql.org/docs/current/pgplanadvice.html
- pg_stash_advice: https://www.postgresql.org/docs/current/pgstashadvice.html
- Snowflake on Postgres 19 plan hints: https://www.snowflake.com/en/blog/engineering/postgres-19-query-plan-hints/
- SQL Server automatic tuning: https://learn.microsoft.com/en-us/sql/relational-databases/automatic-tuning
- Aurora query plan management: https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/AuroraPostgreSQL.Optimize.overview.html
- Video, Robert Haas: https://db.cs.cmu.edu/events/vaccination-2021-postgresql-optimizer-methodology-robert-haas/
- Video, Tomas Vondra: https://learn.microsoft.com/en-us/shows/posette-an-event-for-postgres-2024/where-do-the-performance-cliffs-come-from
- Supabase timeouts: https://supabase.com/docs/guides/database/postgres/timeouts
- Supabase RLS performance: https://supabase.com/docs/guides/troubleshooting/rls-performance-and-best-practices-Z5Jjwv
- Supabase index_advisor: https://supabase.com/docs/guides/database/extensions/index_advisor
- Supabase, inspect the database: https://supabase.com/docs/guides/database/inspect
