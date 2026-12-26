# Instagram Direct: how a DM gets delivered and how "Sent / Delivered / Seen" stays in sync

Date: 2026-12-26
Product: Instagram (Meta)
Feature: Direct message delivery and ordering (the sync layer behind the Sent, Delivered and Seen ticks)

A note on scope. This is not Instagram feed, Stories, Reels or Explore. Those earlier teardowns were all about ranking content. This one is about something smaller and harder to get right: you type "running 10 min late" to one friend, you hit send, and a tiny label underneath tells you whether it left your phone, reached theirs, and got read. That label has to be true even when your train goes into a tunnel, even when your friend has the app closed, and even on New Year's Eve when a billion people press send in the same minute.

A second note. Instagram Direct does not run on its own messaging stack. Meta spent years moving Instagram chat onto the same messaging foundation it built for Messenger (reported in 2019, launched as cross app chat in September 2020, and later unwound for the EU in December 2023 under the Digital Markets Act). So the real engineering sources here are Meta's Messenger write ups. Where a detail is confirmed for Messenger but only inferred for Instagram, this report says so plainly.

---

## 1. The user

Priya is 24, in Pune, standing on a crowded platform. She is meeting a friend, Anjali, for a movie and she is late. She opens Instagram, taps the paper plane icon in the top right, opens the thread with Anjali, and types "running 10 min late, start without me if the trailers finish". She hits send. The train arrives, she steps in, and the signal drops for ninety seconds in the tunnel.

She is not thinking about queues or sequence numbers. She is thinking one thing: did Anjali get that, or is she going to be annoyed standing outside the hall?

## 2. The real problem

Messaging looks simple and is not. The pain lives in three places.

First, trust in the little word under the message. If it says "Delivered" but Anjali never got it, Priya looks flaky. If it says nothing when Anjali actually read it, Priya worries for no reason. The status is a promise, and a wrong promise is worse than no promise.

Second, the tunnel. Priya's phone was offline for ninety seconds. During that time Anjali might have sent three messages back. When Priya's signal returns, she must see exactly those three, in the right order, with none missing and none duplicated. The old, dreaded failure here is the "ghost message": you open the app and a message you never saw is suddenly there, or worse, one is silently gone. Meta has said in public that a whole class of "missing message" bugs used to appear only on app restart, and that killing those bugs was a direct reason they rebuilt the system (At Scale, "Messaging at Scale", 2023).

Third, battery and data. Priya's phone cannot hold the line open to Instagram by shouting "anything new? anything new?" every second. That would cook the battery and burn her mobile data. The connection has to be quiet when nothing is happening and instant when something is.

## 3. The feature in one sentence

Instagram Direct delivers your message to one person or a group, keeps every participant's copy of the conversation in the same order, and reports back an honest Sent, Delivered or Seen state, all while using as little battery and data as it can.

## 4. Jobs to be done

What is Priya really hiring this feature to do?

- "Tell me the truth about whether my message landed." (the ticks)
- "When I come back online, show me what I missed, in order, exactly once." (sync)
- "Do not kill my battery keeping me reachable." (the transport)
- "Let me fire the message and move on, even with one bar of signal." (local first send)
- "Keep the thread identical on my phone, my friend's phone, and the web." (multi device consistency)

## 5. How it works for the user

Priya hits send. The message bubble appears on her screen instantly, before anything has left the phone. Under it, a small state appears and then changes:

- A light clock or "Sending" for the fraction of a second it is still on her device.
- "Sent" once Instagram's servers have it.
- "Delivered" once it has reached Anjali's phone.
- "Seen" (with a tiny version of Anjali's profile photo in newer builds) once Anjali has actually opened the thread.

In the tunnel, the bubble stays on screen with a quiet "Sending" or a retry marker. Nothing is lost from Priya's view. When signal returns, the state catches up on its own, and any replies Anjali sent while Priya was dark slide into place in the right order.

## 6. The actual flow, step by step

1. Priya taps the paper plane, opens the Anjali thread.
2. She types and hits send.
3. The app writes the message into its own local database on the phone first, and paints the bubble from that local copy. This is why it feels instant.
4. The app hands the message to its live connection to Meta's servers. If the connection is down (the tunnel), the message sits in a local outbox and the app retries.
5. The server accepts the message, assigns it a place in the conversation's order, and writes it to durable storage. Priya's "Sent" appears.
6. The server pushes the new message down to Anjali's device over her live connection, or wakes her phone with a push notification if the app is closed. When Anjali's device confirms receipt, Priya's label flips to "Delivered".
7. Anjali opens the thread. Her app sends a small "read" event back up. That event travels the same pipes to Priya, and the label becomes "Seen".
8. Priya was offline in step 4 for part of this. When she comes back, her app tells the server "the last thing I know about is number N", and the server streams her only what came after N.

Every one of those status flips (Sent, Delivered, Seen) is itself just another small update flowing through the same ordered pipe as the message. That is the key idea the next section unpacks.

---

## 7. Under the hood, like the engineer

This is the heart of it. I will separate two problems that people mix up: the transport (how bytes move between phone and server cheaply) and the sync (how both sides agree on what the conversation is and in what order). They are solved by two different pieces.

### 7a. The transport: a persistent MQTT connection, not polling

Confirmed for Messenger, and inherited by Instagram's shared stack. In 2011 the Messenger team (Lucy Zhang and colleagues, built on their earlier Beluga app) adopted MQTT as the always on channel between phone and server (Meta Engineering, "Building Facebook Messenger", 2011). MQTT is a publish and subscribe protocol designed for weak, battery powered devices. The phone opens one long lived connection and keeps it. The server can push down the connection the instant something happens. The phone does not poll.

Why this matters in numbers. Meta's own 2011 material put a single data fetch at about 302 bytes over HTTP versus about 69 bytes over MQTT, and credited the persistent MQTT connection with phone to phone delivery "in the hundreds of milliseconds, rather than multiple seconds" (Meta Engineering, 2011; figures are Meta's own, the byte comparison is an illustrative slide). The reason is simple. HTTP polling pays for a fresh connection and fat headers every time it asks "anything new?". A standing MQTT connection pays that cost once and then sends tiny frames.

Data structure view: the transport is a set of topics. Think of a topic as a named mailbox. Priya's device subscribes to her own mailbox. When a message is addressed to her, the server publishes into that mailbox and the open connection carries it down. Instagram's own 2022 desktop web launch said chat was the first feature on the Instagram website to need a true real time channel, and so was the first primary use of MQTT on the web there (Meta Engineering, "Launching Instagram messaging on desktop", 2022).

For Priya in the tunnel: her MQTT connection drops. The client notices, buffers her outgoing message locally, and reconnects when signal returns. MQTT alone does not guarantee she sees the right history after a gap. That is the sync layer's job.

### 7b. The sync: an ordered per user queue (Iris) with a sequence number

