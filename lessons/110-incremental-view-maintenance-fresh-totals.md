# Day 110: How do you show a fresh total without counting everything again?

**Date:** 2026-12-31
**Difficulty:** Advanced (builds on hot keys Day 16, change capture Day 17, write skew Day 29, vacuum Day 88)
**Topic:** Incremental view maintenance. Keeping stored answers correct while the data underneath keeps changing.
**Stack relevance:** Every "views this week" number, dashboard and leaderboard you will ever build. See section 6.
**Lab:** [labs/110-views-lab.sh](labs/110-views-lab.sh). Real Postgres 16, about 1 minute, 2 GB of disk.

**How to read the claims:**
- **LAB** = I ran it today on one 4-core machine. I ran it three times, the first with longer timings. Numbers are from the second run, and the others gave the same picture.
- **SOURCE** = stated in the linked page. I could open only the pg_ivm README. **Everything else I read as search excerpts,** because this environment blocked the sites.
- **MEMORY** = standard knowledge I did not re-check today.
- **INFERENCE** = my own reasoning or arithmetic.

---

## 0. Six words you need

- **Base data:** the raw facts. One row per view, order or like.
- **Derived data:** an answer worked out from the facts, such as "scene 7 has 512 views".
- **View:** a saved question. Postgres works out the answer each time you ask.
- **Materialized view:** a saved *answer*. Fast to read, and out of date until you refresh it.
- **Delta:** just the change. "+1 view on scene 7."
- **Incremental view maintenance (IVM):** updating the saved answer using only the delta.

The lesson in one sentence: **do work in proportion to what changed, not to what exists, and take great care that every change is counted exactly once.**

*A shopkeeper does not recount the whole till after each sale. They add the sale to a running total.*

---

## 1. The company and the breaking number

**Netflix** counts things constantly, such as user interactions. Its Distributed Counter service was handling close to **75,000 count requests a second** worldwide, with single-digit millisecond response times (SOURCE, a 2024 figure).

That is spread over many counters. The number that breaks *you* arrives much earlier, on **one popular row**:

> **About 500 writes a second.** That is where my Postgres stopped when 64 writers all updated the same total, with a disk that takes 1 ms to confirm (LAB).

Leaving a small note for later, instead of updating the total, reached **16,871 writes a second** on the same machine (LAB).

---

## 2. Why the naive design dies

There are three natural first versions. I used 10 million views of 20,000 scenes (LAB).

### Version A: count when asked

`select count(*) ... group by scene` took **583 ms**.
- It reads all 10 million rows to answer a question about today.
- 10 dashboards refreshing every 5 seconds need about 1.2 seconds of work every second (INFERENCE).
- Data doubles, and the time roughly doubles.

### Version B: a materialized view on a timer

Reads become fast. The refresh does not. After adding just 1,000 views:

| Method | Time |
|---|---|
| `REFRESH MATERIALIZED VIEW` | 602 ms |
| `REFRESH ... CONCURRENTLY` | 782 ms |
| **Add only the 1,000 new views to a totals table** | **7 ms** |

- Postgres recounts all 10 million rows because 1,000 changed.
- A plain refresh also blocks readers while it runs. `CONCURRENTLY` does not, but it does more work (MEMORY).
- The pg_ivm project shows the same gap: a 9 ms update, followed by a **20.6 second** refresh (SOURCE).
- One day the refresh takes longer than its timer interval. From then on, you are never up to date.

### Version C: update the total inside every write

Now it is always fresh. But a row can be changed by only one transaction at a time, and each one holds the lock until the disk confirms:

| 64 writers, one popular scene | Writes a second | Average wait |
|---|---|---|
| Update the total each time | **497** | 129 ms |
| Leave a note, total it later | **16,871** | 3.8 ms |

*One ticket window, and everyone must wait for the clerk to finish the paperwork before the next person steps up.*

More CPU does not help. The queue is for **one row**.

---

## 3. The architecture, top to bottom

