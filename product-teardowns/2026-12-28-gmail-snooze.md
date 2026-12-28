# Gmail Snooze: make an email disappear now and come back exactly when you can deal with it

Date: 2026-12-28
Product: Gmail
Feature: Snooze (pick an email, choose a future time, it leaves the inbox and reappears at the top at that time)

Not Smart Compose (06-21), not Spam filtering (07-10), not Priority Inbox (07-24), not Conversation threading (08-10), not Smart Reply (09-07), not Gmail Search (10-03), and above all not Undo Send (08-15). Undo Send and Snooze look like cousins, because both park an action in the future and let a timer finish it. They are opposites in the one way that matters for the engineer. Undo Send holds a message for at most 30 seconds, so the set of waiting messages is tiny and self-draining, and the whole thing fits in memory. Snooze can push a message to tomorrow, to next week, to "someday." The waiting set never drains on its own and grows without a ceiling. That one difference flips the entire scale story, and that flip is what this teardown is about.

---

## 1. The user

Meet Meera, a 34 year old operations lead at a logistics startup in Pune. It is 8:52am on a Wednesday. She is on the Purple Line metro, standing, one hand on a pole, the other on her phone, nine minutes from her stop. She opens Gmail during the commute the way most people do, to clear the overnight pile before the day starts.

Eleven new emails. Most are fast: archive the newsletter, star the one from her manager, reply "on it" to the warehouse lead. Then she hits the one that is not fast. The finance team has sent a vendor contract and wants her sign-off. She cannot read a four page contract standing on a moving train with her stop coming up. But she also cannot leave it sitting in the inbox, because by 11am it will be buried under thirty more emails and she will forget it existed until finance pings her at 4pm asking why it is not signed.

She needs this specific email to come back to her this afternoon, at her desk, when she has twenty quiet minutes. Not now. Not lost. Then.

---

## 2. The real problem

Said the way she would say it to a friend: "My inbox has exactly two states for an email. It is either in my face, or it is gone and forgotten. There is no 'not now, but remind me.' So I keep things in my face that I cannot act on yet, just so I do not forget them, and then my inbox is a wall of stuff I am ignoring, and the two emails I actually need to see today are drowning in it."

That is the pain. The inbox is both the list of new mail and, by accident, the only to-do list most people have. Those two jobs fight. As a to-do list it wants to show you a thing at the moment you can do it. As a mail list it shows you a thing at the moment it arrived. Those are almost never the same moment. The vendor contract arrived at 6am. Meera can act on it at 3pm. The inbox has no way to express that nine hour gap, so she is stuck either staring at it all day or trusting her memory, and human memory is exactly the thing that fails under a pile of thirty emails.

The old workarounds were all bad. Mark it unread and hope the bold text nags you (it stops nagging the moment newer bold text arrives). Email it to yourself later (now you have two copies and a manual chore). Star it (the star list becomes its own junk drawer of forty things). Leave the tab open on your laptop (gone the moment the laptop sleeps). None of these move the email in time. They just decorate it where it already sits.

---

## 3. The feature in one sentence

Snooze lets you pick an email, choose a future moment, and have it vanish from the inbox now and return to the top of the inbox at that moment, as if it had just arrived.

---

## 4. Jobs to be done

What is Meera really hiring Snooze to do?

- "Get this out of my sight right now so I can see the two emails that actually matter today." (Declutter the present.)
- "Guarantee I will see it again at a time I can act, without me having to remember." (Outsource memory to the inbox.)
- "Bring it back looking new, at the top, bold, so it gets the same attention a fresh email would, not buried where it was." (Resurface, do not just un-hide.)
- "Let me do this in one second with my thumb on a moving train, not set up a reminder app." (Near zero effort, inside the tool I already live in.)

The deep job is the third one. Snooze is not "hide." Hide would be easy. Snooze is "hide now and re-deliver later," and the re-delivery is the whole product. An email that comes back at the bottom of a 400 email inbox has not come back at all.

---

## 5. How it works for the user

Meera long-presses the vendor contract email (on the web she would hover over the row, and a little clock icon appears among the archive and delete buttons). A menu of times opens:

- Later today
- Tomorrow
- This weekend
- Next week
- Pick date and time

She taps "Later today." The email slides out of the inbox with a small animation and a toast says "Snoozed until 1:00 PM." Her inbox is now nine emails lighter. She gets off at her stop.

