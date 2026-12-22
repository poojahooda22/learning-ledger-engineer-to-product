# WhatsApp Channels, the one-way broadcast in the Updates tab

**Date:** 2026-12-22
**Product:** WhatsApp
**Feature:** Channels (the one-to-many broadcast surface in the Updates tab: an admin posts, millions of followers receive, nobody can reply)

Not the delivery ticks (06-15), not end-to-end encryption (07-01), not multi-device (08-11), not voice messages (10-05), and not presence (the "online"/"typing..." line, 10-19). Those are all about a private conversation between a few people. Channels is the opposite shape: one account talks, up to tens of millions listen, and the reply button is gone on purpose.

This is the third fan-out teardown in the ledger, and the point of picking it is the contrast. Instagram home-feed fan-out (09-04) is a personalized merge: every follower's feed is different, so the work is per-reader. WhatsApp presence (10-19) is a transient lossy signal pushed only to the handful looking at your chat. WhatsApp Channels is neither. It is a single shared log that is identical for all 68 million followers, which, as we will see, is exactly what makes a one-to-68-million broadcast cheap instead of impossible.

---

## 1. The user, in their day

Meet Arjun, 24, in Pune. He opens WhatsApp maybe 30 times a day. A message from his mother, the apartment group arguing about the water tank, a photo from a friend. WhatsApp is not an app he decides to open, it is a reflex, like checking whether the stove is off.

Arjun is a Real Madrid fan. He also wants the one or two genuinely important things from a couple of news outlets, and he follows a cricket page. He does NOT want to open Instagram, X, and a news app to get those. He wants them to arrive where his thumb already is.

It is 1:30am on a Wednesday. Real Madrid is playing. Arjun is half asleep. His phone buzzes. He looks: the Updates tab has a green dot, the Real Madrid channel posted a 20-second clip of the goal and the line "GOOOOL! 2-1." He watches it, taps a fire emoji, puts the phone down. He did not open a browser. He did not refresh anything. He was reached inside the app he already lives in.

Multiply Arjun by the real number. Real Madrid's WhatsApp channel sits around 67 to 68 million followers (third-party trackers, Feb to Apr 2026). When that goal clip posts, a meaningful slice of 68 million people reach for their phones in the same 60 seconds.

---

## 2. The real problem, like a friend would say it

Here is the pain, told plainly.

Before Channels, if you ran Real Madrid's social team, WhatsApp gave you exactly two bad tools for reaching fans. One was a **Broadcast List**: you pick recipients, you send, and it goes out as individual private messages. But a broadcast list only reaches people who already saved your number, it is capped at a few hundred recipients, and it is a mess to run at scale. The other was a **Group**: but a group is two-way, so 68 million people could all reply, which is instant chaos, and groups are capped at a few thousand members anyway.

So the fan's pain and the creator's pain were the same pain from two sides. The fan had to leave WhatsApp (the app they open 30 times a day) and go somewhere else to follow a team or a newsroom. The creator had to go find the fans on other platforms. Meanwhile Telegram had Channels (one-way broadcast, huge followings) and was eating exactly this use case.

The engineering pain underneath: **how do you let one account reach tens of millions of people, inside a messaging app built for private two-way chat, without the cost blowing up every time somebody with 68 million followers hits Send?**

That last clause is the whole report.

---

## 3. The feature in one sentence

WhatsApp Channels is a one-way broadcast surface where an admin posts updates (text, photo, video, sticker, poll) to an unlimited number of followers who can only react with an emoji or vote in a poll, delivered as a single shared, non-end-to-end-encrypted, server-stored feed that lives in a separate Updates tab.

---

## 4. Jobs to be done

What is Arjun really hiring this feature to do?

- **"Keep me posted on the handful of things I care about, without making me go anywhere."** The job is passive reach. The reward must arrive in the app he already opens.
- **"Don't make it a conversation."** He does not want 68 million replies, and he does not want to be on the hook to reply. One-way is a feature, not a limitation. It removes social pressure and noise.
- **"Let me react without committing."** A fire emoji on the goal is the entire interaction he wants. Low effort, expressive, anonymous to other fans.

What is Real Madrid (the admin) hiring it to do?

- **"Reach our fans where they already are, instantly, at full scale, for free."** 68 million people, one tap, no per-message cost.
- **"Stay in control of the channel."** No replies to moderate, no spam, no one hijacking the feed.
- **"Keep our identity and our fans' identities private."** The admin's phone number and photo are hidden from followers, and following does not expose a follower's number to the admin or to other followers (WhatsApp, launch blog, confirmed).

