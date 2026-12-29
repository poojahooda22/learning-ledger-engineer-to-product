# Stripe Smart Retries: getting paid on the second try

Date: 2026-12-29
Product: Stripe
Feature: Smart Retries (the AI that reschedules a failed recurring charge)

A note on sourcing before we start. Stripe published a real engineering post,
"How we built it: Smart Retries," and a set of docs pages for the feature. The
model type, the training signals, the 500-plus attributes, and the retry
scheduling behavior are all stated by Stripe. The exact scoring math, the queue
internals, and the recovery percentages are either not public or come from
third-party vendors. I label every one of those clearly as inference or as a
weak source. Do not quote the recovery percentages as fact.

---

## 1. The user

Meet Priya. She runs billing at a 40-person SaaS company that sells a design
tool for $29 a month. She does not open the Stripe Dashboard most days. She
opens it on the 1st of the month, when the renewal run goes out, and on the 3rd,
when she glances at how much money actually landed.

But the real user of Smart Retries is not Priya. It is the 18,000 customers
whose cards Priya's company charges on the 1st. One of them is Arjun, a freelance
designer in Pune. His $29 renewal hits his Visa debit card on December 1st at
2:14 AM, while he is asleep. His account balance that morning is 310 rupees,
because his own client invoice has not cleared yet. The bank declines the charge
with the reason `insufficient_funds`.

Arjun did not quit. He did not hate the product. He was asleep and broke for 36
hours. That is the entire story. This silent, accidental drop-off has a name in
the industry: involuntary churn. Nobody chose it. It just happened because a
charge fired at the wrong minute.

## 2. The real problem

Here is the pain told like a friend would tell it. You build a subscription
business. People love your product. Then every month, between 5 and 15 percent
of your renewal charges bounce. Not because those people left. Because a card
expired, a bank held the charge for fraud review, a balance was 200 rupees short
for one day, or the issuer's risk system was twitchy at 2 AM.

If you do nothing, those customers are gone. Their subscription lapses, they get
logged out, and half of them never come back to re-enter a card. You lost a paying
customer to a timing accident.

The naive fix is to retry. But retry when? If you retry the failed charge ten
minutes later, Arjun's balance is still 310 rupees, so it fails again. If you
retry at a fixed "3 days later, then 5 days later" schedule, you will miss his
payday by a day and burn two attempts for nothing. Worse, hammering the same
dead card annoys the issuing bank, and banks start hard-declining a merchant who
retries too aggressively. So the dumb retry both wastes attempts and poisons the
relationship with the bank.

The actual problem is a timing problem dressed as a payments problem. When, in
the next two weeks, is Arjun's card most likely to say yes?

## 3. The feature in one sentence

Smart Retries uses a machine learning model trained on Stripe's whole network to
pick the moment in the next two weeks when a failed recurring charge is most
likely to succeed, then quietly tries again at that moment.

## 4. Jobs to be done

What is Priya really hiring this feature to do?

- "Get back the money I already earned." These customers wanted to pay. Recover
  the charge without me lifting a finger.
- "Do not make me build a scheduler." I do not want to write cron jobs, store
  retry state, or reason about decline codes. Just handle it.
- "Do not burn my relationship with the banks." Retry in a way that issuers
  tolerate, so my overall approval rate does not drop.
- "Tell me when to give up." If a card is truly dead (closed account, hard
  decline), stop trying and let me email the customer for a new card.

What is Arjun hiring it to do, without knowing it exists?

- "Do not log me out over 310 rupees. Try me again on Friday when I get paid."

## 5. How it works for the user

From Priya's side, the feature is almost invisible, which is the point. She turns
it on once in the Dashboard under Billing, Revenue recovery, Retries. New Stripe
accounts get it on by default, set to up to 8 retries within 2 weeks (per Stripe's
docs). She writes no code.

After that, failed invoices do not just die. Each failed invoice shows a
`next_payment_attempt` timestamp: the exact future moment Stripe has chosen to try
again. An `attempt_count` ticks up with each try. Priya can watch it, or ignore it.

From Arjun's side, the experience is that nothing bad happens. His card fails
silently on the 1st. On the 6th, a Friday evening after his client payment
cleared, a $29 charge succeeds. He gets a normal receipt. He never knew he was
one timing accident away from losing his subscription.

## 6. The actual flow, step by step

Walk Arjun's failed renewal end to end.

1. December 1, 2:14 AM. Stripe attempts the $29 renewal on Arjun's Visa debit.
   The issuer returns a decline with code `insufficient_funds`. This is a soft
   decline. It means "not now," not "never."
2. Stripe creates the failure event and fires an `invoice.payment_failed` webhook
   to Priya's server. Her app could use this to show an in-app banner, but she
   does not have to.
