# Day 102: How do you undo a mistake that every replica copied in 40 milliseconds? The night GitLab reached for its backups and found none that worked

**Date:** 2026-12-23
**Difficulty:** Advanced (builds on WAL Day 17, regional failover Day 72, erasure Day 90, failover Day 101)
**Topic:** Backups, point-in-time recovery, and restore drills. How to go back to the second before the accident, for one customer, without hurting the others.
**Stack relevance:** Rare.lab keeps rows in Supabase Postgres and scene bytes in R2. Those are two backup stories, not one. Section 6 covers both.
**Lab:** I deleted a customer on a real Postgres 16 server today and brought them back. Script: [labs/102-restore-lab.sh](labs/102-restore-lab.sh).

**How to read the claims:**
- **LAB** = I ran it today, twice. Numbers are from the first run. The second was close.
- **SOURCE** = stated in search excerpts of the linked page. I could not open the full pages, because this environment blocks those sites.
- **MEMORY** = standard knowledge I did not re-check today.
- **INFERENCE** = my own reasoning.

---

## 0. Where this picks up

Day 101 was about a server dying. A replica saves you there. Today nothing dies. The database is healthy, and it faithfully does the wrong thing: a `DELETE` with a bad filter, a buggy migration, a script pointed at production.

Five words you need:
- **Replica:** a live copy. It follows every change, including the bad ones.
- **Base backup:** a full copy of the database files at one moment.
- **WAL (write-ahead log):** the ordered diary of every change (Day 17).
- **Point-in-time recovery (PITR):** load a base backup, then replay the diary and stop at a chosen second.
- **RPO and RTO:** how much data you may lose, and how long you may be down.

---

## 1. The company and the breaking number

**GitLab, 31 January 2017. About 6 hours of database changes lost, and over 18 hours to restore.** (SOURCE)

What happened:
1. Load on the database made the replica fall behind until replication failed (SOURCE).
2. An engineer worked late to rebuild the replica. That meant emptying its data folder first.
3. They were on the wrong server. They emptied the **primary's** data folder (SOURCE).
4. The team went for the daily `pg_dump` backups. The backups were not there (SOURCE).

Why each safety net had a hole:

| Safety net | What was wrong |
|---|---|
| Replica | Already broken. Rebuilding it was the task that caused the accident (SOURCE) |
| Daily `pg_dump` to S3 | Ran version 9.2 tools against a 9.6 database, and failed (SOURCE) |
| The alert for that failure | Emails were rejected, because they lacked DMARC sender authentication (SOURCE) |
| Azure disk snapshots | Never enabled for the database servers (SOURCE) |
| LVM disk snapshot | A copy about 6 hours old existed. This is what saved them (SOURCE) |

The loss covered changes from 17:20 to 00:00 UTC: roughly 5,000 projects, 5,000 comments and 700 new accounts (SOURCE). GitLab.com was then restored from a staging copy on slower machines (SOURCE), which helps explain the 18 hours.

**The lesson in the number:** nobody chose "6 hours of loss" or "18 hours down". Those were GitLab's true RPO and RTO all along. They found out by needing them.

---

## 2. Why the naive design dies, shown on a real database

**The demo design:** one primary, one replica, and a nightly `pg_dump | gzip > backup.sql.gz`.

Analogy: the replica is a mirror. Spill coffee on your shirt and the mirror shows the stain too. A backup is a photograph from yesterday. The nightly script is a camera nobody checked for film.

I built a table with 1,000,000 rows for 100 customers ("tenants"), took a base backup, archived the log, did more work, and deleted tenant 42.

### Failure 1: the backup job that lies (LAB)

I pointed the nightly job at a database it could not reach.

- Exit code that cron sees: **0, success**.
- File produced: **20 bytes**. A valid gzip file with nothing in it.
- Why: in a shell pipe, the exit code comes from the last command. `gzip` happily compressed nothing.
- With `set -o pipefail` added, the same job returned 1.

One missing line separates "backed up nightly" from "never backed up".

### Failure 2: the replica copies the mistake (LAB)