```
Clients (viewers, dashboards)
  |  Job: send each event with its own unique id, and reuse that id on a retry.
  |  Analogy: a numbered raffle ticket. Hand it in twice, it counts once.
  v
Edge / CDN
  |  Job: serve the finished number from cache for a few seconds.
  |  Analogy: a photocopy of the scoreboard.
  v
Load balancer
  |  Job: spread requests across app servers.
  |  Analogy: a queue marshal.
  v
Stateless app tier
  |  Job: check the event and pass it on. It keeps no totals in memory.
  |  Analogy: a doorman who hands over tickets, and never counts them himself.
  v
Queue (the shock absorber)
  |  Job: hold a burst, so the database sees steady batches.
  |  Analogy: a waiting room.
  v
Database primary: three tables
  |  1. EVENTS   the facts, one row each, unique id
  |  2. NOTES    small deltas: "+1 on scene 7"
  |  3. TOTALS   the saved answer, one row per scene
  |
  |     FOLDER, a small job every few seconds:
  |     delete a batch of notes AND add them to totals, in one transaction.
  |     Analogy: a clerk who empties the tip jar into the till and writes one line.
  v
Read replicas and cache
  |  Job: serve TOTALS. Never let dashboards scan EVENTS on the primary.
  |  Analogy: extra scoreboards around the stadium.
  v
Sharding, when one primary is full
     Job: split by scene id, so a scene's notes and total live together.
     Analogy: one clerk for A to M, another for N to Z.

Load shedding: under pressure, fold less often. The number gets older. It does not get wrong.
```

**How Netflix does it (SOURCE, from third-party summaries):**
- Each count is an unchangeable event with an idempotency key, so a retry is safe.
- A background **rollup** adds up events since the last rollup, and saves the total with a timestamp.
- The rollup stays a few seconds behind the present on purpose, so late arrivals have landed.
- The same counter always goes to the same in-memory queue, which avoids duplicate work.
- Totals are kept in a cache for reads. A read returns the last total, and also triggers a new rollup.

**One view, end to end.**
1. Asha opens a page with your embed. The browser makes an id and sends "scene 7 viewed".
2. Their phone loses signal and sends it again, with the same id.
3. The database accepts the first. The second does nothing.
4. One note is written: +1 on scene 7.
5. Seconds later, the folder adds it to the total, along with thousands of others, as **one** update.

**What breaks at three sizes (INFERENCE):**

| Size | What works | What breaks next |
|---|---|---|
| 1,000 events | Count when asked | Nothing. Do not build more |
| 100,000 | Count when asked, with an index and a short cache | One screen that needs many totals at once |
| 10 million and more | Events, notes, folder, totals | One database's write capacity. Then add a queue, then shard |

---

## 4. The transferable mechanisms

**1. Pay for the delta.** The cost should follow the change, not the table: 7 ms against 602 ms (LAB). The research paper DBSP puts it formally. The possible speedup is roughly *size of data / size of change* (SOURCE).

**2. Leave a note, fold later.** Inserts do not queue behind each other the way updates to one row do.
- Folding 49,753 notes took **31 ms** and touched the total **once** (LAB).
- **You can still read an exact number:** total + waiting notes, *in one query*. Netflix has an experimental counter that works this way (SOURCE).
- A cousin is the **slotted counter**: spread one total over, say, 100 rows, and sum them to read (SOURCE, PlanetScale).

**3. Count each change once.** The folder needs to know which notes are new. The obvious way is a bookmark: "I have read up to id 500." I folded while 32 writers kept writing (LAB):

| How the folder picks notes | True count | Total | Lost |
|---|---|---|---|
| Bookmark: `id > last seen` | 18,453 | 18,385 | **68** |
| Delete the notes you count, in the same transaction | 18,453 | 18,453 | **0** |

- Why: ids are given out *before* commit. Note 499 may commit after note 500. The bookmark has already passed it, so it is lost **forever, with no error**.
- *A teacher ticks off "everyone up to seat 500" while the child in seat 499 is still in the corridor.*
- Deleting works because it only touches notes that are really there. The rest wait for the next round.

**4. Know which answers can be undone.** I deleted the largest row from a million, then subtracted it from the stored answers (LAB):

| | After subtracting | Truth |
|---|---|---|
| Count | 999,999 | 999,999 |
| Sum | 499,999,500,000 | 499,999,500,000 |
| Max | **1,000,000** | **999,999** |

- **Count and sum** can be reversed. Store both, and you get the average for free.
- **Max and min** cannot. Once the top value leaves, you must look again. pg_ivm does exactly that (SOURCE).
- **Unique visitors and percentiles** need more: a list, or a sketch such as HyperLogLog (Day 28).
- Mergify split its work along this line. A trigger keeps counts, sums, min and max. A background service recomputes only the percentiles (SOURCE).

**5. A join has two sides, and both can move at once.** I kept a view of orders joined to customers with ordinary triggers. An order and its customer were added at the same moment, in two transactions, 200 times (LAB):

| | Real matches | In the view |
|---|---|---|
| Each trigger looks up the other table | 200 | **0** |
| Same, one writer at a time | 200 | **200** |