At 1:00pm, at her desk, the contract is sitting at the very top of her inbox, bold, looking exactly like a brand new email, with a small "Snoozed" marker and the time it came back. She reads it, signs it, replies. Done. She never wrote it on a list. She never set a reminder. The inbox remembered for her, and it remembered at the right minute.

If she had wanted to check on it before then, it was never truly gone. It sat in a "Snoozed" folder in the sidebar the whole time, searchable with `is:snoozed`. Snooze hides from the inbox, it does not delete.

This is the shape the feature has carried since it was born. Snooze did not start in Gmail. It started in Inbox by Gmail, Google's experimental mail app launched in 2014, which was built from day one around the idea of "the right email at the right time." In February 2016 Inbox added the "Later this week" and "This weekend" presets on top of the original "Later today," "Tomorrow," "Next week," and "Someday," and even let you define which days counted as your weekend, so people whose weekend fell midweek were served too (confirmed, Google blog and VentureBeat and 9to5Google, Feb 26 2016). Inbox also let you snooze to a place, not just a time, so an email about buying milk could resurface when your phone noticed you had reached the grocery store (confirmed, Engadget and SlashGear coverage of Inbox). When Google shipped the big new Gmail web redesign on April 25 2018, Snooze came across from Inbox and landed on the web client for the first time, alongside Confidential Mode, offline mode, and Nudges (confirmed, TechCrunch and 9to5Google, Apr 25 2018); the mobile Gmail apps had received it slightly earlier (Irish Times). The idea itself was popularized earlier still by the Mailbox app in 2013 and by Boomerang before that (PCWorld). So the "snooze button" Meera tapped is a decade old idea that Google absorbed, simplified to a few presets, and shipped to well over a billion mailboxes.

---

## 6. The actual flow, step by step

On the phone, tap by tap:

1. Meera opens Gmail. The app syncs the inbox list. The vendor contract is row three.
2. She long-presses row three. A context menu appears. One option is a clock labeled "Snooze."
3. She taps Snooze. A sheet slides up with the presets and a "Pick date and time" row at the bottom.
4. She taps "Later today." The app resolves that preset to a concrete wall-clock time, 1:00pm in her timezone (Asia/Kolkata), and shows it for a second.
5. The row animates out of the inbox list. A toast reads "Snoozed until 1:00 PM" with an "Undo."
6. Behind the scenes the message's state changes. It is no longer labeled Inbox. It is now labeled Snoozed, and a "wake me at" time is attached to it. (Nothing is copied. The one stored message simply changed which folder it belongs to and gained a future timestamp. This is the same no-copy move Undo Send used: a status flip, not a duplicate.)
7. Meera closes the app and gets off the train. Her phone is now irrelevant. The waiting is owned by Google's servers, not by her device, which is the whole point: the laptop can sleep, the phone can die, and 1:00pm still happens.
8. At 1:00pm server-side, a scheduler notices this message is due. It flips the label back: Snoozed off, Inbox on, and marks it to sort to the top as if newly arrived.
9. The next time any of Meera's devices sync (and if she has the app open, a push wakes it immediately), the contract appears at the top of the inbox, bold, with a "Snoozed" tag. She deals with it.

The two load-bearing moments are step 6 (write the future intent durably, detach it from the device) and step 8 (fire exactly once, at the right minute, by flipping a label, not by rebuilding anything). Everything hard about Snooze lives in making step 8 reliable for billions of pending wakes.

---

## 7. Under the hood, like the engineer

Gmail has never published how Snooze is implemented internally, so everything in this section that is not about the visible behavior is labeled inference. The behavior is confirmed; the machinery is the well understood "how this class of problem is solved" version, and I will flag which is which.

### The one honest sentence about what Snooze is

Snooze is a durable, per mailbox, future dated job that, when its time comes, atomically moves one message from the Snoozed folder back to the Inbox and bumps it to the top, firing exactly once. That is it. Strip away the pretty animation and Snooze is a scheduled label swap.

Two confirmed structural facts shrink the problem before any cleverness. First, Snooze adds no copy of the email. The message already exists in your mailbox store; snoozing changes its labels (Inbox to Snoozed) and attaches a wake time (this mirrors Undo Send 08-15, which also added no copy and only flipped a status). Second, the whole thing is server-side. The device that snoozed is not involved in the waiting, which is why it survives a dead phone.