What is WhatsApp (the platform) hiring it to do? Keep Arjun inside WhatsApp instead of opening Telegram or Instagram for the same updates. More on that in section 8.

---

## 5. How it works for the user (the visible experience)

Arjun taps the **Updates** tab (the same tab that holds Status, the 24-hour stories). The top half is Status. The bottom half is **Channels**: a list of the channels he follows, each showing its latest update, newest activity first.

To find channels, he taps the **+** and opens the **directory**. It is automatically filtered to his country (India), and he can sort by **new**, **most active**, or **popular** (by follower count) (WhatsApp, confirmed). He searches "Real Madrid," sees the official channel with a green verified tick and a follower count, and taps **Follow**. That is the entire commitment. No friend request, no approval, no exchange of numbers.

From then on, each new post lands in his Updates list. A new post puts a green unread dot on the channel and, if he has notifications on, a push notification. He opens the channel and sees the feed: a vertical list of posts, newest at the bottom like a chat, but every post is from the admin and there is no text box to type in. Under each post is a row of emoji he can tap to react, and the reaction shows an aggregate count. If the admin posted a poll ("Who was man of the match?"), he taps an option and sees the running percentages.

He never sees who else follows the channel. He never sees other people's reactions as individual messages. He sees the content and the tallies. That is the whole surface.

---

## 6. The actual flow, step by step

Walk the Real Madrid goal, tap by tap, both sides.

**Admin side (one person, one phone or the WhatsApp Business API):**
1. Real Madrid's social operator opens the channel they manage.
2. They attach the 20-second goal clip and type "GOOOL! 2-1."
3. They hit Send once.

**Server side (the interesting part, mostly inference, labeled in section 7):**
4. The post is written once to the channel's feed on WhatsApp's servers and stamped with the next sequence number for that channel.
5. The video blob is stored once and prepared for delivery from cache/edge.
6. A lightweight "channel X has a new post" signal is made available to followers.

**Follower side (68 million Arjuns, over the next minutes):**
7. Arjun's phone, which holds a long-lived connection to WhatsApp, learns there is a new post on a channel he follows (either via a push notification or via that live connection).
8. His client pulls the post text and the video from WhatsApp's servers.
9. The Updates tab shows the green dot; he opens it; the clip plays.
10. He taps the fire emoji. His client sends ONE tiny "reaction" event. The server increments a counter. The admin, and optionally followers, see the aggregate number tick up.

The asymmetry is the whole story. Step 3 is one Send. Steps 7 to 9 happen 68 million times, but, crucially, they are **pulls of an identical object**, not 68 million bespoke deliveries. Step 10 is a counter increment, not a message.

---

## 7. Under the hood, like the engineer

A disclaimer up front, in keeping with the ledger's rules: **WhatsApp has not published the internal design of Channels.** What is confirmed is the product behavior (one-way, not end-to-end encrypted by default, 30-day server retention, directory ranking, hidden identities) and WhatsApp's long-documented base stack (Erlang/OTP on the BEAM, a heavily modified binary XMPP, millions of long-lived TCP sockets per server, from Rick Reed's Erlang Factory talks, covered in the presence teardown 10-19). Everything about the fan-out design below is **inference**, grounded in the well-documented fan-out literature (Designing Data-Intensive Applications, Twitter's timeline design, and my own Instagram feed teardown 09-04), and is labeled as such.

### 7.1 The trap: this looks like the hardest fan-out in the ledger

Naively, Channels looks terrifying. Real Madrid posts, and 68 million people must receive it. If you reach for the Instagram-feed playbook (09-04), you think **fan-out-on-write**: when a post is made, push a copy into each of the 68 million followers' inboxes. That is 68 million writes per post. When the goal happens and three more posts follow in five minutes, that is ~270 million writes in five minutes, for one channel, during the exact window when the servers are also slammed by everyone opening the app. The published fan-out literature pegs a single large-account post at tens of millions of writes (estimates of 30 to 80 million for a big Twitter account); WhatsApp's biggest channels are in that same range. Fan-out-on-write at this size is a write storm that backs up every queue behind it.

So if Channels were a personalized feed, it would be brutal. **It is not a personalized feed, and that is the entire trick.**

### 7.2 The move that dissolves the problem: it is a broadcast, not a feed