3. Smart Retries checks: is this a hard decline (like `lost_card` or
   `stolen_card`)? No. A hard decline means stop. A soft decline means schedule.
4. The model scores the next two weeks and picks a time. It sets the invoice's
   `next_payment_attempt` to, say, December 3 at 12:01 AM Arjun's local time.
   (Stripe's docs give a real example: debit cards in some countries succeed
   slightly more often right after midnight local time.)
5. December 3, 12:01 AM. Retry fires. Arjun's balance is still short. Decline
   again. `attempt_count` is now 2. The model reschedules, now leaning on a new
   signal: it has learned this card tends to fund near the end of the week.
6. December 6, 7:30 PM, Friday. Arjun's client payment has cleared. The retry
   fires. The issuer approves. Invoice paid. Arjun gets a receipt. Subscription
   stays active. Nobody touched anything.

If by the 8th attempt the card still fails, Stripe stops and marks the
subscription per Priya's dunning settings. If Arjun had entered a new card
mid-way, the schedule would wait and fire only after detecting that new payment
method, so it does not waste a slot on the dead card.

## 7. Under the hood, like the engineer

This is the heart of the report. Smart Retries looks like a payments feature. It
is really a ranking problem with a queue bolted to the front and an idempotency
guard bolted to the back. Let me take the three pieces in order.

### 7a. It is a ranking problem, and ranking has two halves

The framework I use for search applies cleanly here. In search you first fetch a
candidate set, then you rank it. Matching and ranking are two different halves.
Smart Retries is the same, except the "catalog" is not products. The catalog is
time itself.

Think of the next two weeks as a list of candidate moments. Chop it into slots,
for example every hour: 14 days times 24 hours is 336 candidate slots for one
failed invoice. That slot list is the candidate set. Arjun's failed $29 charge is
one query against that list.

Half one, matching (which slots are even allowed). Filter the 336 slots down to
the legal ones:

- Drop everything before "now."
- Drop everything past the merchant's window. Priya chose 2 weeks, so slots past
  day 14 are gone.
- Respect the retry budget. 8 attempts means at most 8 chosen slots, spaced out.
- If the decline was hard (`lost_card`), the candidate set is empty. Do not
  retry at all. This is the cheap filter that saves the expensive model from
  running on hopeless cases.

Half two, ranking (which allowed slot is best). Now score each surviving slot by
one number: the probability the charge succeeds if fired then. Sort descending.
Pick the top slot. That becomes `next_payment_attempt`. This is the same shape as
sorting search results server-side by a relevance score, not on the user's phone.
The phone, or Priya's server, never sees 336 scores. It sees one timestamp.

The scorer is the machine learning model. Per Stripe's engineering post, it is
trained on more than 500 attributes drawn from across the Stripe network. The
features fall into a few concrete buckets, and each one is a real column feeding
the model:

- Payment history features. For Arjun's specific card: how many times has it
  succeeded or failed before, and when. A card that always funds on Fridays is a
  strong signal.
- Real-time decline features. The exact decline code and message from the 2:14 AM
  attempt. `insufficient_funds` points to "wait for money." `do_not_honor` points
  to "the issuer is being cautious, try a different window." These are different
  rows with different best-retry times.
- Seasonality features. Time of day, day of week, the currency, the country.
  Stripe's own example: certain debit cards in certain countries clear better at
  12:01 AM local time, so the model literally learns to aim at one minute past
  midnight.
- Network and issuer features. How many different devices have presented this
  card recently (a fraud-ish signal). Whether the issuing bank just changed its
  review thresholds. Whether this same card is succeeding elsewhere on Stripe
  right now, which hints the funds are back. This cross-merchant view is the part
  no single business could build alone.

The model itself: Stripe says that in 2023 it moved from a single XGBoost model
to an AutoML-based stacked ensemble. Three concrete things about that choice:

- Stacked ensemble. Many base models each make a weak forecast, and a final layer
  uses ensemble selection to weight them. Stripe says the base models are kept
  intentionally weak so the stacker can combine them without overfitting.
- Multimodal, not just tabular. They feed Sentence Transformer embeddings of text
  and numeric features into the stack. Plain XGBoost is strongest on clean tabular
  columns. The embeddings let the model use messy text, like the free-text decline
  message from the bank, not just the numeric code.
- It accepts extra latency on purpose. Stripe says it tolerates a slower model
  because the answer is not needed in 50 milliseconds. The best retry time for
  Arjun is days in the future. This is the key engineering insight: Smart Retries
  is an offline, batch-style prediction, not a hot-path online one. You can afford
  a heavy ensemble because you are scheduling, not blocking checkout.