Confirmed for Messenger. Meta built a sync service called Iris (Meta Engineering, "Building mobile first infrastructure for Messenger"; widely summarized, for example on High Scalability's "push based snapshot plus delta" write up). Here is the model.

For each user, the server keeps an ordered queue of updates. An "update" is not only a new message. It is also "Anjali read up to here", "Priya is typing", "this message was deleted". Every update in the queue gets a monotonically increasing number. Call it the sequence id. Think of it as page numbers in a notebook that only ever go up: 1, 2, 3, 4, and never back.

The client stores the highest sequence id it has safely applied. When Priya's phone reconnects after the tunnel, it does not ask for everything. It says "I am at 804, what is after that?". The server reads forward in the queue from 805 and streams exactly those updates. This is the snapshot plus delta model: get one full snapshot the first time, then only ever receive the small deltas after your last known point.

Two pointers, not one. The queue tracks separately how far the live client has been served and how far the data has been written to durable storage. Recent updates go straight from the queue's memory to any online client and to disk at the same time. Roughly the last week of updates lives in the queue's backing store so a returning client can be caught up; older history is read from the main message store (per the Iris write up and its summaries). Meta's stated backing store for this was MySQL on flash with semi synchronous replication, so an acknowledged write is on more than one machine before the user is told "Sent" (Iris write up).

Why a queue with a sequence number, and not just "query the messages table by timestamp"? Three reasons.

- Timestamps collide and clocks drift. Two messages in the same millisecond, or a phone with a wrong clock, break ordering. A single server assigned counter per conversation or per user does not.
- The status flips must be ordered with the messages. "Seen" has to come after the message it refers to. Putting messages and read states in one ordered log makes that automatic. They are the same kind of thing: an update with a number.
- Catch up becomes a range read. "Give me everything after 804" is a cheap forward scan, not a complex query.

The ghost message bug, explained. If the client and server disagree about the sequence, for example the client thinks it is at 804 but the server's queue no longer has 805 to 820 in fast storage (it aged out, or the client's stored position is corrupt), the system cannot safely send a partial delta. The documented escape hatch is a full resync: throw away the local guess, pull a fresh snapshot, and start again (noted in secondary summaries of the sequence scheme). A full resync is correct but expensive, so the system is tuned to avoid needing one. This is the exact bug class Meta said used to show up only on app restart and that the rebuild was meant to end.

### 7c. The client as a database, not a screen (Project LightSpeed and MSYS)