Here is the decisive difference from Instagram (09-04). On Instagram, every follower's feed is **different**: ranked by their taste, merged from many accounts, reordered per person. That is why Instagram must do per-reader work.

On a WhatsApp Channel, every follower sees the **exact same posts in the exact same order**. Arjun in Pune and a fan in Madrid and a fan in Jakarta all see "GOOOL! 2-1" as post number 4,812 in the Real Madrid feed. There is no ranking, no personalization, no merge.

That means the channel is **one shared, append-only log**, not 68 million inboxes. You write the post **once**. Followers **read** the same object. This is **fan-out-on-read** (pull), and it is the natural fit because the thing being read is identical for everyone (Designing Data-Intensive Applications describes exactly this push-vs-pull split; the broadcast case is the clean pull case).

The data structure (inference): a channel is an ordered list of posts keyed by `channel_id`, each post carrying a monotonically increasing sequence number, think of it like a single Kafka-style topic per channel, or a single chat whose only author is the admin. A follower's client just needs to know "what is the latest sequence number I have seen for channel X" and pull anything newer. The follower relationship is a **set** of `(user, channel)` edges, but, and this is the Instagram contrast in one line, **you never walk the follower set on publish.** You write once and let readers come to you.

### 7.3 Why "not end-to-end encrypted" is the enabling decision, not laziness

WhatsApp made a lot of noise for a decade about end-to-end encryption. Channel updates are **not** end-to-end encrypted by default, and WhatsApp said so plainly at launch: "given the aim of Channels is to reach a wide audience, channels are not end-to-end encrypted by default" (confirmed, launch coverage).