- Tenant 42 had 10,050 rows. I deleted them on the primary.
- The replica had lost them too within **39 ms**, including my polling time.
- No human reacts in 39 ms. For this kind of damage, a replica is not a second chance.

### Failure 3: a full rollback punishes everyone else (LAB)

- After the deletion, other customers wrote 3,000 new rows.
- The restored copy, stopped just before the deletion, had tenant 42 back and **0** of those 3,000 rows.
- Making that copy the new production would save one customer by erasing work from others.

### What worked (LAB)

| Step | Result |
|---|---|
| Restore the base backup and replay the log to just before the delete, on a **side** server | 4.8 seconds |
| Log replayed | about 1 GB in 4.1 seconds |
| Copy only tenant 42 back to production | 120 ms |
| Tenant 42 after repair | 10,050 rows, fingerprint identical to before |
| Other customers' 3,000 new rows | All kept |

### Failure 4: one missing page (LAB)

- I repeated the restore with **1 of 63** log files removed.
- Result: `FATAL: recovery ended before configured recovery target was reached`. No usable server.
- A log is a chain. Losing one early link makes every later link useless, even though those files are perfect.
- This failed loudly because I had asked for a specific time. If you ask only for "the latest state", Postgres can stop at the gap and open as if all is well (MEMORY).

**Limits of the lab:** small data, warm local disk, and I knew the exact second of the accident. In real life, finding that second is often the slowest part.

---

## 3. The architecture, top to bottom

```
Clients
  |  Job: offer undo. Keep local drafts.
  |  Analogy: a pencil with an eraser.
  v
Edge / CDN
  |  Job: keep serving published content during a restore.
  |  Analogy: the shop window stays lit while staff sort the stockroom.
  v
Load balancer -> stateless app tier
  |  Job: soft delete. Mark as deleted, hide it, erase for real later.
  |  Refuse mass deletes above a limit. Can drop to read-only.
  |  Analogy: a bin you can reach into until collection day.
  v
Postgres primary ----> replicas
  |                     Job: survive a dead server. NOT undo.
  |                     Analogy: a mirror.
  |
  |-- (a) base backup, daily or weekly ---\
  |-- (b) log files, continuously ---------\
  v                                         v
Backup store: different account, different credentials, delete-locked
  |  Job: hold copies that production's own keys cannot destroy.
  |  Analogy: a bank vault, not a drawer in the same house.
  v
Restore tester (runs every day, by itself)
  |  Job: rebuild a database from the vault, run checks, time it, report.
  |  Analogy: a fire drill with a stopwatch.
  v
Side server, only during an incident
     Job: hold the past next to the present, so you copy back only what was lost.
     Analogy: photocopy one page from the archive. Do not swap the whole book.
```

**Three layers, three kinds of mistake:**
1. **Soft delete** handles "I clicked delete by accident". Seconds to undo.
2. **PITR** handles "our code damaged data today". Minutes to hours.
3. **Old, locked copies** handle "this has been wrong for weeks" and "someone stole our keys".

Google's SRE book describes the same idea as layers of defence, with soft deletion first (SOURCE).

**The size of the problem at three tiers (INFERENCE, simple division).** Assume the copy moves at 100 MB per second:

| Data | Copy time | What breaks next |
|---|---|---|
| 1 GB (about 1,000 users) | 10 seconds | Nothing technical. The risk is that no backup exists |
| 100 GB (about 100,000 users) | 17 minutes, plus log replay | Nightly `pg_dump` gets slow, and up to 24 hours of loss is no longer acceptable |
| 10 TB (10 million+ users) | 28 hours | Restoring from a copy takes too long. You need disk snapshots, shards restored in parallel, or a delayed replica |

Backup time is a cost you see each night. Restore time grows just as fast, and nobody sees it.

---

## 4. The transferable mechanisms

**1. Snapshot plus log equals any moment.**
- Keep an occasional full copy and every change since. Replay to the second you want.
- The same primitive powers event sourcing (Day 59) and Raft snapshots (Day 11).
- Frequent snapshots cost storage and make restores faster, since there is less log to replay.

