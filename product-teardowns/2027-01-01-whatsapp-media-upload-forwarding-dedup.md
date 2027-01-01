# WhatsApp: media upload and the "forward without re-uploading" trick

Date: 2027-01-01
Product: WhatsApp
Feature: Media upload plus content-addressed forwarding (forward a photo or video and it is never uploaded again)

---

## 1. The user

Meet Arjun. He is 34, lives in Pune, and it is the night of an India cricket
match. Rohit Sharma just hit a huge six and someone in Arjun's "Sharma Family"
group posts a 3 MB clip of it. Arjun watches it, laughs, and wants his college
group and his office group to see it too. He long-presses the video, taps
forward, picks both groups, and sends.

At the same minute, across the country, a few lakh other people are doing the
exact same thing with the exact same clip. And every single morning Arjun's
uncle sends the same 200 KB "Good Morning" photo of a rose with dew on it, the
kind that famously filled up so many Indian phones that Google and the
Washington Street press wrote about storage running out.

Arjun is not thinking about any of this. He taps forward, he sees the clip
appear in the other groups almost instantly, and he moves on.

## 2. The real problem

Here is the honest version of the pain, the one a friend would tell you.

Sending a photo or a video over a phone network is slow and expensive. Arjun is
on mobile data. Uploading a 3 MB video from a phone in Pune can take five to
fifteen seconds on a bad evening signal, and it eats his data pack. If WhatsApp
made him upload that same 3 MB clip once for the family group and then again for
the college group and again for the office group, that is 9 MB off his pack and
half a minute of spinning progress bars, for a clip he did not even make.

Now multiply. That one cricket clip is being forwarded by lakhs of people at
once. If every forward re-uploaded the bytes, WhatsApp would be ingesting the
same video millions of times in an hour. That is millions of times the
bandwidth into their servers, and millions of identical copies sitting on disk,
all for one six.

The real problem has two faces. For Arjun: do not make me pay data and time to
re-send something that is already on your servers. For WhatsApp: do not let one
viral clip turn into millions of duplicate uploads and copies.

## 3. The feature in one sentence

When you forward a photo, video, or document you already received, WhatsApp
sends a tiny pointer to the copy already sitting on its servers instead of
uploading the bytes again.

## 4. Jobs to be done

What is Arjun really hiring this feature to do?

- "Let me pass this cricket clip along instantly without waiting on another
  upload." Speed.
- "Do not burn my data pack re-sending bytes that already left my phone once."
  Cost.
- "Let me forward to five groups in one tap and have all of them get it fast."
  Reach without friction.

What is WhatsApp hiring it to do, on its side?

- "Do not ingest the same viral video a million times in an hour." Bandwidth.
- "Do not store a million identical copies of one Good Morning rose." Storage.
- "Keep all of this working while the server can never see what the media
  actually is, because it is end to end encrypted." Privacy plus scale at the
  same time.

## 5. How it works for the user

The visible experience is almost nothing, and that is the point.

When Arjun first received the cricket clip, there was a small download step: a
blurred thumbnail with a download arrow, and when he tapped it the video filled
in. That download pulled the encrypted bytes from WhatsApp's servers to his
phone.

When Arjun forwards that clip, there is no upload bar at all. He taps forward,
picks "College 2012" and "Work Squad," taps send, and the video shows up in both
almost immediately with a little "Forwarded" label above it. No progress
spinner. No data cost worth noticing.

Compare that to when Arjun shoots his own video on his camera and sends it for
the first time. Then he does see the upload bar fill, because those bytes have
never touched WhatsApp's servers before. The difference in feel between "my own
new video" (upload bar) and "a forward" (instant) is the feature, made visible.

If the clip has been passed around a lot, Arjun also sees a double arrow and the
words "Forwarded many times." That is WhatsApp quietly telling him this has
traveled far, a safety nudge we will come back to.

## 6. The actual flow, step by step

Let us walk the real clip, tap by tap.

First send (the person who made the clip, call her Meera):