- Neither transaction could see the other's uncommitted row. Each thought: "no match yet".
- In maths, the change to a join has **three** parts: new A with old B, old A with new B, and **new A with new B**. The last one is what vanished.
- pg_ivm avoids this by locking the view during changes (SOURCE). That is safe, but writers now queue.
- *Two friends each check whether the other has arrived, at the same second, from different doors. Both go home.*

**6. Always lock in the same order.** Each write updated two totals out of 20, with 32 writers (LAB):

| | Deadlocks in 3 s | Writes a second |
|---|---|---|
| Any order | 24 | 42 |
| Smaller id first | **0** | **1,700** |

I set deadlock detection to 0.2 s. Postgres waits 1 s by default (MEMORY), so real life would be worse.

---

## 5. The trade-offs, and the loop behind the failure

### Consistency or availability, per type of data

| Data | Choice | Why |
|---|---|---|
| Raw events | Consistency and durability | They are the truth. Every total can be rebuilt from them |
| Public view count | Availability, seconds old | Nobody is harmed by 512 instead of 514 |
| "You have used 9,990 of 10,000 renders" | Exact: total + notes in one query | A wrong answer blocks or overcharges someone |
| Money owed | Update in the same transaction, or a ledger (Day 82) | Late is not acceptable |

**What this design chooses, and why:** totals may be a few seconds *late*, but never *wrong*. Late repairs itself. Wrong stays wrong.

### Cost against latency

- **Fold more often:** fresher numbers, more work. **Fold less often:** older numbers, bigger and more efficient batches.
- **Every stored answer taxes every write.** Five totals per event means five deltas per event. Store only answers that people read often.
- **Keep a slow, honest check.** Once a night, recount a small sample from events and compare. Silent drift is the real danger here, and nothing else will tell you.

### The systems-thinking lens: the old snapshot loop

Postgres never changes a row in place. Each update writes a new version, and old versions are cleaned up once nobody could need them. A long-running report *might* need them, so cleaning stops for everyone.

I updated one total from 8 writers while an old transaction stayed open (LAB):

| | First 3 s | Next 3 s | Next 3 s |
|---|---|---|---|
| No report open | 24,090/s | 24,553/s | 24,283/s |
| **Report open** | 10,618/s | 4,982/s | **3,864/s** |
| Report closed | 25,676/s | 25,444/s | 26,746/s |

The disk wait was switched off here, to show only this effect. In production this becomes a loop (INFERENCE):

```
A dashboard runs a long query
   -> old versions of the hot total cannot be cleaned
   -> every update and read steps over more old versions
   -> folding slows, and waiting notes pile up
   -> exact reads (total + notes) get slower too
   -> people see a slow dashboard and press refresh
   -> more long queries (back to the top)
```

**A bigger machine only delays this.** What breaks the loop:
1. **Update the hot row rarely.** One update per fold leaves a few old versions a minute, not thousands a second.
2. **Limit how long a transaction may live:** `statement_timeout`, and `idle_in_transaction_session_timeout`.
3. **Move long reports elsewhere,** to a replica or a warehouse. A replica with `hot_standby_feedback` on can still hold back cleaning on the primary (MEMORY).
4. **One folder at a time, with a batch limit.** If one is still running, the next skips its turn.

**How to spot it at 3 AM:** graph two things. The age of the oldest open transaction, and the number of waiting notes. If both climb together, end the old transaction first. Adding folders will not help.

---

## 6. Map to Rare.lab's stack

I know your stack from your prompt, not from inspecting it. Check each point against the real project.

**What you already have:**
- **Immutable scenes in R2.** A published scene never changes, so anything worked out from it (size, node count, thumbnail) never goes stale. That is the best kind of derived data.
- **The manifest** is itself a small derived answer: "which version is live". It is maintained on every publish.

**Your next ceiling: counting embed views.** Editor traffic follows your team's customers. Embed traffic follows *their* visitors. One customer on a busy homepage can pass 500 views a second, on one scene.

**A security trap first.** Materialized views do not support RLS (SOURCE). I tested it: a user allowed to see 1 row in the table saw **both** rows through the materialized view (LAB). Supabase's advisor warns about this (SOURCE). Keep them out of the exposed API schema. An ordinary totals *table* can have RLS.

**What I would do, in order:**