**2. Acknowledge only after it is safe.**
- Postgres hands each finished log file to an archive command. An exit code of zero means "stored". Anything else makes Postgres keep the file and try again (SOURCE).
- So the command must never say yes early. The documentation also says it should refuse to overwrite existing files (SOURCE).
- Flip side: if archiving keeps failing, the files pile up on the primary's disk until it fills. Alert on archive age.

**3. Separate blast radius.**
- If one credential can delete both production and the backups, you have one copy, not two.
- Use a different account, write-only keys, and a retention lock.
- Test sentence: "If my laptop were stolen and unlocked, could it erase the last backup?"

**4. Delay destruction.**
- Turn "delete" into "schedule for deletion". A mistake becomes a cancelled appointment.
- Atlassian learned this in April 2022. A script was given site IDs where app IDs were expected, and the API accepted both. It deleted 883 sites belonging to 775 customers in 23 minutes (SOURCE). Atlassian later planned a 14 day suspended state before real deletion (SOURCE).

**5. Restore at the size of the damage.**
- Atlassian had good backups. No customer lost more than five minutes of data (SOURCE). Yet some waited up to **14 days**.
- Why: each data store mixed many customers, so staff had to extract individual pieces by hand (SOURCE). That is Failure 3 from the lab, at 775 customers.
- Fix: put `tenant_id` on every table, and build the "restore one tenant" tool before you need it.

**6. Test the output, not the job.**
- "The backup job succeeded" is a claim. "I restored it, and the newest row is 4 minutes old" is proof.
- GitLab now tests database restores daily in an automated pipeline (SOURCE).

---

## 5. The trade-offs, and the loop behind the failure

### Consistency or availability during a restore, per data type

| Data | While the restore runs | Why |
|---|---|---|
| Payments, permissions | Stop writes (consistency) | New writes on top of damaged data make repair harder |
| Other customers' projects | Keep running (availability) | They were not harmed. Repair on the side |
| Published, public content | Serve cached copies (availability) | Old is better than blank |
| View counts | Accept the loss | Repair costs more than the data is worth |

**This design's choice:** keep production available and repair on a side server. Freeze only the damaged part. The cost is a second database for a few hours, and careful merging.

### Cost against RPO and RTO

| Method | Typical loss | Typical restore | Cost |
|---|---|---|---|
| Nightly dump | Up to 24 hours | Slow, rebuilds every index | Lowest |
| Base backup plus continuous log | Minutes. Supabase states 2 minutes worst case (SOURCE) | Copy time plus replay | Moderate |
| Replica kept 1 hour behind on purpose | Close to zero, if you notice within the hour | Fast, data is already loaded | A whole extra server |

One more tension: long retention helps recovery and fights **the right to be forgotten**. Day 90 covers the usual answer, which is a stated retention limit and re-applying deletions after a restore.

### The systems-thinking lens: silence looks like health

This is not a load spiral. It is a loop of decaying knowledge:

```
backup job breaks quietly
   -> no alert arrives (the alert path is broken too)
   -> no alert is read as "all fine"
   -> nobody tries a restore, because all is fine
   -> data grows, tools change versions, the gap widens
   -> first real test happens during the disaster
```

Adding more backups does not break it. GitLab had several methods, and none was being tested by a real restore.

**What breaks the loop:**
- **Alert on absence.** Page someone when "restore verified" has *not* arrived for 26 hours. Then a dead job and a dead mail server both make noise.
- **Automatic daily restores.** Failure is found in one day instead of on the worst day.
- **Record restore time as a trend.** A line creeping from 20 to 90 minutes is a warning you can act on.
- **Slow the operator down.** Show the server name in red, require typing it, and pair up on destructive commands. Tired people under pressure are part of the system.

**The senior question:** not "do we have backups?" but **"when did we last restore, how long did it take, and how old was the newest row?"**

---

## 6. Map to Rare.lab's stack

I know your stack from your prompt, not from inspecting it. Check each point against the real setup.