1. Meera records a 3 MB video.
2. Her phone generates a fresh random key just for this file.
3. Her phone encrypts the video with that key.
4. Her phone uploads the encrypted blob to WhatsApp's media servers. She sees an
   upload bar.
5. The server stores the encrypted blob and hands back a URL (a path to that
   blob).
6. Meera's phone sends the family group a normal chat message. That message is
   tiny. It carries the URL, the key, the file size, and a couple of hashes. The
   message itself is end to end encrypted to the group.

Arjun receives it:

7. Arjun's phone gets the tiny message, reads the URL, downloads the encrypted
   blob, and uses the key inside the message to decrypt it. He sees the six.

Arjun forwards it:

8. Arjun long-presses, taps forward, selects College and Work groups.
9. His phone does NOT re-encrypt and does NOT re-upload. It already holds the
   same URL, key, and hashes from the message Meera sent.
10. His phone sends College and Work each a tiny new chat message that carries
    the same URL, the same key, the same hashes, plus a "forwarded" flag.
11. The people in College and Work download the same encrypted blob from the
    same URL and decrypt it with the same key.

The 3 MB never left Arjun's phone. Only a few hundred bytes of pointer did, once
per destination group. That is the whole magic.

## 7. Under the hood, like the engineer

This is the heart of it. Two separate problems are solved together: keep media
private (end to end encrypted, server never sees the content) and keep media
cheap at planet scale (do not move or store the same bytes twice). Those two
goals fight each other, and the way WhatsApp resolves the fight is the
interesting part.

### The media envelope (confirmed from the WhatsApp Encryption whitepaper and open client libraries)

When a phone sends a brand new photo or video, it does this, and these numbers
are confirmed by the published whitepaper and by open source clients like
whatsmeow and Baileys that implement the same wire format:

1. Generate a random 32 byte `mediaKey`. One per upload. Not your identity key,
   not the chat key. Just a throwaway key for this one file.
2. Expand that 32 byte key into 112 bytes using HKDF-SHA256, with no salt and an
   "info" string that names the media type. The real strings are literally
   "WhatsApp Image Keys", "WhatsApp Video Keys", "WhatsApp Audio Keys", and
   "WhatsApp Document Keys". Only the first 80 bytes are used, split into:
   - bytes 0 to 15: a 16 byte IV
   - bytes 16 to 47: a 32 byte AES-256 cipher key
   - bytes 48 to 79: a 32 byte HMAC key
3. Encrypt the file bytes with AES-256 in CBC mode with PKCS#7 padding.
4. Compute an HMAC-SHA256 over the IV plus the ciphertext and keep the first 10
   bytes. Append those 10 bytes to the ciphertext. That is the integrity tag.
5. Compute two SHA-256 digests: `fileSha256` over the original plaintext file,
   and `fileEncSha256` over the encrypted blob (ciphertext plus the 10 byte tag).

That encrypted blob is what gets uploaded to the media servers. The server
receives ciphertext and nothing else. It never gets the `mediaKey`, so it can
never decrypt the cricket clip or the Good Morning rose. It is storing noise it
cannot read.

The tiny chat message that then goes to the group carries, inside the normal end
to end encrypted channel: the `url` (also called directPath) of the blob, the
`mediaKey`, the `mimetype`, the `fileLength`, the `fileSha256`, the
`fileEncSha256`, width, height, and a thumbnail. For a 3 MB video this message
is a few hundred bytes. That size gap, a few hundred bytes versus 3 MB, is the
entire lever the forwarding trick pulls on.

### Why forwarding reuses the blob (confirmed behavior, inferred mechanism)

Confirmed by WhatsApp's own help pages: "When you forward media, documents,
locations, or contacts, you don't have to upload them again." That is the
product promise in their words.

Here is the mechanism, labeled as inference because WhatsApp has not published
the server internals, but it follows directly from the wire format above and is
how every open client does it:

When Arjun forwards, his phone already holds the full envelope from Meera's
message: the same `url`, the same `mediaKey`, the same `fileEncSha256`. To
forward, his phone just builds a new tiny message to the College and Work groups
reusing those exact values and setting the forwarded flag. The recipients hit
the same `url` and decrypt with the same `mediaKey`. Nothing re-encrypts,
nothing re-uploads.