(Inference, clearly labeled: Stripe does not publish how the 336 slots are scored
in practice. The slot-by-slot framing above is my model of the problem, grounded
in how this class of "pick the best future time" problem is normally solved. The
real system may predict a single best time directly rather than scoring a grid.
What is confirmed is the feature set, the ensemble, and the output timestamp.)

### 7b. The data structures and why

- A priority queue (a min-heap keyed by `next_payment_attempt`) is the natural home
  for pending retries. The soonest due retry sits at the top. A scheduler pops the
  heap when "now" passes the top's timestamp. At Stripe's scale this is not one
  heap but many, time-bucketed, which I come back to in the scale story.
- A hash map from card fingerprint to recent outcomes gives the model O(1) lookup
  of "has this exact card succeeded elsewhere lately." The card fingerprint, a
  stable hash of the card number, is the key. Arjun's card maps to its own small
  history row.
- An inverted index earns its keep on the training side, not the serving side.
  To build features like "cards that decline with `insufficient_funds` on a Monday
  succeed 61 percent of the time if retried the following Friday," you need to
  group billions of past attempts by decline code, by day of week, by issuer.
  That is an index from feature-value to the set of attempts that had it, which is
  exactly an inverted index. It is what turns a flat log of charges into the 500
  attributes.
- The feature vector itself is a plain dense array of floats, a few hundred long,
  one per attribute. Boring on purpose. Dense arrays are what the ensemble eats
  fastest.

### 7c. The scale story at three tiers

This is where the design earns its name. Walk the same system at three sizes.

Tier 1, about 1,000 failed invoices at a time (a small merchant, or Stripe in its
early days). A single database table with a `next_payment_attempt` column and one
cron job that runs every few minutes is enough. `SELECT * FROM invoices WHERE
next_payment_attempt < now() AND status = 'open'`, charge each one, done. The sort
is a simple index scan in the database, server-side. No ML needed. A fixed
schedule would even be fine here. Nothing breaks.

Tier 2, about 100,000 failed invoices across many merchants. Now the single cron
is a problem. Two failures show up. First, the "due now" query at the top of the
hour returns a thundering herd: tens of thousands of charges all stamped for
12:01 AM because the model loves that minute. Fire them all at once and you spike
your own payment processors and the card networks. Second, a crashed worker must
not drop or double-charge the invoices it was holding. What survives this tier:

- Spread the load. Jitter the 12:01 AM crowd across a few minutes instead of
  firing all at once. Same idea as jittered reconnect backoff.
- Rate-limit per issuer. Do not send 5,000 retries to one bank in one second, or
  that bank starts declining you on principle. Cap the outflow per issuer.
- Make the worker idempotent. Each retry carries an idempotency key, so a worker
  that crashes mid-charge and restarts does not bill Arjun twice. (Stripe built its
  whole API on idempotency keys; this is the same machinery. See the 2026-06-20
  idempotency teardown in this ledger.)

Tier 3, 10 million-plus failed invoices in flight, which is Stripe-at-scale. Stripe
processes a very large share of internet payments, and failed recurring charges
across millions of merchants add up fast. Two things break at this tier, and here
is what survives them:

- The single queue breaks. One heap or one table cannot hold tens of millions of
  pending retries and be popped fast enough. The fix is sharding the schedule by
  time bucket and by merchant. Partition pending retries into per-minute or
  per-5-minute buckets, each a smaller sorted structure. A pool of scheduler
  workers each owns a slice of buckets. Popping becomes "grab the current bucket,"
  which is cheap, instead of scanning a 10 million-row table every minute.
- The model serving breaks if you try to score online. You cannot run a heavy
  ensemble on 10 million invoices inside a request. So you do not. You score in
  batch, offline, on a schedule, which is exactly why Stripe said it can accept
  the extra model latency. The scores get written back as `next_payment_attempt`
  timestamps, and the hot path at retry time is just "pop the queue and charge,"
  with no model call at all. This split, heavy thinking offline and a dumb fast
  lookup online, is the same pattern as Amazon's item-to-item recommendations
  (precompute similarities nightly, serve a lookup at page load) covered in the
  2026-07-12 teardown. The ledger keeps hitting this pattern because it is the
  pattern.

One more scale subtlety. The cross-network signal gets better as Stripe gets
bigger. "Is Arjun's card succeeding anywhere else on Stripe right now" is a
useless feature for a tiny processor and a powerful one for a giant. The feature's
accuracy is a function of scale. That is a moat, not just an optimization.

## 8. The retention and habit mechanic

This feature is unusual in the ledger because the user it retains never sees it.

The loop it closes is the renewal loop. A subscription only makes money if the
monthly charge keeps landing. Every failed charge is a leak in the bucket. Smart
Retries is the automatic patch. It does not build a new habit; it protects an
existing one by refusing to let a timing accident end it.

