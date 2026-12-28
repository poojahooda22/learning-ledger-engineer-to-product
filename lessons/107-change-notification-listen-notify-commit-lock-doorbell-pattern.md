# Day 107: How can a database tell everyone "something changed" without freezing its own writes?

**Date:** 2026-12-28
**Difficulty:** Advanced (builds on change data capture Day 17, connection pooling Day 78, WebSocket gateways Day 98)
**Topic:** Change notification. The hidden lock behind Postgres `NOTIFY`, why a message should be a doorbell and not a parcel, and how to read a feed without skipping rows.
**Stack relevance:** You run Supabase Postgres. A live preview or a "scene was updated" badge leads straight to this problem. See section 6.
**Lab:** a real Postgres 16. Script: [labs/107-notify-lab.sh](labs/107-notify-lab.sh). It takes about 1 minute.

**How to read the claims:**
- **LAB** = I ran it today. I added 1 ms to each disk confirmation, to act like a network disk, unless I say "fast disk".
- **SOURCE** = stated in search excerpts of the linked page. I could not open the full pages, because this environment blocks those sites.
- **MEMORY** = standard knowledge I did not re-check today.
- **INFERENCE** = my own reasoning or arithmetic.

---

## 0. Seven words you need

- **Transaction:** a group of changes that all happen, or none do.
- **Commit:** the moment a transaction becomes permanent. The database waits for the disk to confirm.
- **Group commit:** many transactions sharing one disk confirmation. *One lift carrying 20 people instead of one.*
- **Lock:** a "one at a time" rule. Everyone else queues.
- **LISTEN / NOTIFY:** Postgres's built-in announcements. One connection says `LISTEN feed`. Another says `NOTIFY feed`. The first is told.
- **WAL (write-ahead log):** the diary where Postgres writes every change first.
- **Cursor:** a reader's bookmark. "I have read up to here."

The lesson is one tension: **you want to hear about a change at once, and you do not want the announcement to slow the change down.**

---

## 1. The company and the breaking number

**Recall.ai** runs bots that join video meetings and record them. Between **19 and 22 March 2025**, its main Postgres database went down **three times** (SOURCE). It had tens of thousands of writers at once (SOURCE).

The cause was one friendly feature: `NOTIFY`. When a transaction that used `NOTIFY` commits, Postgres takes **one lock for the entire server** (SOURCE).

**The breaking number: about 720 commits per second.** I reproduced it with 64 writers (LAB):

| Writers | Without NOTIFY | With NOTIFY in every transaction |
|---|---|---|
| 1 | 693 commits/s | 677 commits/s |
| 16 | 6,252 | 752 |
| 64 | **16,557** | **720** |

Read down the last column. **Adding writers adds nothing.** Each commit just waits longer: 1.5 ms with 1 writer, 89 ms with 64.

Look at the first row too. With one writer the cost is invisible, so your laptop will never warn you.

---

## 2. Why the naive design dies

**The demo version:** a trigger on the table runs `NOTIFY` for every row and puts the row's data in the message. Each app server listens. It is ten lines of code, and it feels like magic.

**1. It turns off group commit.**
- Normally 64 transactions share a few disk confirmations.
- With `NOTIFY`, each one holds the lock *while it waits for the disk*. The next cannot start its own wait.
- So the ceiling is simple: **1 second / time holding the lock**. Mine was about 1.4 ms, which gives about 720.
- A quick snapshot showed 63 of 64 writers waiting for that one lock (LAB).
- *A supermarket has 64 tills. The rule says each customer must ring one shared bell while paying. It is now a shop with one till.*

A faster disk raises the ceiling, but does not remove it. On this machine's own very fast disk, 18,925 fell to 9,670 (LAB).

**The lock covers the whole server, not just your database.** Two databases on one server, both using `NOTIFY`, split the same budget: 726 fell to 357 (LAB). Writers that did not use `NOTIFY` were fine, at 11,686.

**2. Everyone wakes up for everything.** I added 300 connections listening to a *different* channel. On the fast disk, throughput fell from 11,214 to **928** (LAB). Postgres 16 wakes them all, and each finds nothing for it. This is a **thundering herd**. *A doorbell that rings in every flat in the building.*

**3. Messages are forgotten if you are not listening.** I disconnected a listener for 1 second of a 3 second run. **171 of 509 changes were lost** (LAB). Every deploy is a moment like that.

**Two more limits.** A message must be under 8,000 bytes (MEMORY). And unread messages share one 8 GB queue. If it fills, transactions that use `NOTIFY` **fail at commit** (SOURCE). One listener stuck in an open transaction let it reach 9.5% after 100,000 large messages (LAB).