Confirmed. When Meta rebuilt Messenger for iOS in 2020 (Project LightSpeed), they cut the core app code by 84 percent, from more than 1.7 million lines to about 360,000, and shrank the app to roughly a quarter of its former size, with Meta claiming it started about twice as fast (Meta Engineering and about.fb.com, March 2020; the speed figure is Meta's own claim). More than 100 engineers worked on it.

The design choice that matters for us: the phone's source of truth is a local SQLite database, and the UI is drawn from queries against that database. Meta even extended SQLite to run stored procedures, and built a toolkit called CG SQL that compiles a T SQL like language into C that loads into SQLite as a module (Meta Engineering, 2020; summarized by InfoQ and Simon Willison). The sync layer's job is simply to keep that local database correct. The screen is a pure function of the database.

This is MSYS, the messaging sync system Meta started in 2018 (At Scale, "Messaging at Scale", 2023). MSYS is a headless messaging engine. All feature state lives in relational tables that the sync system manages. The UI issues queries and renders the view models that come back. The reason they did this: every new surface (Stories reactions in chat, replies, polls) used to need its own dedicated plumbing, which slowed every launch. With MSYS, a new feature is mostly new tables and new queries, not new sync code. In 2025 Meta began rewriting this shared library from C++ to Rust and said it ships in every Facebook, Messenger, Instagram, Instagram Lite, VR headset and wearable build (Meta Engineering, 2025). So Priya's Instagram DM and a Messenger chat run the same engine.

For Priya: when her message bubble appeared instantly at step 3, it was because the app wrote a row to local SQLite and the UI redrew from that row. The network had not been touched yet. "Local first" is not a trick bolted on. It is the architecture.

### 7d. The scale story at three tiers

The thing that grows here is not a catalog of items to search. It is the number of live connections, the rate of updates per second, and the fan out of a single message to many recipients. Name the tier by that.

Tier 1, a thread with about 1,000 messages and a handful of online friends. Everything is trivial. One SQLite table on each phone, one small queue per user on the server. A catch up after the tunnel is a forward scan of a few rows. You could almost poll and get away with it. At this size the clever parts are over engineering. Ship the simple version.

Tier 2, about 100,000 messages in a busy group and tens of thousands of users online at once. Two things start to hurt. First, you cannot ship the whole history to a phone that opens the thread. Fix: the snapshot is a screenful, newest messages first, and older pages load on demand as the user scrolls up (the same on demand paging Airbnb described for its own messaging sync). Second, polling would now mean tens of thousands of phones each opening fat HTTP requests on a timer. Fix: the persistent MQTT connection, so idle costs almost nothing and the server pushes only real changes. The sequence number delta means a returning phone pulls only what it missed, not the whole group.

Tier 3, 10 million plus concurrent connections and billions of messages a day, with New Year's Eve spikes. Four walls, and the real fixes Meta has described.

- Wall: one shared server cannot hold the queues and connections for everyone. Fix: shard. Each user's queue and connection live on machines responsible for a slice of users. A message from Priya to Anjali is a publish into Anjali's slice. This is horizontal scale by user id.
- Wall: a message to a group of 50 must reach 50 queues. Fix: fan out on write. The server copies the one update into each recipient's ordered queue, each with that recipient's own next sequence number. Each recipient then catches up independently. The sender's single send becomes N enqueues.
- Wall: on New Year's Eve the system cannot deliver everything in time. Fix: shed the low value traffic first. Meta's production engineers have said that under peak load they drop lower priority traffic such as read receipts and pause background jobs like cleaning up old message data, to free CPU for delivering messages people actually typed, at a cost of a few extra milliseconds (IEEE Spectrum, "How Facebook's software engineers prepare Messenger for New Year's Eve", 2018). Their target is delivery in under 100 milliseconds when all is well. Notice which thing gets dropped: the "Seen" tick, not the message. The honest design choice is that a late read receipt is survivable, a lost message is not.
- Wall: a whole data center gets overwhelmed. Fix: move traffic. Meta has said that during a past New Year's Eve one data center struggled with incoming volume and they steered traffic to another (same IEEE Spectrum piece). For context on the raw size, secondhand summaries of that article cite more than 60 billion messages a day across Messenger and WhatsApp combined, and WhatsApp alone reported 63 billion on a single New Year's Eve (treat the combined figure as secondhand).

A subtle Tier 3 failure worth naming: the resync storm. If a server restarts and many clients cannot do a clean delta, they all ask for full snapshots at once, which is the most expensive request, right when the system is weakest. The defense is to keep enough recent queue in fast storage that deltas almost always succeed, and to throttle and stagger the clients that do need a full resync. Avoiding the full resync is the whole point of keeping about a week of updates hot.

---

## 8. The retention and habit mechanic

The ticks are the habit, and they are quietly brilliant at it.

The loop: Priya sends a message and now has an open question in her head, "did she see it?". That question pulls her back to the app to check. Anjali's "Seen" resolves it, often with a reply, which gives Priya a new message to answer. Send, wait, check, reply, repeat. The read receipt manufactures a reason to reopen the app that the message alone would not. This is the same reciprocity pump that powers WhatsApp's blue ticks, and it is strong enough that many people turn read receipts off precisely because they feel the social pressure the loop creates. The pressure is the engagement.

Which metric it moves: retention, strongly, and daily active use. Messaging is the stickiest thing in a social app because it is one to one obligation, not optional browsing. You can skip the feed for a day. You cannot leave a friend's direct question unanswered for a day without a social cost. That is why Meta has spent more than 100 engineers and years of rewrites on this plumbing. A real observed example of how much they weight it: on the single busiest night of the year, they will degrade a visible feature (read receipts) rather than risk the core promise (your message arrives), because keeping the message loop alive is what keeps people coming back.

## 9. The lesson for Rare.lab

Rare.lab is a node based shader editor that compiles to shippable code, plus an embeddable runtime. The DM sync model maps onto it almost one to one, and the mapping is about performance.

The core move to steal: a monotonic revision number plus snapshot and delta, instead of resending or recomputing the whole thing. In Instagram, the phone says "I am at 804, what changed?" and gets only the delta. In Rare.lab, give every shader document a single monotonically increasing revision counter. When a node changes, bump it. A collaborating editor, a preview pane, or the embedded runtime holds its own last applied revision and asks "what changed since my revision?". The server, or the compiler, returns only the nodes whose inputs actually changed. Recompile and re-render only those. The full graph recompile is your "full resync": correct, expensive, and a last resort, not the normal path. Keep enough recent edit history hot so a reconnecting client almost never needs it.

The second move: degrade the cheap thing first, never the core thing. Messenger drops read receipts before it drops messages on New Year's Eve. In Rare.lab, when the frame budget is tight or many collaborators flood the document, drop the low value updates first: other people's cursor presence, live thumbnails, non visible node previews. Never drop or delay the actual edit that changes the compiled output, and never let a presence update steal a frame from the running shader. Classify every update as "core" (an edit to the graph) or "ambient" (presence, hints) at the source, so shedding under load is a flag check, not a scramble.

The third move: local first, with the client as the source of truth. LightSpeed drew the UI from a local database and let sync reconcile in the background, which is why the bubble appears instantly. In Rare.lab, apply an edit to the local graph and repaint the preview immediately from local state, then reconcile with collaborators and the server behind the scenes. The editor should never block a repaint waiting for the network, exactly as Priya's bubble never waited for the tunnel to clear.

One line: give the shader document a monotonic revision counter and sync by delta not by whole graph, recompile only the nodes that changed, shed ambient updates before edits when the frame budget is tight, and always repaint from local state first so the network is never in the render path.

---

## Sources

- Meta Engineering, "Building Facebook Messenger" (2011), MQTT adoption, persistent connection, hundreds of milliseconds delivery: https://engineering.fb.com/2011/08/12/production-engineering/building-facebook-messenger/
- Meta Engineering, "Building mobile first infrastructure for Messenger" (Iris sync, ordered queue, snapshot plus delta, MySQL on flash, 40 percent data reduction, 20 percent fewer send failures): https://engineering.fb.com/production-engineering/building-mobile-first-infrastructure-for-messenger/
- High Scalability, summary of Facebook's push based snapshot plus delta model with Iris: https://highscalability.com/facebook-mobile-drops-pull-for-push-based-snapshot-delta-mod/
- Meta Engineering / about.fb.com, Project LightSpeed, Messenger iOS rewrite (84 percent code reduction, quarter the size, twice as fast, SQLite stored procedures, CG SQL): https://about.fb.com/news/2020/03/faster-smaller-simpler-messenger/ and https://engineering.fb.com/2020/03/02/data-infrastructure/messenger/
- InfoQ, "Facebook Messenger Rewrite" (CG SQL, SQLite extension details): https://infoq.com/news/2020/03/facebook-messenger-rewrite
- At Scale, "Messaging at Scale" (MSYS, headless messaging engine, relational tables, missing message bug class, 2023): https://atscaleconference.com/messaging-at-scale/
- Meta Engineering, "Launching Instagram messaging on desktop" (first primary web use of MQTT for Instagram chat, 2022): https://engineering.fb.com/2022/07/26/web/launching-instagram-messaging-on-desktop/
- Meta Engineering, "An inside look at Meta's transition from C++ to Rust on mobile" (2025 rewrite of the shared messaging library across Messenger, Facebook, Instagram, IG Lite, VR, wearables): https://engineering.fb.com/2025/07/01/developer-tools/an-inside-look-at-metas-transition-from-c-to-rust-on-mobile/
- IEEE Spectrum, "How Facebook's software engineers prepare Messenger for New Year's Eve" (sub 100 ms target, dropping read receipts and pausing cleanup under load, data center traffic steering, 2018): https://spectrum.ieee.org/how-facebooks-software-engineers-prepare-messenger-for-new-years-eve
- Fortune, Instagram and Messenger cross app chat launch (Sept 2020) and the earlier rebuild of Instagram chat on Messenger technology (2019): https://fortune.com/2020/09/30/instagram-messenger-facebook-update-message-across-apps-interoperability/