**What already helps you:**
- **Scenes on R2 are immutable and named by content.** Nothing overwrites an old version, so rolling back is just pointing the manifest at an older hash. No restore is needed.
- A restored file can be verified: hash it, and compare with its name.
- The runtime's shared WebGL context plays no part in recovery. What matters is that embeds read only R2 and the edge.

**Where the next ceiling is: Postgres and R2 are restored separately.**
- Supabase database backups do **not** include Storage files, only their metadata (SOURCE). Your R2 bucket is outside them too, since it is another provider (INFERENCE).
- So a restore can leave two mismatches:
  - A row points to a hash that cleanup has deleted. That is a **broken scene**.
  - A hash exists with no row. That is harmless clutter.
- **The rule that prevents broken scenes:** never delete an R2 object until it has been unreferenced for longer than your PITR window, plus a margin. With 7 days of PITR, wait 14.

**Four Supabase and R2 facts to know before the bad day (SOURCE):**
1. Paid projects get daily backups. Pro can reach the last 7 days. PITR brings the worst case loss to two minutes.
2. An in-place restore replaces current data. Supabase advises restoring to a new project if you want to keep it.
3. A restored copy brings `pg_cron` and `pg_net` with it, and **those jobs start as soon as the restore finishes**. A test restore could send real webhooks or emails.
4. Deleting a Supabase project removes its backups as well. Keep one copy elsewhere.

R2 offers **bucket locks**, which block deleting and overwriting for a set period, on a bucket or a prefix (SOURCE). They suit immutable scenes perfectly. Do not lock the mutable manifest, or publishing will fail. Cloudflare's compatibility table appears to mark S3-style versioning as unsupported, so do not assume you can recover an overwritten manifest. Write each manifest version under a new name.

**What I would do, in order:**
1. **This week, restore to a new project and time it.** Disable cron and outbound jobs first if you can. Write down the minutes and the age of the newest row.
2. **Run one integrity query after it:** does every scene hash in Postgres exist in R2?
3. **Add a nightly `pg_dump` to a bucket in a separate account**, with `pipefail`, a minimum size check, and a bucket lock.
4. **Add `deleted_at`** to projects and scenes, and hide deleted rows with RLS. Give users a 30 day bin.
5. **Write the "restore one workspace" script now,** while calm. Run it as an admin role, because RLS can silently hide rows from an export. Compare row counts.

---

## 7. Check yourself

<details><summary>1. A teammate says: "We have three replicas in three zones, so we are backed up." What do you say?</summary>

They are protected from losing servers, not from bad writes. In the lab, a delete reached the replica within 39 ms. Three replicas give you three copies of the mistake.
</details>

<details><summary>2. A bad migration ran at 14:00. You notice at 16:00. Why not just restore production to 13:59?</summary>

You would erase two hours of good work from every customer. Restore to a side server, extract the damaged rows, and merge them back. A full rollback makes sense only when nearly everything is damaged, or when little good data was written since.
</details>

<details><summary>3. You take weekly base backups and archive every log file. On day 6, you find one log file from day 2 is missing. What can you restore?</summary>

Any moment from the base backup up to the gap on day 2. Nothing after it. Take a new base backup immediately, because that starts a fresh chain. This is why more frequent base backups also reduce risk, not only restore time.
</details>

---

## 8. References, explained in plain language

**GitLab, "Postmortem of database outage of January 31" (2017).** The main source. It tells the story hour by hour and is honest about a chain of small gaps: the wrong server, the wrong tool version, the emails that bounced. *Read it for:* how small holes line up.

**InfoQ, "GitLab.com Postmortem Digs into Root Causes".** A shorter retelling, and where I confirmed the DMARC email detail. *Read it for:* a five minute version.

**The Register, "GitLab.com luckily found lost data on a staging server" (2017).** The headline is the point. The recovery came from a staging copy, not from the backup plan. *Read it for:* what luck looks like in an incident report.

**Atlassian, "Post-incident review on the April 2022 outage".** The best companion to GitLab, because the lesson is opposite. GitLab's backups did not work. Atlassian's did, and recovery still took up to two weeks, because pulling single customers out of shared stores was manual work. *Read it for:* why recovery point and recovery time are separate promises.

