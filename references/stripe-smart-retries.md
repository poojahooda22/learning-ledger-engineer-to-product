# References: Stripe Smart Retries (failed payment recovery)

Saved 2026-12-29 for the teardown
`product-teardowns/2026-12-29-stripe-smart-retries-failed-payment-recovery.md`.

## Primary (Stripe)

- How we built it: Smart Retries (Stripe engineering).
  Confirms: 500+ attributes; 2023 move from a single XGBoost model to an AutoML
  stacked ensemble (base models kept intentionally weak, final layer uses ensemble
  selection); Sentence Transformer embeddings of text and numeric features for
  multimodal input; the system accepts extra model latency because the best retry
  time is days in the future; trained on billions of data points across the network.
  https://stripe.com/blog/how-we-built-it-smart-retries

- Automate payment retries (Stripe Billing docs).
  Confirms: default up to 8 retries within 2 weeks for new accounts; custom
  schedules up to 3 retries; window options of 1 week, 2 weeks, 3 weeks, 1 month,
  2 months; `next_payment_attempt` and `attempt_count`; hard-decline exclusions;
  retries scheduled during dunning but executed only after a new payment method is
  detected; 12:01 AM local-time debit example; "hundreds" of time-dependent signals.
  https://docs.stripe.com/billing/revenue-recovery/smart-retries

- Revenue recovery overview (Stripe docs).
  https://docs.stripe.com/billing/revenue-recovery

- Smart Retries on Off-Session Payments (Stripe docs; related, separate wording).
  https://docs.stripe.com/payments/off-session-payments/smart-retries

- Smart Retries Signal (Stripe docs; private preview; "authorization patterns
  across the global Stripe network").
  https://docs.stripe.com/billing/revenue-recovery/smart-retries-signal

- Payments recovered by Stripe (Stripe Help).
  https://support.stripe.com/questions/payments-recovered-by-stripe

## Secondary / weakly sourced (treat figures as directional, NOT fact)

- PaymentBrief, Failed Payment Recovery & Dunning. Source of the "500 attributes"
  framing and the "$9 recovered per $1 spent on Billing" marketing claim.
  https://paymentbrief.com/articles/failed-payment-recovery-dunning-operations/

- Redux Payments, Stripe Smart Retries explained. Cites a 55% average recovery rate
  and platform totals (for example $8.2B recovered). Unverified vendor claims.
  https://www.reduxpayments.com/blog/stripe-smart-retries-explained

## Cross-links in this ledger

- 2026-06-20 Stripe idempotency keys (the crash-safe retry machinery reused here).
- 2026-07-12 Amazon item-to-item collaborative filtering (offline precompute,
  online lookup; the same split Smart Retries uses for scoring vs serving).
- 2026-07-31 Stripe webhooks (`invoice.payment_failed`, retries with backoff).
- 2026-09-06 Razorpay subscriptions and recurring payments (the mandate rail that
  this sits on top of).

## Notes / caveats

- stripe.com and docs.stripe.com did not resolve for direct WebFetch in this
  session (network policy); all Stripe facts above were pulled via web search
  summaries of those exact pages. Re-verify quotes against the live pages if exact
  wording matters.
- The "How we built it" post is roughly 3 years old (early 2024, describing a 2023
  upgrade), so the attribute count and model details may have changed since.
- Internals of the slot scoring and the retry queue are NOT public. The report's
  "candidate slots" framing is labeled inference.