1. **Do nothing until a count is slow.** Below about 100,000 events, count when asked.
2. **Then use these three tables.** I ran this SQL (LAB). One view sent three times, including once *after* folding, was counted once:
   ```sql
   create table embed_events (event_id uuid primary key, scene int not null, at timestamptz not null default now());
   create table embed_notes  (id bigserial primary key, scene int not null, dn int not null);
   create table embed_totals (scene int primary key, n bigint not null);

   create function record_view(e uuid, sc int) returns void language sql as $$
     with fresh as (
       insert into embed_events (event_id, scene) values (e, sc)
       on conflict do nothing returning scene)          -- a retry returns nothing
     insert into embed_notes (scene, dn) select scene, 1 from fresh
   $$;

   create function fold_notes() returns void language plpgsql as $$ begin
     if not pg_try_advisory_xact_lock(110) then return; end if;   -- one folder at a time
     with d as (
       delete from embed_notes
       where id in (select id from embed_notes order by id limit 50000)
       returning scene, dn),
     g as (select scene, sum(dn) n from d group by scene order by scene)
     insert into embed_totals as t select scene, n from g
     on conflict (scene) do update set n = t.n + excluded.n;
   end $$;
   ```
   Use your real scene id type. Turn on RLS for all three tables, and let only your server call the two functions (Day 109 shows how to revoke them properly).
3. **Schedule the folder** with `pg_cron`. Supabase supports intervals of 1 to 59 seconds (SOURCE):
   ```sql
   select cron.schedule('fold-embed-notes', '10 seconds', 'select fold_notes()');
   ```
4. **For an exact number, use one query,** so both parts come from the same moment:
   ```sql
   select coalesce((select n from embed_totals where scene = 7), 0)
        + coalesce((select sum(dn) from embed_notes where scene = 7), 0);
   ```
5. **Do not let the embed write to Postgres directly.** Send views to a Worker, then a Cloudflare Queue, then insert in batches. The customer's page must never wait for your counter.
6. **Decide how long to keep event ids.** Once an id is deleted, a late retry counts again. Keep them longer than your longest retry, for example 7 days.

**An alternative for charts:** Cloudflare's Workers Analytics Engine takes data points straight from a Worker. Its query examples correct for sampling (SOURCE), so treat it as an estimate. Good for a graph, not for a bill.

**What not to do yet:** run Materialize or Feldera. They earn their place when you have many joins that must be fresh within a second. You have one counter.

---

## 7. Check yourself

<details><summary>1. A teammate says: "Refresh the materialized view every 5 seconds. It only takes 600 ms." What do you ask?</summary>

"How fast is the table growing?" At ten times the data, the refresh takes about 6 seconds, longer than the timer. Also ask how much changes in 5 seconds. If it is 1,000 rows out of 10 million, nearly all that work is wasted.
</details>

<details><summary>2. Your total is slightly lower than the true count. There are no errors. Where do you look first?</summary>

At how the folder chooses new rows. `id > last` or `created_at > last` skips rows that commit late. Switch to deleting the notes you count, then rebuild the total from events once.
</details>

<details><summary>3. You store "fastest render per scene". A user deletes that render. Can you fix the stored number from the delta alone?</summary>

No. It is a minimum, so it cannot be subtracted. Look up the next fastest. An index on `(scene, render_ms)` makes that a very quick read.
</details>

---

## 8. References, explained in plain language

Only the pg_ivm page was opened. The rest I read as search excerpts.

**Netflix Technology Blog, "Netflix's Distributed Counter Abstraction" (November 2024).** The story behind section 1. Netflix offers a fast "best effort" counter kept in a cache, and a slower, durable one built from events and rollups. I read about it through the summaries below, not the original. *Read it for:* how they compare several designs before choosing.

**InfoQ, ByteByteGo and Hello Interview on the same system.** Three shorter retellings. InfoQ gives the numbers. ByteByteGo explains the queues. Hello Interview explains what an interviewer would want to hear, and it is the site your video's guest recommends. *Start with Hello Interview.*

**pg_ivm README (GitHub, opened).** A Postgres extension that keeps some materialized views fresh using triggers. It shows the 20.6 second refresh from section 2. It also lists its limits: no window functions, no `HAVING`, no partitioned tables, and a lock that makes most writers queue. *Read the "Restrictions" part.* It teaches which questions are hard to maintain.

**Research paper: Budiu, McSherry and others, "DBSP: Automatic Incremental View Maintenance for Rich Query Languages" (VLDB 2023).** It shows how to turn a very wide range of SQL into a version that works on changes. The key idea is giving each row a **weight**: +1 for added, -1 for removed. Deleting then becomes ordinary arithmetic. *Read the introduction and the first examples.*

**Research paper: "OpenIVM: a SQL-to-SQL Compiler for Incremental Computations" (2024).** The same idea, but it writes out plain SQL. It says the change to a join needs three joins, which is section 4, point 5. *Easier than DBSP if you think in SQL.*