### The thing that must be stored

[INFERENCE, standard pattern] For each snoozed message you need a small record, call it a wake job:

```
{ mailbox_id, message_id, wake_at (absolute instant),
  prior_labels (so you know what to restore), state (pending | fired) }
```

Meera's job is `{meera@, msg_8841, 2026-12-28T13:00:00+05:30 -> 07:30:00Z, [Inbox], pending}`. Note the timezone. "Later today" and "Tomorrow morning" are wall-clock local concepts, so the preset is resolved to an absolute UTC instant at snooze time and stored as an instant, not as "1pm" (storing the words "1pm" would be a bug the first time the user crosses a timezone or a daylight-saving boundary between snoozing and waking).

### The data structure for "who is due next"

This is the heart. You have, at planetary scale, hundreds of millions of pending wake jobs, and every second you must answer one question cheaply: which jobs are due now? You never want to scan all of them. You want the earliest ones to be O(1) to find.

The textbook structure for "give me the minimum by time" is a min-heap (a binary heap keyed on `wake_at`): insert is O(log n), and "peek the earliest" is O(1). A min-heap is exactly right for a single machine holding a modest set, and it is what an in-process scheduler reaches for first. But a raw heap has two problems at Gmail scale: it is in-memory (a crash loses every pending wake, which for Snooze is unacceptable, a lost wake means Meera's contract never comes back and she misses a deadline), and it does not shard across thousands of machines.

So the real structure [INFERENCE] is a durable, time-sorted index. In a store like Bigtable or Spanner or any SQL database, you keep a secondary index on `wake_at`, and "what is due" becomes a cheap range read: everything with `wake_at <= now`, in time order, limited to a batch. A B-tree or LSM index gives you the same "earliest first, in order" that a heap gives, but it is on disk, it survives crashes, and it shards. You also keep a second index on `mailbox_id`, because the "Snoozed" folder in the sidebar is its own query ("show me all of this user's snoozed items"), and that one is answered by mailbox, not by time. Two indexes over the same rows, two different questions: time for the scheduler, mailbox for the folder view. This is the same "one more index buys you a different question in O(1)" move the ledger keeps finding (Gmail threading 08-10 kept a Message-ID index; Amazon reviews 10-24 kept a per-product summary).

### Why not just a timing wheel (the Undo Send contrast)

Undo Send (08-15) used, in effect, a timing wheel: a fixed set of buckets, one per future tick, you drop a job in the bucket for its fire time and a clock hand sweeps the buckets. Timing wheels (the hashed timing wheel of Varghese and Lauck, and the version Kafka uses for its request purgatory) are beautiful for short, bounded horizons: O(1) insert, O(1) expiry, no per-job comparison. They work because the horizon is small (Undo Send: at most 30 seconds, so at most 30 one-second buckets, and the set self-drains in 30 seconds).

Snooze breaks the timing wheel's one assumption. Its horizon is unbounded. "Someday" could be months out. You cannot pre-allocate a bucket for every second between now and six months from now, and you cannot keep months of jobs in memory. This is the flip promised at the top: because the horizon is unbounded and the waiting set never self-drains, a pure timing wheel does not fit.

The honest answer [INFERENCE] is a two tier design, and it is a lovely pattern worth stealing:

- A cold tier: the durable time-sorted store above, holding every pending job no matter how far out. This is the system of record. Months of "someday" jobs live here cheaply, untouched, because nobody reads a row until it is nearly due.
- A hot tier: a short-horizon timing wheel (or a simple in-memory sorted list) that holds only jobs due in, say, the next few minutes. A loader process does a periodic range read against the cold store ("give me everything due in the next minute") and feeds those jobs into the hot wheel, which then fires them precisely to the second.

So the far future is a cheap disk index you barely touch, and the near future is a fast in-memory wheel that does the precise firing. Cold store for the horizon, hot wheel for the precision. You get the durability and unbounded horizon of the database and the O(1) precise expiry of the wheel, and you never hold more than a few minutes of jobs in memory at once.

### The fire action must be idempotent and cheap

When 1:00pm arrives, firing Meera's job means: set labels Snoozed to Inbox, mark it to sort to top, done. This has to be exactly once. If the worker that fires it crashes after moving the label but before marking the job done, a retry must not move it twice or double-bump it. The fix is the same idempotency discipline the ledger has used since Stripe idempotency keys (06-20) and Undo Send's "mark handed off before acting" (08-15): mark the job `fired` atomically as part of the same transaction that flips the label, keyed by the job id, so a replay sees `fired` and does nothing. The fire itself is deliberately trivial, a label swap, not a recompute, so waking a million messages at once is a million cheap flag flips, not a million expensive rebuilds.

### Matching and ranking, the Snooze version

Snooze is not a search feature, so there is no inverted index and no candidate-fetch-then-rank over millions. But the matching/ranking split still shows up, just moved in time. The "matching" half is the cold-store range read: "which jobs are due in the next minute" pulls a handful of candidates out of hundreds of millions, by a keyed time index, not a scan. The "ranking" half is trivial because the answer is total: due jobs fire in time order, there is nothing to score. The lesson the ledger keeps teaching holds here too: turn "find the few that matter right now" into a keyed lookup against a precomputed index, never a sweep.

### The scale story at three tiers

What grows here is not a catalog. It is the number of pending wake jobs and, more dangerously, how many of them fire in the same instant.

Tier 1, about 1,000 snoozed items (one small team's internal tool): a single table with a `wake_at` column and a cron job that runs every minute: `SELECT ... WHERE wake_at <= now() AND state = 'pending'`, fire each, mark fired. No heap, no wheel, no sharding. Building anything fancier here is over-engineering. Ship the cron.

Tier 2, about 100,000 pending items, viewed and fired constantly (a mid-size company): the once-a-minute full scan starts to hurt and the "due" query must ride an index on `wake_at`, so it reads only the due rows, not the table. You also stop trusting a single worker: if it is down for three minutes, three minutes of wakes are late, so you make the loader catch up (fire everything with `wake_at <= now`, even if now is a bit past due) and you make firing idempotent so a restarted worker does not double-fire the batch it half-finished. This is the tier where "compute on read" dies and "indexed due-query plus idempotent fire" is born.

Tier 3, Gmail reality, well over a billion mailboxes and, plausibly, hundreds of millions of pending snoozes at any moment: four walls appear.

- Wall 1, no single machine holds the jobs. Survive by sharding by `mailbox_id`, the same shard-by-tenant key the ledger uses everywhere (Notion by workspace 06-25, Gmail by mailbox for threading 08-10 and search 10-03, Stripe by account 09-01). A user's snoozes live on the user's shard, each shard runs its own cold-store slice plus hot wheel plus worker, and no wake ever needs cross-shard coordination because a snooze lives entirely inside one mailbox. Snooze is embarrassingly parallel the moment you shard by user.
- Wall 2, the thundering herd at round times. This is the real wall, and it is specific to Snooze. Presets do not resolve to random instants. "Tomorrow" on Gmail commonly resolves to the next morning at a fixed hour (widely reported as 8:00am; treat the exact default as third-party, not official Google documentation). So every single person who taps "Tomorrow" today is scheduling a wake for 8:00am tomorrow, to the second. Millions of jobs pile onto one instant. At 8:00:00am a naive system tries to fire millions of label swaps in the same second and falls over. This is the classic simultaneous-timer-expiry herd (seen in cron shorthand like `@daily` all firing at midnight, and documented by teams from CockroachDB to PayPal/Braintree to Wikimedia, who all reach for the same fix). The fix is jitter: each job's stored `wake_at` gets a small random offset, so "8am" becomes a spread of real instants across, say, 8:00:00 to 8:02:00, and the herd smears into a manageable curve instead of a spike. The offset must be random per job, not a single shared skew, because a shared skew just moves the spike two minutes later (this is the exact mistake those write-ups warn about). There is also a free, beautiful mitigation that falls out of the timezone handling: "8am" is local, so Meera's 8am (Asia/Kolkata) and a user's 8am in New York are different absolute instants. A global userbase snoozing to "tomorrow morning" naturally spreads its wakes across 24 rolling local-8am peaks around the globe, so the planet never has one worldwide spike, it has a traveling wave. The product decision to make presets local wall-clock times is also a load-spreading decision.
- Wall 3, reads dwarf writes and nothing can be lost. A lost snooze is a broken promise, so the cold store is replicated and the fire is transactional and idempotent. Replicas serve the "Snoozed folder" reads; the write path (snooze, fire) is the small, careful part.
- Wall 4, the horizon is unbounded but memory is not. Already solved by the two-tier cold-store-plus-hot-wheel design: months of "someday" jobs sit untouched on disk and cost almost nothing until the loader pulls them into the wheel in the final minutes. The amount of work in memory is bounded by "jobs due soon," never by "jobs that exist."

The through-line, identical to the rest of the ledger: do the expensive thinking ahead of time (write the intent durably at snooze time), keep almost everything cold and untouched, and make the live moment (the 8am fire) as cheap and as spread-out as possible. Offline-think, online-lookup, wearing a clock.

---

## 8. The retention and habit mechanic

Snooze is the rare feature whose whole job is to schedule a future visit to the app. Most features try to be useful while you are here. Snooze reaches forward in time and plants a reason to come back.

The loop: cue (an email you cannot act on now is cluttering your triage) to action (snooze it to when you can) to reward now (a cleaner inbox, the two things that matter are visible) to a second, delayed reward (at exactly the right moment the email returns to the top, and you handle it in the twenty quiet minutes you actually have). That second reward is a scheduled re-engagement. Meera did not decide to open Gmail at 1pm to check on a contract. Snooze decided it for her, in the gentlest possible way, by putting the contract back where it would catch her eye the next time she glanced at her inbox.

Which metric does it move: retention and engagement, not revenue directly (Gmail is not sold per email). It moves retention in a deeper way than a dopamine feature does. A notification loop makes you come back for a hit. Snooze makes the inbox trustworthy as a to-do list, and a trustworthy to-do list is one you cannot leave, because all your open loops now live in it. The switching cost is not the email, it is the forty pending snoozes that are your actual plan for the next two weeks. That is a quiet, strong lock-in, the same family as Undo Send's trust loop (08-15) but aimed at habit rather than safety.

A real observed example of the mechanic working: Google built the entire Inbox by Gmail product (2014 to 2019) around "the right email at the right time," with Snooze as a headline pillar and even snooze-to-a-place so an email could wait for you at the grocery store. When Inbox was retired, Google did not drop Snooze, it carried it into mainstream Gmail in the 2018 redesign. You do not graduate a feature from an experiment into the product used by well over a billion people unless it reliably changes behavior. The behavior it changes is "I process my inbox once and schedule the rest" instead of "I leave everything visible and re-read the same pile ten times a day."

There is a sharp edge, the same kind the ledger keeps finding in invisible-craft features. The promise is absolute: the email WILL come back at the stated minute. The first time a snoozed email does not come back, or comes back late and the deadline is blown, the user stops trusting Snooze, and the moment they stop trusting it they go back to leaving everything in their face, and the feature is dead for them. So the idempotent, never-lose-a-wake, fire-on-time machinery from section 7 is not plumbing behind the product. It IS the product. A Snooze that fires at 8:04 instead of 8:00 is fine. A Snooze that fires at 2pm, or never, is a broken promise, and the whole retention loop runs on that promise being kept.

---

## 9. The lesson for Rare.lab

Rare.lab compiles node graphs to shippable code and ships an embeddable runtime to many devices Rare.lab does not control. The day you add any scheduled or deferred action, and you will (publish this effect at launch time, unlock this preset on this date, expire this licensed bundle, revalidate this asset next week, run this background recompile tonight when the editor is idle), you are standing exactly where Gmail stood with Snooze. Steal the whole pattern, biased to scale and performance:

1. Split the horizon into cold and hot, do not keep long timers in memory. A near-term timing wheel (your Undo-Send-style deferred publish, seconds to minutes) belongs in memory. Anything that fires hours, days, or "someday" from now belongs in a durable time-sorted store and must not occupy a single byte of RAM until it is nearly due. A loader pulls soon-due jobs into the hot wheel. This is the difference between a runtime that can hold ten scheduled things and one that can hold ten million, and it costs you nothing for the far-future ones because untouched rows are free.

2. Make the fire a cheap atomic state flip, never a recompute. Gmail's wake is a label swap, not a rebuild. Your scheduled "activate this effect variant at launch" should flip a pointer to an already-compiled, already-staged bundle (the content-addressed immutable artifact from the Channels 12-22 and Spotify Canvas 12-23 lessons), so waking a million embedded runtimes at the drop time is a million one-word pointer swaps, not a million compiles. Do the compile cold, ahead of time; let the scheduled moment be O(1).

3. Fire exactly once, idempotently, keyed by job id, or you will double-activate. Mark the job done in the same transaction that performs the effect, so a crashed-and-retried worker sees "already fired" and stops. This is the same key discipline as Stripe idempotency (06-20); a scheduled deploy that runs twice because a worker restarted is the Rare.lab version of Meera's contract getting double-bumped.

4. Design for the round-time herd from day one, with per-job jitter. If you ever let creators schedule "launch my effect at midnight" or "unlock at 9am Monday," they will all pick the same round instant, and every embedded runtime on earth will phone home for the new bundle in the same second. Add a small random per-job offset to the stored fire time (random per job, not a shared skew, which only moves the spike), and lean on the fact that local-time schedules spread naturally across timezones into a traveling wave instead of one global spike. The CDN and origin survive the launch because the herd was smeared before it ever formed.

5. The promise is the product, so the durability is a feature, not plumbing. A scheduled activation that silently does not fire is worse than not offering scheduling at all, because the creator planned a launch around it. Replicate the cold store, make the loader catch up after an outage (fire everything overdue, do not skip it), and treat "we lost a scheduled job" as a sev-1, exactly as a missed Snooze would be for Meera.

One line: Snooze is a scheduled, idempotent label swap on an unbounded horizon, survived by keeping the far future as a cheap cold time-index and only the near future as a hot precise wheel, with per-job jitter to defuse the round-time herd; build every deferred action in the Rare.lab editor and runtime the same way, cold store for the horizon, hot wheel for the precision, O(1) flip at the moment, fired exactly once, because the kept promise is the whole feature.

---

## Sources

- Google, "Inbox by Gmail: Saving time with Snooze" (Feb 26 2016), introducing the "Later this week" and "This weekend" presets and customizable weekend days: https://blog.google/products/gmail/inbox-by-gmail-saving-time-with-snooze/
- 9to5Google, "Inbox gets new snooze options" (Feb 26 2016): https://9to5google.com/2016/02/26/inbox-new-snooze-options/
- VentureBeat, "Google's Inbox now lets you snooze emails until later this week or this weekend" (Feb 26 2016): https://venturebeat.com/technology/googles-inbox-now-lets-you-snooze-emails-until-later-this-week-or-this-weekend/
- SlashGear and Engadget coverage of Inbox snooze presets and snooze-to-a-place (location-based) behavior: https://www.slashgear.com/gmail-now-lets-you-snooze-emails-until-later-this-week-or-this-weekend-26429291/ and https://www.engadget.com/2016-02-26-google-inbox-later-this-week-snooze.html
- TechCrunch, "Say hello to the new Gmail with self-destructing messages, email snoozing, offline mode and more" (Apr 25 2018), the Gmail web redesign that brought Snooze to the web: https://techcrunch.com/2018/04/25/say-hello-to-the-new-gmail-with-self-destructing-messages-email-snoozing-offline-mode-and-more/
- Irish Times, "Gmail web users can now hit 'snooze' after Google redesign" (noting mobile had it earlier): https://www.irishtimes.com/business/technology/gmail-web-users-can-now-hit-snooze-after-google-redesign-1.3473097
- Google Workspace support, "Snooze emails until later" (snoozed mail returns to the top of the inbox, lives in the Snoozed label, `is:snoozed`): https://support.google.com/mail/answer/7622010
- On the simultaneous-timer-expiry thundering herd and per-job jitter as the fix: CockroachDB issue on `@hourly`/`@daily` all firing at the top of the hour (https://github.com/cockroachdb/cockroach/issues/54537); PayPal/Braintree, "How we solved the thundering herd problem" (https://medium.com/paypal-tech/thundering-herd-jitter-63a57b38919d); Wikimedia job-scheduling skew tickets (https://phabricator.wikimedia.org/T338006)
- Background on the data structures: hashed timing wheels (Varghese and Lauck) and Kafka's request purgatory timing wheel for short-horizon expiry; durable time-sorted indexes (B-tree / LSM range reads on a `wake_at` column) for the unbounded horizon. Gmail's own Snooze internals are not published; the engineering above is labeled inference, anchored on these standard patterns and on the ledger's own Undo Send teardown (2026-08-15).