So the real data structure on the server is a content-addressed blob store. The
key is the `fileEncSha256` (or a server id derived from it), and the value is the
one encrypted blob. Think of it as one giant hash map:

```
fileEncSha256  ->  encrypted blob bytes (+ reference info, TTL)
```

A hash map is exactly right here. The only question the server ever asks is "do
I already have the blob with this exact content hash, yes or no," and "give me
the blob at this id." Both are O(1) average lookups by key. There is no range
scan, no ordering, no join. A hash map (in practice a distributed key value
store, sharded by the hash) is the natural fit. A B-tree or sorted index would
buy nothing because nobody ever asks for "blobs near this one."

### The sharp nugget: end to end encryption makes cross-user dedup impossible, so only the forward chain dedupes

This is the subtle part most write-ups miss, and it is the most important
engineering fact here.

You might think WhatsApp dedups the Good Morning rose across the whole planet:
one rose JPEG, stored once, referenced by everyone. It does not, and it cannot.

Remember step 1: every new upload generates a fresh random 32 byte `mediaKey`.
If Arjun's uncle and ten thousand other uncles each pick the same rose photo
from their gallery and send it as a new upload, each phone rolls a different
random key, so each encrypts the identical rose into a completely different
ciphertext with a different `fileEncSha256`. To the server those are ten
thousand unrelated blobs of noise. The server cannot see that the plaintext is
the same rose, because it never has the plaintext or the keys. End to end
encryption is doing its job, and a side effect is that global dedup of identical
content is off the table.

Dedup only works down a forward chain, where the same original envelope
(same key, same hash) is passed hand to hand. One person uploads the cricket six
once. A few lakh forwards all point at that single blob, because they are all
reusing Meera's original `mediaKey` and `url`. That is the dedup that scales.
Ten thousand independent fresh uploads of the same rose are ten thousand blobs.

This is a clean real world trade. WhatsApp chose privacy (random per file keys,
server sees only ciphertext) and accepted that it gives up content dedup across
users. It bought back most of the savings where it matters most, the viral
forward, because virality travels as a chain that reuses one envelope. The thing
that actually goes viral (one clip forwarded a million times) dedups beautifully.
The thing that does not (everyone independently re-sending a meme from their own
gallery) does not dedup, but that traffic is spread across many senders and many
moments, so it hurts less.

### The scale story at three tiers

The thing that grows is the number of media blobs stored and the number of times
a hot blob is fetched. Walk it up.

Tier 1, about 1,000 media objects (a small chat app, or WhatsApp in 2009):
Just upload every file and store every file. Do not even bother with dedup. A
single server with a disk holds it. If two people forward the same photo and you
happen to store it twice, who cares, it is two copies of a 200 KB file. Building
a content-addressed store here would be wasted effort. Keep it dumb.

Tier 2, about 100,000 media objects with some popular ones (a growing app):
Now the cricket clip problem shows up. One blob gets fetched by thousands of
recipients in minutes, and naive forwarding would re-ingest it thousands of
times. Two fixes appear, both forced by the numbers:
- Content-address the store. Key each blob by its `fileEncSha256` so a forward
  that reuses the envelope resolves to the existing blob instead of a new
  upload. This is the moment the hash map store earns its keep.
- Put a CDN in front. A viral blob is fetched by thousands of phones, so cache
  it at edge locations near the users. The origin serves it once per edge, not
  once per phone. At this tier a cache hit rate on hot blobs turns a thousand
  origin reads into a handful.

Tier 3, 10 million plus, really billions (WhatsApp today, past 100 billion
messages a day as Meta announced, a large slice of which carry media):
Everything becomes about spreading load and throwing away what nobody wants.
- Shard the blob store by the hash. The `fileEncSha256` is effectively random,
  so hashing it to pick a shard spreads blobs evenly across thousands of storage
  nodes with no hot shard. This is the payoff of keying by content hash: the key
  is already a uniform random value, perfect for sharding.