**Frank McSherry's talks (Stanford CS520 and CWI) and Mihai Budiu's page of recorded talks.** McSherry is behind Materialize, and Budiu is lead author of DBSP. I have not watched them. *Try Budiu's VLDB 2023 talk if you prefer video.*

**Citus blog, Marco Slot, "Scalable incremental data aggregation on Postgres and Citus" (2018).** Totals built from windows of event ids, with a lock on a small bookkeeping row. They report over a million rows a second on 4 machines, with totals about 10 seconds behind. *Read it for:* a careful version of the bookmark that failed in my lab.

**PlanetScale, "The Slotted Counter Pattern".** One counter spread over many rows. It suggests 10 to 100 slots. The idea came from slow counter updates at GitHub. *A five minute read.*

**Mergify, "Two counters instead of a materialized view" (July 2026).** A small team's real choice. They delete raw data early, so a view that recounts from raw data cannot work. *Read it for:* splitting cheap totals from expensive ones.

**Brandur Leach, "Postgres Job Queues & Failure By MVCC".** One long transaction left 60,000 jobs waiting, because old versions could not be cleaned. It is section 5's loop in a job queue. *The best explanation of this trap I know of.*

**Postgres mailing list threads on counters kept by triggers.** I looked for Reddit, Stack Overflow and Hacker News threads, and these were more useful. People report the same deadlocks as my lab, and suggest the same cure: insert the change, and total it later.

**Supabase docs: advisors, and pg_cron.** The advisor page explains the materialized view warning. The cron page shows the seconds syntax. *Run the advisor on your project today.*

**Your pasted video: LeetCode system design mock interview.** Full summary in [Day 74](074-leetcode-online-judge-end-to-end.md). The live leaderboard in it is today's lesson:
- She starts with one query over all submissions for a contest. That is **version A**.
- She then rejects querying the database every 5 seconds, and suggests a cache that is recomputed on a timer. That is **version B**. She correctly says it is "not really real time", and that the database is still being queried.
- The next step, which would impress an interviewer: "When a submission is judged, I send the delta. A worker adds it to that user's score, once per submission id. The leaderboard reads the scores and never scans submissions." Day 54 covers the ranking part.

---

## 9. One-line takeaway

Store the facts, leave a small note for each change, and fold the notes into the total in one transaction, so the number may be a few seconds late but is never wrong.

---

## Sources

- Netflix original post (not opened): https://netflixtechblog.com/netflixs-distributed-counter-abstraction-8d0c45eb66b2
- InfoQ on Netflix's counter: https://www.infoq.com/news/2024/12/netflix-distributed-counter
- ByteByteGo: https://blog.bytebytego.com/p/how-netflix-built-a-distributed-counter
- Hello Interview: https://hellointerview.substack.com/p/netflixs-counter-abstraction-a-hidden
- Third-party wiki summary (read triggers a rollup): https://sysdesign-wiki.pages.dev/sources/2024-11-13-netflix-netflixs-distributed-counter-abstraction/
- pg_ivm: https://github.com/sraoss/pg_ivm
- DBSP paper: https://www.vldb.org/pvldb/vol16/p1601-budiu.pdf
- OpenIVM paper: https://arxiv.org/pdf/2404.16486
- McSherry, Stanford CS520: https://web.stanford.edu/class/cs520/abstracts/mcsherry.html
- McSherry, CWI: https://dsdsd.da.cwi.nl/past_talks/materialize/
- Budiu's talks: https://mihaibudiu.github.io/work/index.html
- Citus: https://www.citusdata.com/blog/2018/06/14/scalable-incremental-data-aggregation/
- PlanetScale: https://planetscale.com/blog/the-slotted-counter-pattern
- Slotted counters at GitHub: https://planet.mysql.com/entry/?id=5988579
- Mergify: https://mergify.com/blog/two-counters-instead-of-a-materialized-view
- Brandur, job queues: https://brandur.org/postgres-queues
- Mailing list, counts by trigger: https://www.postgresql.org/message-id/503CC439.1060507%40ringerc.id.au
- Mailing list, deadlock on a parent counter: https://www.postgresql.org/message-id/C15F9B88FF75254CACAE9A261BE9CD7A03EEF92A%40MAIL02.fnal.gov
- Supabase advisors: https://supabase.com/docs/guides/observability/advisors.md
- Supabase pg_cron: https://supabase.com/docs/guides/database/extensions/pgcron
- Workers Analytics Engine, billing recipe: https://developers.cloudflare.com/analytics/analytics-engine/recipes/usage-based-billing-for-your-saas-product/