**What Postgres 19 changes:** `NOTIFY` wakes only the connections listening to that channel (SOURCE). That addresses problem 2. One independent test says the commit lock, problem 1, behaves the same as before (SOURCE).

---

## 3. The architecture, top to bottom

```
Clients (browser tabs, embeds)
  |  Job: hold one connection. When the bell rings, ask "what is new since 41?"
  |  Analogy: you hear the doorbell, then you go and look at the doorstep.
  v
Edge / CDN
  |  Job: answer "which version is live?" for viewers who can wait a few seconds.
  |  Analogy: a printed notice in the shop window.
  v
Load balancer
  |  Job: spread long-lived connections across gateways.
  |  Analogy: a host seating guests evenly.
  v
Realtime gateways (hold thousands of sockets each)
  |  Job: know who follows what, and pass the bell on. One database listener per gateway.
  |  Analogy: one receptionist takes the call, then tells the 5,000 people upstairs.
  v
Stateless app tier
  |  Job: write the change, commit, and only then mark the feed "dirty".
  |  Analogy: put the parcel down first, then ring.
  v
Cache
  |  Job: many clients ask for the same new version. Read it from the database once.
  |  Analogy: one photocopy for the whole class.
  v
Database primary: the data and a "changes" row, in ONE transaction
  |  Job: be the truth. The changes table is the list you can always re-read.
  |
  +--> Ringer: at most 20 rings a second, however many writes arrive.
  |      Analogy: a bus every few minutes, not one taxi per person.
  +--> Read replicas: serve catch-up reads. They may be slightly behind,
  |      so a client that asks for version 42 and gets 41 tries again.
  +--> WAL reader: at bigger scale, read the diary instead of using triggers.
         Analogy: a clerk reads the ledger. Shoppers never notice.

Sharding: each shard has its own feed, and a reader keeps one bookmark per shard.
Load shedding: when busy, ring less often. Everyone is a little later, nobody is wrong.
```

**One change, end to end.**
1. Maya saves a scene. The app writes the scene and a `changes` row, and commits.
2. The feed is now "dirty". Within 50 ms the ringer sends one short message.
3. In those 50 ms, 300 other saves also happened. They share that ring.
4. Each gateway reads the new rows once, then tells only the interested people.
5. Tom's laptop was asleep. It wakes, reads from its bookmark, and catches up. No message had to be saved for him.

**What breaks at three sizes (INFERENCE, except where marked):**

| Changes per second | What works | What breaks next |
|---|---|---|
| Up to about 100 | `NOTIFY` per write is fine | The commit lock |
| About 1,000 to 15,000 | Changes table plus a shared ringer: 16,249 commits/s (LAB) | One table takes every write, and one reader reads it all |
| Beyond one database | Read the WAL of each shard, as Figma does (SOURCE) | Matching each change to the right viewers |

---

## 4. The transferable mechanisms

**1. Doorbell, not parcel.**
- The message says only "something changed". The data stays in a table.
- A missed ring costs a delay. A missed parcel costs data.
- Same 1 second disconnection, reading from the table instead: **0 of 509 lost** (LAB).
- This also lets you drop, merge or repeat rings freely, because a ring means nothing by itself.

**2. Coalescing: many events, one signal.**
- Writers set a "dirty" flag. One worker checks it on a timer, and rings once.
- 64 writers plus 20 rings a second: **16,249 commits/s**, the same as no notification at all (LAB).
- DBOS did this and reports going from 2,900 to 60,000 writes per second (SOURCE).

**3. Keep the slow poll as a safety net.** The ringer can crash between the write and the ring. So readers also check every few seconds, whether or not they heard anything. *You still look at the doorstep before bed.*

How late is each design? (LAB, 8 writers)

| Design | Typical delay | Slowest 1% | Reads in 3 s |
|---|---|---|---|
| Poll every second | 538 ms | 1,076 ms | 4 |
| Poll every 100 ms | 54 ms | 175 ms | 31 |
| Doorbell, at most 20 a second | **28 ms** | **52 ms** | 62 |

Notice how good plain polling is. If a one second delay is fine, **you do not need a doorbell at all.** The doorbell's real gift is silence: when nothing changes, nothing is read.

**4. A bookmark that does not skip.** This is the subtle one. The obvious query is `where id > last_id`. It loses rows:
1. Transaction A takes id 10, and is slow to commit.
2. Transaction B takes id 11, and commits.
3. The reader sees 11 and moves its bookmark to 11.
4. A commits. Row 10 now exists, **behind the bookmark**, forever unread.