- Lean hard on the CDN. On the night of a World Cup final, one six clip is
  requested by lakhs of phones in the same ten minutes. Served from origin that
  is a meltdown. Served from edge caches it is one origin fetch per edge POP,
  then pure edge delivery. The content-addressed id doubles as the cache key,
  and because the id is a hash of immutable bytes, the cached copy can never be
  stale. Immutable content plus hash keys is the ideal CDN case.
- Expire aggressively with a TTL, and re-upload on demand. WhatsApp does not
  keep every blob forever. Encrypted media blobs live on the server for a limited
  window (widely understood to be on the order of weeks). If someone tries to
  forward or download a blob that has aged out, the sender's phone, which still
  has the plaintext, re-encrypts and re-uploads it on the spot. This is why you
  sometimes cannot forward an old media message if the original sender's phone is
  gone: the blob expired and nobody can recreate it. TTL plus re-upload keeps
  storage bounded. You are not paying to store a year of dead Good Morning roses.
- Reference the blob, count or time it out, never block the forward on an upload.

What breaks at the jump to the next tier, each time, is the assumption from the
tier below. At tier 1 the assumption "just store every copy" breaks on storage
and ingest bandwidth, fixed by content-addressing. At tier 2 the assumption
"origin can serve the reads" breaks on a viral fetch storm, fixed by the CDN and
hash-keyed caching. At tier 3 the assumption "one big store" breaks on a single
hot shard and on unbounded growth, fixed by hash sharding and TTL expiry with
re-upload. The spine that never changes: move the heavy bytes as few times as
possible, address them by their content so duplicates collapse for free, and
push the reads to the edge.

## 8. The retention and habit mechanic

Forwarding is WhatsApp's organic growth and engagement engine, and it is the
rare case where the company deliberately throttled its own most viral loop.

The loop, when unrestrained: you get something funny or shocking, you forward it
in two taps to five groups, each group has people who forward it onward, and the
content races across the graph. Every forward is a send, sends are the heartbeat
of daily engagement, and zero friction (no upload wait, thanks to the feature
above) is what keeps the loop spinning. The metric it moves is engagement and
retention, daily active sends, not revenue (WhatsApp barely monetizes chat).

The real observed example is the dark side of that loop and WhatsApp's response.
In 2018 in India, viral forwarded videos and rumors on WhatsApp were linked to
mob violence. WhatsApp responded by throttling the very feature that made
forwarding frictionless:

- July 2018: in India, forwarding was limited to 5 chats at a time (down from
  around 256), and a "Forwarded" label was added.
- January 2019: the 5 chat limit went global.
- April 2020, during COVID, messages already marked "Forwarded many times" (sent
  through a chain of 5 or more) were limited to 1 chat at a time. WhatsApp
  reported this cut the spread of highly forwarded messages by about 70 percent.