**Google SRE book, Chapter 26, "Data Integrity: What You Read Is What You Wrote".** Free online. It argues that users do not care about backups, they care about restores, and that replication is not recoverability. It includes a Google Music case where a faulty deletion pipeline removed audio files and data had to come back from tapes. I saw conflicting recovery figures for that case in secondary sources, so I am not quoting any. *Read it for:* the layered defence model.

**PostgreSQL docs, "Continuous Archiving and Point-in-Time Recovery".** The manual for what the lab does. Two rules matter most: you need an unbroken run of log files from the start of the backup, and the archive command must report success only when the file is truly stored. *Read it for:* exact settings, next to the lab script.

**Supabase docs on backups, restoring to a new project, and deleting a project.** These define what you are really buying: daily copies or PITR, no Storage files, and backups that vanish with the project. *Read it for:* the exclusions, which matter more than the features.

**Cloudflare, "R2 bucket locks".** Explains rules that stop deletes and overwrites for a period. Locks win over automatic expiry rules, and the longest matching rule applies. *Read it for:* how to protect immutable scenes with one setting.

**GitLab handbook, disaster recovery and backup policies.** What the same company does now: published recovery targets, practice days, and automated restore tests. *Read it for:* what good looks like after learning the hard way.

**Your pasted video: LeetCode system design mock interview.** Full summary in [Day 74](074-leetcode-online-judge-end-to-end.md). Around 10:40 the candidate suggests backups of submissions for two to five years, and the interviewer parks it as out of scope. Here is a strong way to answer if it comes up: "Replicas handle server loss. For bad writes, I keep a daily base backup and a continuous log in a separate account, so I can recover to within minutes. We restore automatically every day, and I would tell you our measured restore time."

**To watch.** GitLab livestreamed the recovery on YouTube. I could not confirm a working link, so I am not giving you a guessed one. Search YouTube for "GitLab 2017 database outage". For a talk with slides, see Connor Shea's deck linked below, on how GitLab communicated with users during the incident.

---

## 9. One-line takeaway

A replica protects you from losing a machine, a backup protects you from your own mistakes, and only a timed restore proves the backup exists.

---

## Sources

- GitLab, postmortem: https://about.gitlab.com/blog/postmortem-of-database-outage-of-january-31/
- GitLab, first incident report: https://about.gitlab.com/blog/gitlab-dot-com-database-incident
- InfoQ on the postmortem: https://www.infoq.com/news/2017/02/gitlab-outage-postmortem/
- The Register, staging server: https://www.theregister.com/software/2017/02/02/gitlabcom-luckily-found-lost-data-on-a-staging-server/931441
- Slides, Connor Shea: https://speakerdeck.com/connorshea/transparently-deleting-and-restoring-a-production-database-at-gitlab
- GitLab handbook, backups: https://handbook.gitlab.com/handbook/engineering/gitlab-com/policies/backup/
- GitLab handbook, disaster recovery: https://handbook.gitlab.com/handbook/engineering/gitlab-com/policies/disaster-recovery/
- Atlassian, post-incident review: https://www.atlassian.com/blog/how-we-build/post-incident-review-april-2022-outage
- Atlassian, August 2022 update: https://www.atlassian.com/blog/announcements/pir-update-august2022
- Google SRE book, Chapter 26: https://sre.google/sre-book/data-integrity/
- PostgreSQL 16, continuous archiving: https://www.postgresql.org/docs/16/continuous-archiving.html
- Supabase, database backups: https://supabase.com/docs/guides/platform/backups
- Supabase, restore to a new project: https://supabase.com/docs/guides/platform/clone-project
- Supabase, deleting your project: https://supabase.com/docs/guides/platform/delete-project
- Cloudflare, R2 bucket locks: https://developers.cloudflare.com/r2/buckets/bucket-locks/
- Cloudflare, R2 S3 compatibility: https://developers.cloudflare.com/r2/api/s3/api/