I made 5% of transactions finish 5 to 30 ms late. **175 of 4,342 changes were never seen** (LAB). No error appeared anywhere.

The fix is to store each row's transaction number, and read only up to the oldest transaction still running:
```sql
create table changes (
  id   bigserial primary key,
  xid  xid8 not null default pg_current_xact_id(),
  scene_id uuid not null,
  version  int  not null
);
create index on changes (xid, id);

select id, xid, scene_id, version from changes
where (xid, id) > ($1::xid8, $2)                       -- my bookmark
  and xid < pg_snapshot_xmin(pg_current_snapshot())    -- everything before this has finished
order by xid, id;
```
- Result: **0 missed** (LAB).
- **The cost:** one long transaction holds the whole feed back. Set a time limit on transactions.
- *Post office tickets: do not announce "served up to 11" while number 10 is still at the counter.*

**5. One listener per process.** Open one `LISTEN` connection and share its news inside the program. Brandur Leach calls this the notifier pattern (SOURCE). It saves scarce connections and shrinks the herd. That connection must go directly to Postgres, because a transaction pooler breaks `LISTEN` (Day 78).

**6. Read the diary instead (WAL tailing).** The database already writes every change in commit order. A reader can follow it, and writers do no extra work. **The cost:** Postgres keeps old WAL until that reader has read it. A dead reader can fill your disk (MEMORY). Set `max_slot_wal_keep_size`.

---

## 5. The trade-offs, and the loop behind the failure

### Consistency or availability, per type of data

| Data | Choice | Why |
|---|---|---|
| The scene and its `changes` row | Consistency: one transaction | A change with no record is invisible forever |
| The ring | Availability: may be lost, late or repeated | The table can always answer |
| Which version a viewer sees | Briefly old, but never backwards | Ignore any version lower than the one on screen |
| Cursor positions of teammates | Availability: skip the database | The next position arrives in 50 ms anyway |

**What this design chooses, and why:** strict about the record, relaxed about the announcement. The naive version is strict about both. It uses that lock so that messages arrive in commit order (MEMORY). You pay for this order even if you never needed it.

### Cost against latency

- **Fewer rings:** cheaper and later. The 50 ms timer adds about 25 ms on average. People will not notice.
- **Polling:** the load is predictable. Hasura held 1 million live subscriptions by polling once a second and batching similar questions together. Postgres stayed near 28% load (SOURCE).
- **WAL reading:** the lightest for writers, and the most work for you to run.

### The systems-thinking lens: the queue that feeds itself

```
Traffic rises, so more transactions NOTIFY at once
   -> they queue for the one lock
   -> each holds its database connection while it waits
   -> the pool runs out, and requests time out
   -> clients retry, which adds more NOTIFY transactions
   -> (back to "they queue for the one lock")
```

- This is **lock convoying**, which then becomes a retry storm.
- You can predict the wait: **writers / commits per second**. 64 / 720 = 89 ms, which is what I measured. With 1,000 writers it would be about 1.4 seconds (INFERENCE).
- **A bigger server does not help.** The lock admits one at a time, so most cores sit idle. Recall.ai said that after the change its database could use all its cores (SOURCE).
- **What breaks the loop:** cut the link between "one more write" and "one more trip through the lock". With coalescing, 10 writes or 10,000 writes cause the same 20 trips.

**How to spot it at 3 AM:** commits get slow while CPU and disk look calm. Then run:
```sql
select wait_event_type, wait_event, count(*) from pg_stat_activity
where state <> 'idle' group by 1, 2 order by 3 desc;
```
A tall pile of `Lock / object` is your clue. In `pg_locks`, this lock shows `database = 0` (LAB).

---

## 6. Map to Rare.lab's stack

I know your stack from your prompt, not from inspecting it. Check each point against the real project.

**Patterns you already use:**
- **Immutable scene files plus a manifest is already doorbell, not parcel.** The manifest says "version 42". The real content is a file that never changes. A viewer who missed 41 loses nothing.
- **Version numbers** let a browser ignore old news.

**Your next ceiling: Supabase offers two ways to push changes, and they scale differently.**

| | Postgres Changes | Broadcast |
|---|---|---|
| How it works | Reads the WAL, and checks **every subscriber's access** for each change (SOURCE) | You send a small message to a named channel |
| Setup | Very easy | A little more |
| Supabase's advice | Does not scale as well (SOURCE) | Recommended for scale (SOURCE) |

The arithmetic is what bites: 50 saves a second, with 500 people subscribed to that table, is 50 x 500 = **25,000 access checks a second** (INFERENCE). Doubling both customers and activity gives four times the work.