Read that as an engineer, not a privacy lawyer. End-to-end encryption means the content is encrypted **per recipient** (or per recipient device). A WhatsApp **group** is end-to-end encrypted using Sender Keys, which is why groups are capped at a few thousand members: the crypto and key management cost grows with membership. If Channels were end-to-end encrypted the same way, the server could not store one shared copy of the goal clip and hand it to everybody. It would need the content wrapped so each follower (or each follower's device) can decrypt it, which breaks the "one identical object for all" model that makes the whole thing cheap.

By dropping end-to-end encryption, the post becomes a **plain shared object the server can store once and serve to millions**, exactly like a public web page or a CDN-hosted video. The goal clip is now cacheable: the same bytes for 68 million people. "Not E2E" is the architectural decision that turns a one-to-68-million fan-out into **serving a static file**. (WhatsApp said it was exploring opt-in encrypted channels for groups like nonprofits and health orgs; those would trade the cheap broadcast model for privacy, which is the point.)

### 7.4 The two halves: the tiny ping and the heavy payload

Even with a shared pull model, you still have to tell 68 million phones "there is something new," and you still have to serve the bytes. Split them (inference, standard pattern):

- **The ping (small, time-sensitive):** a tiny signal, "channel X advanced to post 4,812." Each WhatsApp client already holds a long-lived connection (the presence/messaging socket, confirmed stack). That connection, or a push notification, carries the ping. A ping is a few bytes. Fanning out a few-byte ping to the online audience is cheap compared to fanning out a 3 MB video.
- **The payload (large, can be lazy):** the actual text and the goal video. The client **pulls** this from the server/edge when it opens the channel, on its own schedule. Most followers will not open it in the same millisecond, which spreads the read load across minutes.

This is the same push-small/pull-large instinct as WhatsApp presence (10-19, push the transient "typing," pull the stored "last seen") and Netflix Smart Downloads (10-08, pre-fetch the heavy bytes off the hot path).

### 7.5 Reactions and polls: this is counting, not messaging

Followers cannot reply, but they can react with an emoji and vote in a poll. If 68 million people could **reply**, you would be back in group-chat hell. But a reaction is not a message, it is a **vote**, and votes **aggregate**.

So the reaction/poll tally is a **counter** problem, not a fan-out problem, and it is the same shape as Netflix's Top 10 counting (10-25) and YouTube's view count (08-22). The data structure (inference): per post, a map `post_id -> {emoji -> count}`, and per poll, `poll_id -> {option -> count}`. When the goal clip gets 4 million fire reactions in two minutes, you do **not** store 4 million rows that everyone reads. You increment contended counters, and on a viral post you shard the counter (split one hot counter into N sub-counters summed on read, the hot-key fix from Zepto's last-carton 06-17 and the double-entry ledger 10-06) or use approximate counting (Count-Min Sketch, as Netflix does for Top 10) because nobody needs the fire count to be exact to the unit.

### 7.6 The directory: the one place that IS search and ranking

The feed is a dumb shared log, but the **directory** (where Arjun found Real Madrid) is a genuine matching-then-ranking problem, the ledger's bread and butter.

- **Matching (cheap, wide):** find channels relevant to the query and the country. An **inverted index** over channel names and descriptions handles "Real Madrid" the same way Amazon product search (06-23) or Gmail search (10-03) walks posting lists. The country filter is a cheap pre-filter (confirmed: the directory is auto-filtered by country).
- **Ranking (expensive, narrow):** order the survivors by **follower count** (popular), **recency** (new), or **activity** (most active), the three confirmed sort modes. Follower count is a number you keep per channel (and is the directory's main signal), so ranking "popular" is sorting a small candidate set by a precomputed integer, server-side, never on the phone.

This is where the follower count earns its keep: you do not walk the follower set to deliver posts, but you **do** keep its cardinality as a ranking signal, maintained as a running counter (increment on follow, decrement on unfollow), read O(1).

### 7.7 Retention window: 30 days bounds the shared object

Confirmed: channel history stays on WhatsApp's servers for up to 30 days. This is not a privacy footnote, it is a storage bound. The shared log per channel is **capped in time**, so it cannot grow forever. Old posts are garbage-collected. A new follower sees only recent history, not four years of posts. This keeps each channel's stored object small and keeps the pull cheap (you are pulling from a bounded, recent log, not an unbounded archive). It is the same "bound the thing you must serve" instinct as YouTube's ~100-marker heatmap (10-27) and the 13-month Navboost window in Google ranking (10-10).

### 7.8 The scale story, tier by tier

What grows here is **followers per channel multiplied by posting bursts multiplied by synchronized concurrent pulls.** It is NOT catalog size and NOT per-user personalization. Walk the three tiers with the goal clip.

**Tier 1: a local bakery channel, 1,000 followers.**
Everything is easy, and almost any design works. You could even fan-out-on-write 1,000 copies and nobody would notice. One small log, a handful of pulls, reaction counts in a plain map. No CDN, no sharding, no coalescing. Building the full broadcast machinery here would be over-engineering. But you build it anyway, because tier 3 is coming.

**Tier 2: a mid-size news channel, 100,000 followers.**
Now fan-out-on-write starts to hurt: a post is 100,000 pushes, and a breaking-news burst of several posts is a write spike you feel. The **shared-log + pull** model clearly wins here: write once, let 100,000 clients pull. Cache the content so you are not reading it from the database 100,000 times. Reaction counters begin to contend on a popular post, so you start thinking about splitting the hot counter. This is the tier where the architecture earns its keep and where a naive fan-out-on-write design would first visibly strain.

**Tier 3: Real Madrid, 68 million followers, and they all score in the same minute.**
Four walls, and the fixes are the meat of the report.

1. **Fan-out-on-write is dead.** 68 million writes per post during the app's busiest window is a non-starter. Survival: the shared immutable post object, written once, pulled by readers (7.2). The write cost is O(1) per post regardless of follower count. This is the single most important decision.

2. **The flash crowd (thundering herd) is the real wall.** When the goal posts at 1:30am, millions of followers open the channel in the **same few seconds**. That is millions of simultaneous requests for the **same new object**, the classic flash-crowd. This is where "not E2E" pays off: because the post is identical for everyone and immutable once published, it is **perfectly cacheable**. Survival (inference, standard CDN patterns, same family as the image-variant teardown in lessons/100 and Instagram photo delivery 07-11): serve the post and the video from **edge caches** close to users, and use **request coalescing** at the cache miss, if one million phones request the brand-new clip in the same second and it is not in the edge cache yet, **one** request goes to the origin to fetch it, the other 999,999 wait a beat and are served from the now-filled cache. One origin read, a million edge hits. The video blob rides the same CDN story as any large media object (Instagram Haystack/f4 07-11, Netflix Open Connect 07-13).

3. **Shard by channel_id.** No single server holds Real Madrid's feed, its follower-count counter, and its reaction tallies for the whole planet. Shard the channel state by `channel_id` (the shard-by-key pattern that recurs across the ledger: Notion by workspace 06-25, Gmail by mailbox 10-03, Stripe by account). Real Madrid's shard is hot; the bakery's shard is cold; they do not share fate.

4. **Aggregate the write-backs, do not store them per-user.** 4 million fire reactions is a counting firehose, not 4 million messages. Sharded or approximate counters (7.5) keep the reaction tally cheap and the read a single number. A poll with millions of votes is the same: increment per option, read the percentages, never materialize per-voter rows on the hot path.

The through-line, same as every scale story in this ledger: **do the cheap thing on the big set, push the heavy thinking off the live path, and make the thing you must serve to millions identical and immutable so a cache can do the work.** The deep lesson specific to Channels is that the scariest-looking fan-out in the ledger was defeated not by a cleverer algorithm but by a **product constraint** (no personalization, no replies, no E2E) that collapsed the problem into serving a static file.

---

## 8. The retention and habit mechanic

The loop is **passive reach riding on an existing reflex.**

Arjun already opens WhatsApp ~30 times a day for chats. That habit is rock solid, it is the most-opened app in most of the world. Channels does not try to build a new habit from scratch (the hard, expensive thing). It **parasitically attaches** a broadcast feed to a reflex that already fires 30 times a day. The cue is the green unread dot and the push notification on the goal; the routine is one tap to the Updates tab he was one tap away from anyway; the reward is the clip. The effort to come back is near zero because he never left.

**Which metric it moves:** engagement and retention, specifically **Updates-tab opens, follows, time-in-app, and daily actives,** not direct revenue (there is no ad or purchase in the loop today). Strategically it moves the **moat**: Channels is a defensive land-grab against Telegram Channels (which pioneered exactly this one-way broadcast model) and against Instagram/X for the "follow a team or a newsroom" job. Every follow Arjun makes inside WhatsApp is a reason he does not open Telegram for the same update.

**Real observed example, with real numbers:** Meta reported Channels passed **500 million monthly users** in early 2024, and by June 2025 said the whole Updates tab (Channels plus Status) saw **1.5 billion daily users**. The follower leaderboard is telling: Real Madrid (~68M), FC Barcelona (~51 to 53M), Netflix (~32M), CNN (14.5M in Sept 2024), and individuals like Katrina Kaif (~12.4M) (third-party trackers, which disagree by a few million and are not Meta's own counts, so treat the exact numbers as approximate). **Sports clubs dominate**, which is the tell: the highest-value broadcast is the one with a synchronized live moment (the goal), because that is precisely when the passive feed turns into millions of people reaching for the app at once. The habit is strongest exactly where the flash crowd is worst, which is why the engineering in 7.8 is not optional, it is the thing that keeps the retention loop from collapsing under its own success.

The quiet trust mechanic (invisible craft, the recurring ledger theme from Netflix encoding 09-11 and Spotify loudness 08-28): if the goal clip took 30 seconds to load during the flash crowd, or the channel felt laggy right when it mattered, Arjun would stop trusting it for live moments and go back to X for goals. A broadcast that is only reliable when nobody is watching is worthless. So the CDN + coalescing work IS the retention feature.

---

## 9. The lesson for Rare.lab

Rare.lab compiles a node graph into a shippable shader bundle plus an embeddable runtime. The moment a creator publishes an effect and it is embedded on many pages, apps, or devices, you are Real Madrid hitting Send. Here is the concrete, scalability-biased lesson.

**1. Publish is a broadcast, so make the bundle one immutable, content-addressed object, not a per-embed copy.** The temptation is to push a customized bundle to each embed (the fan-out-on-write trap). Resist it. If every embed of version 4,812 of an effect runs the **identical** compiled bundle, treat it like WhatsApp's shared post: write it once, give it a **content-addressed immutable URL** (the hash of the bundle is the URL), and let every runtime **pull** it from the edge. Identical + immutable = infinitely cacheable, which is the "not E2E / no personalization" move translated to your world: strip per-embed variation so one object serves all. A new version is a new URL, never a mutation, so you never invalidate a cache.

**2. Design for the flash crowd, because your worst day is a creator going viral.** When a creator updates a popular effect and millions of embeds pull the new bundle in the same minute (or one embed sits on a page that suddenly trends), you get WhatsApp's goal-clip thundering herd. Survive it the same way: edge-cache the immutable bundle, and **coalesce requests at the origin miss** so that if a million runtimes request the brand-new bundle before it is warm, one build/fetch fills the cache and the rest are hits. Because the URL is content-addressed and immutable, this is safe by construction, there is no "is my cached copy stale" question, the hash guarantees it.

**3. Split the tiny ping from the heavy payload.** Do not push megabytes of compiled shader to millions of runtimes synchronously on publish. Push a few-byte "version 4,812 is live for effect X" signal, and let each runtime pull the bundle lazily from the edge when it next loads or when it decides to upgrade. This spreads your egress across minutes instead of spiking it into one synchronized wall, exactly WhatsApp's ping-then-pull.

**4. Count telemetry, do not store it per-install, on the hot path.** When a viral effect runs on 10 million devices, the stream of "rendered a frame / loaded / hit 58fps on a Pixel 6a" events is a counting firehose, the reaction-tally problem. Do not write 10 million rows per minute that a dashboard then scans. Use **sharded or approximate counters** (Count-Min Sketch, the Netflix Top 10 move) keyed by `(effect_version, device_class)` so your "how is this effect performing in the wild" dashboard is a cheap read of aggregates, not an exact per-event ledger choking the live path. Keep the exact audited numbers to an offline batch pass.

**5. Bound what you must serve, like the 30-day window.** Keep old immutable bundle versions, but garbage-collect truly-dead versions on a retention policy so your edge storage and your build cache stay bounded. Because versions are immutable and content-addressed, **rollback is free**: point the ping at the previous immutable URL and every runtime pulls the old bytes from cache. No rebuild, no migration.

**One line:** WhatsApp Channels makes one-to-68-million look impossible, then dissolves it by refusing personalization, replies, and end-to-end encryption so every follower receives the identical immutable object straight from an edge cache, turning a catastrophic fan-out into serving a static file and leaving only the flash crowd to beat with edge caching and request coalescing. Publish Rare.lab effects the same way: immutable content-addressed bundles, pulled from the edge after a tiny ping, coalesced at the miss, with wild-telemetry counted approximately, so that a creator going viral is a cache-hit story, not a write-storm.

---

## Sources

- WhatsApp, "Introducing WhatsApp Channels: a private way to follow what matters" (launch blog, June 2023): https://blog.whatsapp.com/introducing-whatsapp-channels-a-private-way-to-follow-what-matters
- WhatsApp, "WhatsApp Channels are going global": https://blog.whatsapp.com/whatsapp-channels-are-going-global
- WhatsApp FAQ, "Building Private, Safe, and Secure WhatsApp Channels" (encryption status, 30-day server retention, hidden identities; cited via search, host not fetchable in this environment): https://faq.whatsapp.com/958928238510970/
- Fast Company, "Meta's WhatsApp Channels is a one-way broadcast tool" (confirms not end-to-end encrypted): https://www.fastcompany.com/90907220/meta-whatsapp-channels-broadcast-tool-one-way
- TechCrunch, "WhatsApp launches Channels feature for broadcast messages" (June 2023): https://techcrunch.com/2023/06/08/whatsapp-launches-channels-feature-for-broadcast-messages/
- MacRumors, "WhatsApp Introduces Channels" (30-day server history): https://www.macrumors.com/2023/06/08/whatsapp-introduces-channels/
- GSMArena, "WhatsApp Channels brings one-way broadcasting for creators and organizations": https://m.gsmarena.com/whatsapp_channels_brings_oneway_broadcasting_for_creators_and_organizations_-news-58812.php
- MessagingMe, "Top 10 Most-Followed WhatsApp Channels Worldwide" (follower counts, third-party tracker, treat as approximate): https://www.messagingme.fr/en/top-10-most-followed-whatsapp-channels-globally-february-2026/
- Whametrics, "WhatsApp Statistics" (500M+ Channels monthly users early 2024; 1.5B daily Updates-tab users June 2025): https://www.whametrics.com/research/whatsapp-statistics
- Martin Kleppmann, "Designing Data-Intensive Applications," Chapter 1 (the Twitter timeline fan-out-on-write vs fan-out-on-read trade-off and the celebrity hybrid, used here as the class-of-problem anchor)
- DEV Community, "Twitter's Fanout Strategy at Scale: the trade-off most designs miss" (fan-out push/pull and the celebrity problem): https://dev.to/gabrielanhaia/twitters-fanout-strategy-at-scale-the-trade-off-most-designs-miss-55oa
- Prior ledger anchors for the inference: Instagram home-feed fan-out (2026-09-04), WhatsApp presence (2026-10-19), WhatsApp delivery receipts (2026-06-15), Netflix Top 10 counting (2026-10-25), on-the-fly image variants and request coalescing (lessons/100).