Which metric does it move? Revenue and retention at the same time, through one
mechanism: cutting involuntary churn. When Arjun's card recovers on the 6th, three
things happen. Priya keeps the $29 this month. She keeps Arjun as a subscriber, so
she keeps every future $29 too. And Arjun never hit a "your subscription is
paused, re-enter your card" wall, which is the exact screen where people quit.

The real observed example, with the honesty caveat. Stripe markets Smart Retries
as part of a revenue recovery suite and claims a large return, commonly stated as
"$9 recovered for every $1 spent on Billing." Third-party vendors cite recovery
rates in the 30 to 57 percent range and platform totals in the billions of dollars
recovered per year. Treat all of those as directional marketing, not audited fact.
What is solidly true and more useful: the mechanism converts a silent monthly leak
into recovered revenue with zero user effort, and the recovered customer's future
lifetime value dwarfs the single recovered charge. The habit being protected is
worth far more than the one payment.

## 9. The lesson for Rare.lab

Rare.lab compiles node graphs into shippable shader code and serves an embeddable
runtime. Two parts of that are exactly a "retry a failed expensive operation"
problem: the compile jobs, and the runtime fetching shader or asset bundles over a
flaky network on a user's device.

The concrete lesson: do not retry on a fixed schedule, and do not retry on the hot
path. Split it the way Stripe did.

1. Classify the failure first, cheaply, before any retry. A shader compile that
   failed on a syntax error in the user's graph is a hard decline. Retrying it
   byte-for-byte will fail forever and waste a GPU worker. A compile that failed
   because the build runner ran out of memory, or the asset CDN returned a 503, is
   a soft decline. Only soft declines enter the retry queue. This one filter, the
   same hard-versus-soft split Smart Retries runs before scheduling, saves the most
   money because it stops you from grinding on hopeless work.
2. Schedule retries offline, serve them from a dumb queue. When the embeddable
   runtime fails to fetch a 4 MB shader bundle on a phone with bad signal, do not
   sit in a tight retry loop on the render thread. Push the retry to a time-bucketed
   queue with jittered backoff, so 50,000 clients that all lost the same CDN edge do
   not stampede it the instant it returns. The render thread stays free. This is the
   12:01 AM thundering-herd problem in miniature, and jitter is the same fix.
3. Let the cross-network signal pick the moment. Rare.lab sees failures across
   every embed on every site. That is Rare.lab's version of Stripe's network view.
   If one CDN region is throwing 503s for everyone right now, do not retry a client
   against that region in 2 seconds. Hold it, and retry against a region you can see
   is currently healthy. The best retry target is not "the same thing, later." It is
   "a different thing, when the data says it will work." Bias every retry decision
   toward that, and you spend far fewer compute cycles and succeed more often, which
   is the whole scalability game.

---

## Sources

- Stripe engineering, "How we built it: Smart Retries" (model type, 500+ attributes,
  2023 AutoML stacked ensemble replacing XGBoost, Sentence Transformer embeddings,
  accepting extra latency because the best retry time is days out):
  https://stripe.com/blog/how-we-built-it-smart-retries
- Stripe docs, "Automate payment retries" (Smart Retries defaults of up to 8 retries
  in 2 weeks, custom schedules up to 3 retries, window options of 1 week to 2 months,
  `next_payment_attempt`, `attempt_count`, hard-decline exclusions, retries resuming
  after a new payment method is detected):
  https://docs.stripe.com/billing/revenue-recovery/smart-retries
- Stripe docs, "Revenue recovery" overview:
  https://docs.stripe.com/billing/revenue-recovery
- Stripe docs, "Smart Retries on Off-Session Payments" (related, separate wording):
  https://docs.stripe.com/payments/off-session-payments/smart-retries
- Stripe Help, "Payments recovered by Stripe":
  https://support.stripe.com/questions/payments-recovered-by-stripe
- PaymentBrief, "Failed Payment Recovery & Dunning" (third-party; the 500-attribute
  framing and the "$9 per $1" marketing claim, treat as weak/secondary):
  https://paymentbrief.com/articles/failed-payment-recovery-dunning-operations/
- Redux Payments, "Stripe Smart Retries explained" (third-party; recovery-rate and
  platform-total figures, treat as unverified vendor claims):
  https://www.reduxpayments.com/blog/stripe-smart-retries-explained

Related teardowns already in this ledger: 2026-06-20 Stripe idempotency keys,
2026-07-12 Amazon item-to-item collaborative filtering (offline precompute, online
lookup), 2026-07-31 Stripe webhooks (`invoice.payment_failed`, retries with backoff),
2026-09-06 Razorpay subscriptions and recurring payments.