Good news: neither one uses a `NOTIFY` per row. Broadcast from the database stores messages in a `realtime.messages` table and reads them through replication (SOURCE). So the commit lock hits you only if **you**, or a library you install, add `NOTIFY` to a hot table.

**What I would do, in order:**

1. **Check today for the trap.** Run this in the SQL editor:
   ```sql
   select n.nspname, p.proname from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   where n.nspname <> 'pg_catalog' and p.prosrc ~* 'pg_notify|\mnotify\M';
   ```
   A hit is fine on a table that changes rarely. On an autosave table, it is a ceiling.
2. **Never open a realtime connection from a public embed.** One popular customer page could mean 100,000 sockets. Let embeds read the manifest through the CDN, cached for 30 to 60 seconds.
3. **In the editor, use Broadcast with one private channel per scene.** Send only `{ "version": 42 }`. Then only the people in that scene do any work.
4. **Ring, then fetch, and also fetch on reconnect:**
   ```js
   let shown = 0, busy = false, again = false;
   async function refresh() {
     if (busy) { again = true; return; }      // many rings, one fetch
     busy = true;
     try {
       do {
         again = false;
         const m = await loadManifest();      // must skip the browser cache
         if (m.version > shown) { shown = m.version; render(m); }  // never go backwards
       } while (again);
     } catch (e) {
       console.warn("refresh failed, the timer will retry", e);
     } finally { busy = false; }
   }
   supabase.channel(`scene:${id}`, { config: { private: true } })
     .on("broadcast", { event: "changed" }, refresh)
     .subscribe((status) => { if (status === "SUBSCRIBED") refresh(); });  // catch up
   setInterval(refresh, 30_000);              // safety net for a lost ring
   ```
5. **Keep autosave quiet.** Dragging a slider makes dozens of values a second. Send those to teammates directly, and save to Postgres about once a second.
6. **If you build your own changes feed,** copy the `xid` bookmark from section 4. Watch for old replication slots too:
   ```sql
   select slot_name, active,
          pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) as held
   from pg_replication_slots;
   ```

**What not to do yet:** run Kafka, or your own WAL reader. Steps 2 and 3 remove most of the load.

---

## 7. Check yourself

<details><summary>1. A teammate says "NOTIFY is fine, I tested it and it adds 0.1 ms". What do you ask?</summary>

"With how many writers at once?" With one writer the lock is always free. Test with 50 or more, on a disk like production's.
</details>

<details><summary>2. Your database waits for a second city to confirm each commit, which takes 60 ms. Every transaction uses NOTIFY. What is the ceiling?</summary>

About 1,000 / 60 = 16 commits a second, for the whole server. The lock is held during that wait (INFERENCE). Synchronous copies make this problem far worse.
</details>

<details><summary>3. A sync job uses `where updated_at > last_run`. Is it safe?</summary>

No. It is the same bookmark trap. The time is set before the commit, so a slow transaction can appear behind the bookmark. Use the transaction rule, or re-read an overlap of a few minutes and ignore repeats.
</details>

---

## 8. References, explained in plain language

**Recall.ai, "Postgres LISTEN/NOTIFY does not scale" (July 2025, updated April 2026).** The incident behind this lesson. They found the global lock by reading Postgres source code, then moved the tracking into their application. A later update says a Postgres commit removed the bottleneck, but others dispute that. *Read it for:* how they narrowed down a strange failure.

**DBOS, "Postgres LISTEN/NOTIFY Can Actually Scale" (2026).** The reply. They agree the lock exists, then avoid it by buffering and sending in batches. *Read it right after Recall.ai.* Both are correct: one describes a ring per write, and the other a shared ring.

**DEV Community, "LISTEN/NOTIFY performance in PostgreSQL".** Someone measured it independently, including on version 19. About 3,900 commits a second with `NOTIFY`, against 50,000 or more without. *Read it for:* the clearest account of what version 19 does and does not fix.

**Postgres mailing list, "Optimize LISTEN/NOTIFY" (Joel Jacobson).** The work behind version 19. In early tests, 1,000 idle listeners cut throughput from about 9,152 to 238 a second. *Skim it for:* how a database improvement gets argued, measured and accepted.

**Brandur Leach, "The Notifier Pattern for Applications That Use Postgres".** One connection listens for a whole program. It also covers a small race: a message sent before `LISTEN` is ready is lost. *Read it before* writing any listener.

**Oskar Dudycz, "Ordering in Postgres outbox".** Explains the bookmark trap, and the transaction number fix I tested. *If you read one article today, make it this one.* The bug is silent and very common.