That 70 percent number is the mechanic laid bare. Forwarding with no friction is
so powerful a loop that removing a little friction from the most-forwarded
messages cut their spread by two thirds. The feature's pull is enormous, which is
exactly why WhatsApp had to build brakes (labels, limits, the "forwarded many
times" double arrow) into it. The habit is real: people forward reflexively, the
way Arjun did with the cricket clip, and the product leans on that reflex for its
daily pulse while fencing it for safety.

## 9. The lesson for Rare.lab

Build a content-addressed asset store for compiled effects, and make "reuse"
mean "splice a pointer, never re-ship the bytes."

Concretely:

1. Hash every compiled artifact by its content. When a node, a subgraph, a
   texture, or a whole compiled shader is produced, take a SHA-256 of its
   canonical bytes and use that hash as its id in the store. Identical artifacts
   collapse to one entry automatically, the same way the cricket clip collapses
   to one blob. If a creator drops the same noise texture or the same Fresnel
   subgraph into ten scenes, you store and ship it once and reference it ten
   times. In the embeddable runtime bundle, this is the difference between a
   10 MB download and a 1 MB one.

2. Learn from WhatsApp's mistake-that-was-actually-a-choice: do NOT put a random
   per-item key between your content and its hash if you want cross-project
   dedup. WhatsApp's fresh-random `mediaKey` per upload is what kills global
   dedup of the identical rose. For Rare.lab, you usually want the opposite, so
   canonicalize the artifact first (stable ordering of nodes, normalized
   whitespace and constants, deterministic compile output) and hash THAT, so the
   same effect authored twice by two creators produces the same hash and dedups.
   Determinism in your compiler is what unlocks dedup in your store. Reserve the
   random-key, no-dedup behavior only for assets a user marks private.

3. Make the hash the CDN cache key, and make artifacts immutable. Because the id
   is a hash of fixed bytes, a cached copy can never be stale, so the embeddable
   runtime can cache forever and fetch a shared effect from the edge, not your
   origin. On a spike (a popular template everyone forks in one hour, your
   version of the World Cup six), hash-keyed edge caching turns a fetch storm
   into one origin read per POP.

4. Copy the "forward is a pointer, not an upload" reflex into the editor. When a
   user duplicates a node graph, forks a template, or embeds the same effect in
   many places, the operation should write a reference to the existing artifact,
   not recompile and re-store it. The expensive bytes move as few times as
   possible. That is the single habit, learned from WhatsApp, that keeps both the
   editor snappy and the shipped runtime small.

One line: address every compiled effect by a deterministic content hash, store
and ship each unique artifact exactly once, and make duplicate, fork, and embed
all resolve to a pointer, so the heavy bytes are produced and moved once no
matter how viral a template gets.

---

## Sources

- WhatsApp, "About forwarding limits" and "How to forward messages" help pages
  (confirms forwarding does not re-upload media, the "Forwarded" and "Forwarded
  many times" labels, and the 5 chat forward limit):
  https://faq.whatsapp.com/1053543185312573 and
  https://faq.whatsapp.com/453914586839706
- WhatsApp blog, "More changes to forwarding" (April 2020, the 1 chat limit on
  highly forwarded messages and the reported ~70% reduction):
  https://blog.whatsapp.com/more-changes-to-forwarding
- WhatsApp Encryption Overview, Technical white paper (media is end to end
  encrypted, random per file key, key travels in the message, encrypted blob on
  the server):
  https://www.whatsapp.com/security (mirror copy consulted:
  https://ftp.kr-labs.com.ua/books/384251896_820338303082371_8514785982310046047_n.pdf )
- whatscore media package docs, a Go implementation of the WhatsApp media wire
  format (exact crypto: 32 byte mediaKey, HKDF-SHA256 with "WhatsApp Image/Video/
  Audio/Document Keys" info strings, 112 byte expansion, 16 byte IV + 32 byte
  AES-256 key + 32 byte MAC key, AES-256-CBC + PKCS#7, HMAC-SHA256 truncated to
  10 bytes, fileSha256):
  https://pkg.go.dev/github.com/angga0x3/whatscore/protocol/media
- robertdavidgraham/whats-dec, WhatsApp end to end media decryptor (download URL
  and media key fields, decryption path):
  https://github.com/robertdavidgraham/whats-dec
- "How to decrypt WhatsApp end-to-end media files," Security Boulevard (walks the
  media key expansion and AES-CBC + HMAC scheme):
  https://securityboulevard.com/2020/01/how-to-decrypt-whatsapp-end-to-end-media-files/
- KodeKloud system design note, "How WhatsApp Shares Media" (secondary source,
  describes the separate ciphertext blob store and blob reuse on forward; used
  only as corroboration, labeled inference in the report):
  https://notes.kodekloud.com/docs/DevOps-Interview-Questions-and-Answers-Scenario-Based-Prep/System-Design/How-WhatsApp-Shares-Media/page

Note on fact vs inference: the media crypto (keys, ciphers, hashes, message
fields) and the "forwarding does not re-upload" behavior are confirmed by
WhatsApp's whitepaper, WhatsApp's help pages, and open client libraries. The
server-side picture (content-addressed store keyed by fileEncSha256, hash
sharding, CDN edge caching, TTL expiry with on-demand re-upload) is inference:
it is the standard way this class of problem is solved and it follows directly
from the confirmed wire format, but WhatsApp has not published its media server
internals.
