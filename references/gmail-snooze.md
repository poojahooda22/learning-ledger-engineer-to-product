# References: Gmail Snooze (2026-12-28)

Saved for the 2026-12-28 teardown. Sourcing is layered: the user-facing
behavior and feature history are confirmed fact from Google's own posts and
contemporaneous press; the internal engineering (durable scheduler, two-tier
cold store plus hot timing wheel, sharding, jitter) is INFERENCE, clearly
labeled in the report, because Gmail has never published how Snooze works
inside. The inference is anchored on well-documented class-of-problem patterns
and on the ledger's own Undo Send teardown (2026-08-15).

## Feature behavior and history [CONFIRMED FACT]

- Google, "Inbox by Gmail: Saving time with Snooze" (Feb 26 2016):
  https://blog.google/products/gmail/inbox-by-gmail-saving-time-with-snooze/
  Added "Later this week" and "This weekend" presets on top of the original
  Later today / Tomorrow / Next week / Someday; let users define their weekend
  days. Snooze was a core pillar of Inbox by Gmail from its 2014 launch.

- 9to5Google (Feb 26 2016): https://9to5google.com/2016/02/26/inbox-new-snooze-options/
  Carryover framing, custom weekend days.

- VentureBeat (Feb 26 2016):
  https://venturebeat.com/technology/googles-inbox-now-lets-you-snooze-emails-until-later-this-week-or-this-weekend/

- SlashGear:
  https://www.slashgear.com/gmail-now-lets-you-snooze-emails-until-later-this-week-or-this-weekend-26429291/
  Pre-update option list; location-based ("alert at a specific place") snooze.

- Engadget (Feb 26 2016):
  https://www.engadget.com/2016-02-26-google-inbox-later-this-week-snooze.html
  Geo-snooze (snooze to a place) existed in Inbox.

- TechCrunch (Apr 25 2018):
  https://techcrunch.com/2018/04/25/say-hello-to-the-new-gmail-with-self-destructing-messages-email-snoozing-offline-mode-and-more/
  The new Gmail web redesign brought Snooze to the web, alongside Confidential
  Mode, offline mode, and Nudges. Snooze accessed via inbox hover buttons;
  reported as available from the inbox, carried over from Inbox by Gmail.

- Irish Times:
  https://www.irishtimes.com/business/technology/gmail-web-users-can-now-hit-snooze-after-google-redesign-1.3473097
  Mobile Gmail apps had Snooze before the web version.

- Google Workspace support, "Snooze emails until later":
  https://support.google.com/mail/answer/7622010
  Current behavior: presets Later today / Tomorrow / This weekend / Next week /
  Pick date & time; snoozed mail returns to the TOP of the inbox at the chosen
  time; lives in the "Snoozed" label/folder; searchable with is:snoozed.
  NOTE: the "Tomorrow ~8:00 AM" default is reported by third-party guides, not
  by this official page, so the report labels it as third-party/common, not
  official.

- Predecessors (PCWorld, "new Gmail ideas features"): Mailbox (2013) popularized
  the Snooze button; Boomerang and AOL Alto offered similar earlier.
  https://www.pcworld.com/article/3269511/internet/new-gmail-ideas-features.html

## Thundering herd at round times + jitter [CLASS REFERENCE]

- CockroachDB issue #54537: `@hourly`/`@daily` schedules all fire at the top of
  the hour/day; random jitter is the good-enough fix, smarter slotting the
  ideal: https://github.com/cockroachdb/cockroach/issues/54537

- PayPal/Braintree, "How we solved the thundering herd problem": static intervals
  caused the herd; randomized (per-job) timing stopped the spikes. A single
  shared skew just moves the spike; jitter must be random per job:
  https://medium.com/paypal-tech/thundering-herd-jitter-63a57b38919d

- Wikimedia job-scheduling skew ticket (system-assigned per-job offset; avoid
  exact midnight / top-of-hour slots): https://phabricator.wikimedia.org/T338006

## Data-structure background [CLASS REFERENCE / INFERENCE in report]

- Hashed timing wheels (Varghese & Lauck, "Hashed and Hierarchical Timing
  Wheels"): O(1) insert/expiry for SHORT bounded horizons. Kafka uses a timing
  wheel for request purgatory. Good for Undo-Send-style seconds-to-minutes
  holds; NOT sufficient alone for Snooze's unbounded horizon.
- For the unbounded horizon: a durable time-sorted index (B-tree / LSM range
  read on a wake_at column, "WHERE wake_at <= now") survives crashes and shards,
  unlike an in-memory min-heap. The report's two-tier design = durable cold
  store (horizon) + near-term hot timing wheel (precision). This is inference,
  not published Gmail internals.
- Idempotent exactly-once fire: same discipline as Stripe idempotency keys
  (ledger 2026-06-20) and Undo Send's handoff-before-act (2026-08-15).

## Ledger cross-links

- Undo Send (2026-08-15): the deliberate contrast. Bounded <=30s horizon =>
  fixed-size self-draining in-memory set + timing wheel. Snooze's unbounded
  horizon flips this to durable store + cold/hot tiers. Both: no copy, status
  flip, shard by mailbox, idempotent fire.
- Shard-by-tenant family: Notion by workspace (06-25), Gmail threading (08-10)
  and search (10-03), Stripe by account (09-01).
- Immutable content-addressed bundles for cheap fire: WhatsApp Channels (12-22),
  Spotify Canvas (12-23).