**Hashnode, "Incremental sync missing rows".** Real cases of a sync job losing rows, using times and ids. *Read it for:* the same trap in a data pipeline.

**Figma, "Keeping it 100(x) with real-time data at scale".** LiveGraph pushes data changes to Figma's screens. It reads the Postgres WAL and works out which cached answers are now wrong. It does not need to know who is watching. I read excerpts and a third-party summary. *Read it for:* where this road leads at Figma's size.

**Hasura, "1 million active GraphQL subscriptions".** The strongest case for polling. Similar subscriptions are grouped, by default up to 100 per batch, and asked once a second. *Read it if* you think polling is always wasteful.

**Supabase docs: "Subscribing to Database Changes", "Benchmarks", and "Migrate to Broadcast Changes".** The official comparison of the two options in section 6. *Read the first one this week.* It is short.

**PgDog, "Scaling Postgres LISTEN/NOTIFY".** A proxy that listens once and shares the news with thousands of clients. Messages can still be lost if its connection drops. *Read it for:* the receptionist idea, built as a product.

**Talk: Jimmy Angelakos, "LISTEN carefully: how NOTIFY can trip up your database" (FOSDEM PGDay 2026, lightning talk).** A real incident where a single trigger slowed a database badly, plus a safe pattern. I read only the abstract, and I did not find a recording.

**Hacker News thread on the Recall.ai post (291 comments).** In the excerpts I saw, one engineer describes polling that slows down when there is no work. Another says `NOTIFY` is fine at low to moderate load. I could not open the full thread. I found no matching Reddit or Stack Overflow threads.

**Your pasted video: LeetCode system design mock interview.** Full summary in [Day 74](074-leetcode-online-judge-end-to-end.md). Two links to today:
- For the live leaderboard, they first suggest polling the database every 5 to 10 seconds, then a cache. A strong follow-up: "One worker computes the leaderboard and rings a bell. 100,000 people read one cached copy, not the database."
- Their users wait for a verdict after submitting. A good follow-up: "I push the message 'submission 88 is done', and the browser fetches the result. If the message is lost, a slow poll finds it."

---

## 9. One-line takeaway

Write the change where it can always be re-read, ring one shared bell for many changes, and never move your bookmark past a transaction that is still open.

---

## Sources

- Recall.ai: https://www.recall.ai/blog/postgres-listen-notify-does-not-scale
- Simon Willison's note on it: https://simonwillison.net/2025/Jul/11/postgres-listen-notify/
- David Gu on the writer count: https://x.com/davidgu/status/1942975978868990115
- DBOS: https://dbos.dev/blog/postgres-listen-notify-scalability
- DEV Community measurements: https://dev.to/desty2k/listennotify-performance-in-postgresql-3a82
- Optimize LISTEN/NOTIFY patch: https://commitfest.postgresql.org/patch/6078/
- Postgres 19 release note, quoted in a thread: https://www.postgresql.org/message-id/amop9PA1KhlY0S0z%40momjian.us
- Joel Jacobson's early benchmarks: https://www.postgresql.org/message-id/6899c044-4a82-49be-8117-e6f669765f7e@app.fastmail.com
- Postgres NOTIFY docs: https://www.postgresql.org/docs/current/sql-notify.html
- Notifier pattern: https://brandur.org/notifier
- Outbox ordering: https://event-driven.io/en/ordering_in_postgres_outbox/
- Incremental sync missing rows: https://hashnode.com/posts/incremental-sync-missing-rows-watermark/6b14e8f51d36004fccc54058
- Figma LiveGraph at scale: https://www.figma.com/blog/livegraph-real-time-data-at-scale/
- Third-party summary of LiveGraph: https://sysdesign-wiki.pages.dev/systems/livegraph/
- Hasura: https://hasura.io/blog/1-million-active-graphql-subscriptions
- Supabase, database changes: https://supabase.com/docs/guides/realtime/subscribing-to-database-changes
- Supabase, Realtime benchmarks: https://supabase.com/docs/guides/realtime/benchmarks
- Supabase, migrate to Broadcast: https://supabase.com/docs/guides/realtime/migrate-from-postgres-changes
- Supabase, Broadcast from Database: https://supabase.com/blog/realtime-broadcast-from-database
- PgDog: https://pgdog.dev/blog/scaling-postgres-listen-notify
- FOSDEM PGDay talk: https://www.postgresql.eu/events/fosdem2026/sessions/session/7408-listen-carefully-how-notify-can-trip-up-your-database-lt-version/
- Hacker News: https://news.ycombinator.com/item?id=44490510
