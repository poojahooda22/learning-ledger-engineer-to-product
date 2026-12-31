# Google Search: query serving (how the matching pages are fetched from a sharded index in a fraction of a second)

Date: 2026-12-31
Product: Google Search
Feature: Query serving, the retrieval step. Given a query that has already been understood, how
does Google pull the matching set of pages out of an inverted index that is spread across thousands
of machines, and do it in a fraction of a second. This is NOT crawling and index building
(2026-09-08, that writes the index), and NOT core ranking (2026-10-10, that orders the matches once
you have them). This is the machine in the middle: the scatter to the shards, the gather of
candidates, and the fight against the slowest machine in the fan-out.

A note on sourcing before we start. In this cloud session the fetcher could not open pages, so
every source here was read through search excerpts, not full text, and I say where a number is a
direct quote and where it is my inference. The spine of this teardown is three real primary sources:
the 2003 IEEE Micro paper "Web Search for a Planet: The Google Cluster Architecture" by Barroso,
Dean and Holzle; Jeff Dean's WSDM 2009 keynote "Challenges in Building Large-Scale Information
Retrieval Systems" and his related lecture decks; and the 2013 CACM paper "The Tail at Scale" by
Dean and Barroso. Where I describe today's exact internals I flag it as inference, because Google
has not published the current serving stack in detail.

This teardown sits between two earlier ones. Crawling and indexing (2026-09-08) is the story of who
wrote the posting lists. Core ranking (2026-10-10) is the story of how the top matches get ordered
by over 200 signals. Both of those point at the piece in between and skip past it. That piece is
retrieval, and it is what breaks first when the index grows.

---

## 1. The user

Meet Karan. It is 9:40pm, he is on the sofa, phone in hand, and his old earbuds just died mid song.
He types into the Google box:

> best wireless earbuds under 3000

He is in India, so by "3000" he means rupees. He has never typed that exact phrase. He is not
going to wait. He expects a page of results before he has finished putting the phone down to pick
up his chai. If the little grey line under the search box says "About 48,00,00,000 results (0.52
seconds)", he will not even read it. He only notices time when it is missing.

The second user is the system's own worst case: a person on a sale night, one of a few lakh people
all searching within the same minute, many for the same thing. Google does not get to be slow for
Karan just because the other lakh showed up. The feature's whole job is to make the number of pages
in the index, and the number of people searching, both invisible to Karan.

---

## 2. The real problem

The honest version of the problem, said like a friend: there are hundreds of billions of web pages,
and Karan wants the handful that match four words, and he wants them now.

Google's own "How Search Works" page says the index holds hundreds of billions of pages and is well
over 100,000,000 gigabytes in size. That is not a number you scan. You cannot line up 100 million
gigabytes and check each page against "best wireless earbuds under 3000". Reading the whole index
once per query, even at memory speed, would take minutes to hours. Karan gives you about half a
second before he feels it, and a bit more before he leaves.

So the real problem is not ranking yet. It is far simpler and far harder: find the small set of
pages that even contain these words, out of hundreds of billions, before Karan notices. Only after
you have that small set does ordering it (core ranking) make any sense. Matching and ranking are two
different halves. This report is the first half.

---

## 3. The feature in one sentence

Query serving fans one query out across thousands of machines that each hold a slice of the index,
asks every slice for its best matches in parallel, and merges the slivers back into one candidate
list, fast enough that the pages being searched might as well not exist for the person waiting.

---

## 4. Jobs to be done

What is Karan really hiring this feature to do.

- "Give me the answer before I feel the wait." The job is speed first. A perfect result at 4 seconds
  loses to a good result at 0.4 seconds. He is hiring retrieval to hide the size of the web.
- "Do not choke when everyone else is searching too." On a cricket final night, lakhs of people type
  "ind vs aus score" in the same few seconds. Karan still wants his earbuds answer fast. He is hiring
  the system to make other people's load invisible to him.
- "Do not go blank when a machine dies." Thousands of machines means some are always broken. He is
  hiring retrieval to never show him an error page just because one slice of the index crashed.

The metric this feature owns is latency, specifically tail latency, the slow end of the
distribution. Not the average. The average is easy. The 99th percentile is the whole game, and
section 7 is mostly about why.

---

## 5. How it works for the user

From Karan's seat it is almost nothing. He types four words. Before he finishes lowering the phone,
a page of blue links is there, each with a title, a green web address, and two lines of grey text
that quote his words back to him. At the top of the list, under the box, a faint line: "About
48,00,00,000 results (0.52 seconds)."

That 0.52 seconds is the only trace of everything below. He will never see that his query touched a
thousand machines. He will never see that one of them was slow and got abandoned. He sees a page, as
if Google had the answer sitting in a drawer.

The two lines of grey text matter here. "best wireless earbuds under 3000" shows up bolded inside
each snippet. That snippet is not stored. It is cut fresh, per query, from the matched page, because
the words to bold depend on what Karan typed. Hold that thought. It is the reason the serving path
has two stages, not one.

---

## 6. The actual flow, step by step

1. Karan types "best wireless earbuds under 3000" and hits enter.
2. His phone sends the raw query to the nearest Google front end. Nothing is computed on the phone.
   The phone's only job is to send four words and draw the page that comes back. The sorting does not
   happen on the phone. It never could. The index is not on the phone.
3. The front end (the old papers call it the Google Web Server) hands the query to the query
   understanding layer, which has already been torn down elsewhere: spell correction (2026-07-05)
   checks "earbuds", autocomplete (2026-06-16) was done while he typed, synonyms expand "earbuds" to
   also mean "earphones". Out comes a cleaned, expanded query.
4. The front end scatters that query to the index serving tree. This is the heart of it, and the
   next section lives here.
5. Every slice of the index answers with its own best few matching page IDs and a cheap score.
6. The front end gathers those slivers and merges them into one candidate list, maybe a few thousand
   page IDs deep. This candidate list is what core ranking (2026-10-10) then orders with the heavy
   signals.
7. For the top results only, a second fan-out goes to the document servers to cut the title, the web
   address, and the two line snippet with Karan's words bolded.
8. The front end assembles the HTML and sends one page back. Total budget, a few hundred
   milliseconds. The "0.52 seconds" is printed from the real elapsed time.

Notice step 5 and step 7 are two separate fan-outs. First you find which pages match (cheap, needs
the whole index). Then you dress up only the ten or twenty you will show (expensive per page, needs
the page's text, but only for a few pages). The 2003 cluster paper describes exactly this split:
phase one, the index servers return an ordered list of document IDs; phase two, the document servers
turn those IDs into titles, web addresses, and query specific summaries. Doing it in one pass would
mean cutting snippets for every one of the hundreds of thousands of matches. You only cut the ones a
human will actually see.

---

## 7. Under the hood, like the engineer

This is the long section, because retrieval is where the interesting fights are.

### The data structure: the inverted index, and why

Start with the one data structure the whole thing is built on: the inverted index. The crawling and
indexing teardown (2026-09-08) is the story of how it gets written. Here is what it is and why
retrieval needs it.

A normal (forward) index maps a page to the words on it: page 91823 contains {"best", "wireless",
"earbuds", "boat", "review", ...}. That is the wrong way round for search. Karan gives you words and
wants pages. So you invert it. The inverted index maps a word to the sorted list of pages that
contain it:

    "earbuds"  -> [1180, 4471, 91823, 91824, 220150, ...]   (sorted page IDs)
    "wireless" -> [77, 4471, 91823, 560012, ...]
    "best"     -> [12, 77, 91823, ...]
    "3000"     -> [91823, 88, 501, ...]

Each of those lists is called a posting list. It is just a sorted array of integers, the IDs of
pages that contain that word. For a common word like "best" the posting list is billions of entries
long. For "earbuds" it is far shorter.

Why sorted arrays and not, say, a hash set per word. Two reasons, and both are about the query.
First, to answer "best AND wireless AND earbuds AND under 3000" you need pages that appear on all
four lists. Intersecting sorted lists is a merge: walk all four at once, advance the pointer that is
behind, emit IDs that line up on all four. That is linear in the list lengths and touches memory in
order, which a CPU loves. A hash set would not let you walk in order or skip. Second, sorted integer
lists compress beautifully, which matters enormously at scale (below).

To make the intersection skip faster, posting lists carry skip pointers: every so often, a marker
that says "the next 128 IDs are all below 90000, jump past them if you are looking for 91823". So
intersecting "best" (billions long) with "earbuds" (short) does not read all of "best". It skips
through it, landing only near the IDs that "earbuds" actually has. (Skip pointers are standard
inverted index practice; I am inferring Google uses them, not quoting it, but it is the obvious and
documented way this class of problem is solved.)

### Compression: why the index lives in RAM, encoded

A posting list is a sorted list of page IDs. Sorted means the gaps between neighbours are small. So
you do not store the IDs, you store the gaps (deltas): [1180, 4471, 91823] becomes [1180, +3291,
+87352]. Small numbers. Small numbers compress.

Jeff Dean's WSDM 2009 keynote gives the exact trick Google used, called group varint. Instead of
one continuation bit per byte (the old variable length integer scheme), you take four integers at a
time and put their four byte lengths into a single prefix byte, two bits each. Then the four numbers'
bytes follow. The decoder reads the one prefix byte, uses it as an index into a 256 entry lookup
table, and knows immediately how to slice the next few bytes into four integers. Dean's own slides
give the payoff: plain varint decodes about 180 million numbers per second, group varint about 400
million per second. Same data, a bit more than twice the speed, because you stopped branching on a
continuation bit for every single byte.

Why does decode speed matter this much. Because the index is in memory, not on disk. The reason to
compress is not to save disk. It is to fit more of the index in RAM and to move fewer bytes from RAM
to the CPU. When the whole index is in memory across the fleet, the bottleneck is how fast the CPU
can turn bytes back into integers. That is why Google cared about 180 vs 400 million numbers per
second. Group varint is the kind of optimization that only makes sense once you have already won the
bigger fight of getting the index into RAM.

### The matching half vs the ranking half

Be precise about the two halves, because people blur them.

Matching (this teardown): intersect the posting lists, get the set of pages that contain the words.
For "best wireless earbuds under 3000" that set might be a few hundred thousand pages. Matching is
cheap per page and uses a cheap score (how often the words appear, are they close together, a
precomputed quality score like PageRank from 2026-07-18). Matching's job is to go from hundreds of
billions down to a few thousand good candidates.

Ranking (the 2026-10-10 teardown): take those few thousand candidates and order them with the
expensive signals, the deep models, Navboost, freshness, all 200 plus factors. Ranking is expensive
per page but only runs on a few thousand, not hundreds of billions.

The split exists because you cannot afford to run the expensive ranker on every page that contains
"best". You run cheap matching on everything, then expensive ranking on the survivors. Retrieval is
the cheap funnel that makes ranking affordable.

### Where the sorting happens: server side, in a serving tree

The sort does not happen on Karan's phone, and it does not happen on one giant machine either. The
index is sharded: split into thousands of pieces. The 2003 cluster paper and Dean's keynotes are
clear that Google partitions the index by document, and has done so since 1997. Shard 1 holds the
full inverted index for pages 0 to N, shard 2 for the next block of pages, and so on. Each shard is a
small, self contained search engine over its slice of the web.

So a query runs as a scatter and a gather, arranged as a tree:

    front end
       |
     root
      /|\
   parent parent parent        (fan out)
    /|\    /|\    /|\
  leaf leaf leaf ... leaf       (thousands of leaves, each an index shard)

The 2004 era serving tree decks describe this root, parent, leaf shape. Here is the walk for Karan's
query:

1. The root gets "best wireless earbuds under 3000" and scatters it down to every leaf. One query in,
   thousands of copies out, one per shard.
2. Each leaf intersects the posting lists within its own slice of pages, scores its matches cheaply,
   and keeps only its own top few (say its best 20). A leaf that holds no matching earbuds pages
   returns nothing. A leaf holding boAt and Boult review pages returns its best 20 IDs and scores.
3. The results flow back up. Parents merge their children's top 20s into a top 20 of their subtree.
   The root merges the parents into one global candidate list. This is a classic merge of sorted
   lists, done at each level, so no single machine ever sorts hundreds of thousands of items.
4. Only now does the heavy ranker run on the merged candidates, and only then does the second fan out
   to document servers cut snippets for the final ten.

Two different axes of multiplication, do not confuse them:

- Sharding (split by document) is for latency and index size. More shards means each leaf searches
  fewer pages, so each leaf is faster, and the index as a whole can be bigger than any one machine.
  The cluster paper makes a sharp point here: the raw CPU speed of an index server does not directly
  limit search performance, because you can always add more shards to make each leaf's slice smaller.
  Latency is a function of slice size, and slice size is a knob.
- Replication (copy each shard many times) is for throughput and survival. On cricket final night you
  do not make the index bigger, you make more copies of each shard so more queries can hit the same
  slice at once. And if one replica of a shard dies, the load balancer, per the cluster paper, simply
  stops sending it queries and uses another copy. Karan never sees the dead machine.

### The scale story, three tiers

Tier one, 1,000 pages. There is no story. One machine, one posting list per word in RAM, intersect,
sort, done in microseconds. A laptop does this. This is a library catalogue. Nobody shards 1,000
pages, and if you try, you have added network hops to save nothing.

Tier two, 100,000 pages. Still one machine, but now you care about the structure. You build a real
inverted index, you compress posting lists, you add skip pointers so "best" does not get fully
scanned. Query time is milliseconds. This is a big e commerce catalogue, like the Amazon search
teardown (2026-06-23) at its early size. The thing that breaks at the next tier is memory: one
machine cannot hold the index, and one CPU cannot scan the long posting lists fast enough under load.

Tier three, 10 million and far beyond, up to hundreds of billions. One machine is impossible, on two
counts: the index does not fit in its RAM, and even if it did, one CPU scanning billion entry posting
lists cannot keep Karan under half a second, let alone serve lakhs of Karans at once. This is where
everything in this section exists:

- Shard by document across thousands of leaves, so each leaf scans a small slice. This fixes both
  the memory ceiling and the single CPU ceiling at once.
- Keep every shard in RAM and compress it with group varint, so the scan is memory speed and decode
  is 400 million numbers per second, not disk speed.
- Replicate each shard, so throughput scales by adding copies and a dead machine is just a copy you
  stop using.
- Cache aggressively. Dean's keynote material reports cache hit rates in the range of 30 to 60
  percent for result and snippet caches. On cricket final night, "ind vs aus score" is typed by lakhs
  of people. The first one pays the full fan out. The next lakh, within the cache window, get the
  stored result and never touch a leaf at all. Caching is what lets a few popular queries not melt
  the fleet.

What breaks at this tier, the thing the next section is entirely about, is not the average. It is the
tail. When your query touches a thousand machines, you are now hostage to the slowest of a thousand
machines, every single time.

### The tail at scale, the real boss fight of fan out

This is the most important idea in the whole teardown, and it is counterintuitive, so slow down here.

A single leaf is fast almost always and slow once in a while. Say a leaf answers in about 1
millisecond normally, but its 99th percentile is 10 milliseconds: one query in a hundred takes 10
milliseconds because of a garbage collection pause, a disk hiccup, a kernel scheduling it late,
whatever. One in a hundred. Sounds fine.

Now scatter one query to a thousand leaves and wait for all of them, because you cannot return a page
until every shard has reported (a missing shard means missing results). The "Tail at Scale" paper
walks this exact arithmetic. With a fan out of 100 leaves each slow 1 percent of the time, the chance
that at least one is slow is 1 minus 0.99 to the 100th power, which is about 63 percent. Read that
again. Each machine is slow only 1 in 100 times, but because the request waits on 100 of them, 63
percent of user requests hit at least one slow machine. The paper's worked numbers: a service whose
leaves are typically 1 millisecond but have a 99th percentile of 10 milliseconds ends up with a 99th
percentile for the whole request of 140 milliseconds, and a 95th percentile of 70 milliseconds. The
tail of one machine became the body of the whole system.

And it gets worse with fan out, not better. The paper notes that even if only 1 request in 10,000 is
slow on a single server, a fan out to 2,000 servers still leaves roughly 1 in 5 user requests slow.
This is why you cannot fix the tail by making each machine a little better. The fan out mathematically
amplifies rare slowness into common slowness.

Google's answer, from the same paper, is to stop trying to make every machine always fast (impossible
at this scale) and instead tolerate the slow ones:

- Hedged requests. Send the query to one replica of a shard. If it has not answered by the time it
  passes the 95th percentile for that shard, send the same query to a second replica, and take
  whichever answers first, then cancel the other. You only pay for the duplicate on the slow 5
  percent, so the extra load is small. The paper's reported result on a Google benchmark that reads
  1,000 values: the 99.9th percentile latency dropped from 1,800 milliseconds to 74 milliseconds
  while sending only about 2 percent more requests. A 24x cut at the far tail for 2 percent more work.
- Tied requests. Go further: send the query to two replicas at once, but tell each one about the
  other. Whichever starts working on it first sends a cancel to its twin, so you rarely pay for the
  work twice. The paper reports this cut median latency by about 16 percent and the 99.9th percentile
  by nearly 40 percent, while increasing disk reads by only about 1 percent.

The mental model to keep: at a fan out of a thousand, the average machine does not matter. The slowest
machine you must wait on is your latency. So you either make the slowest one faster, which is a losing
battle, or you stop waiting on it by racing a backup. Google chose to race.

### What is likely different today (inference)

The cluster and keynote sources are from 2003 to 2009. I cannot cite the current stack, so this is
inference from the direction of travel. Today's retrieval almost certainly adds a tiered index: a
small, very hot top tier of the best pages, in the fastest memory, answered first, with the long tail
of pages in larger, slower tiers reached only when the top tier does not produce enough good
candidates. Modern Google retrieval also blends the classic word matching above with vector
retrieval, where the query and pages are turned into numeric vectors and matched by nearness, to
catch pages that mean the same thing without sharing the exact words (relevant to the synonym step in
section 6). The scatter gather tree, the sharding, the replication, and the tail fighting are the
parts I am confident survive, because they are properties of the problem, not of a particular year.

---

## 8. The retention and habit mechanic

Query serving does not have a like button or a streak. Its habit mechanic is subtler and stronger:
reliability becomes a reflex.

Recall Meera from the core ranking teardown, who types "gmail" every morning instead of typing the
full web address, because the login link is reliably first and reliably instant. That is the loop.
Speed and reliability, repeated thousands of times without a single visible failure, train the user
to stop thinking. Karan does not decide to use Google for his earbuds question. His thumb has already
typed it before the thought finishes. The feature that makes that reflex possible is not ranking, it
is the half second that never fails. One blank page, one 4 second wait during a sale, and the reflex
cracks.

The metric it moves is retention, specifically through the absence of a reason to leave. Google's own
"How we keep Search fast and reliable" material frames speed as a product feature, not a backend
concern, for this reason. A real observed example: Google has long reported, and repeated publicly,
that added latency measurably reduces how many searches people do. Slower search means fewer searches,
not just slower ones. The habit is fragile to latency in a way it is not fragile to a slightly worse
result. That is why tail latency, the 99th percentile that section 7 obsessed over, is a retention
metric wearing an engineering costume.

---

## 9. The lesson for Rare.lab

Rare.lab compiles a node graph into shippable shader code and runs it in an embeddable runtime. Your
latency budget is not half a second, it is 16.6 milliseconds, the time for one frame at 60 frames per
second. And here is the trap you are walking into, straight from the tail at scale: a visual effect is
a fan out. A frame is not done until every pass is done, exactly as Google's page is not done until
every shard reports. Your bloom pass, your color grade, your distortion, your particle update: the
frame waits on the slowest one, every frame.

So the tail math is your math. If one pass stutters only 1 frame in 100 (a texture upload stall, a
shader variant recompiling, a GPU context switch), and a rich effect stacks, say, 20 passes, then the
chance a given frame hits at least one stutter is 1 minus 0.99 to the 20th, about 18 percent. Nearly
one frame in five janks, even though every single pass is smooth 99 percent of the time. Your users
will not say "pass 14 stuttered". They will say "Rare.lab feels janky", and the reflex that keeps
them opening your editor will crack, the same way Karan's cracks on a blank page.

The one concrete, actionable move: borrow hedged requests and tiered serving for the runtime. Two
parts.

First, precompile and cache the hot path like Google's top tier. The single biggest frame spike is a
shader variant compiling on demand the first time a node combination is hit. Do not let that happen
during a frame. When the graph is edited, compile the likely variants ahead of time into a resident
cache in GPU memory, so the per frame path is always a cache hit, never a compile. This is the exact
reason Google keeps the index in RAM and precomputes: move the expensive, spiky work off the latency
path and onto the edit path, which has no frame budget.

Second, hedge the passes that can blow the budget. For any pass whose cost is data dependent (a
particle count that can spike, a blur radius a user can crank), ship a cheap fallback version of that
pass alongside the full one, and give the frame a deadline. If the full pass has not finished by the
time the frame budget is nearly spent, present the cheap fallback for that one frame and let the full
one land next frame. That is a hedged request in GPU form: race a cheap backup, take whoever makes the
deadline, never let one slow pass hold the whole frame hostage. Google cut its 99.9th percentile 24x
for 2 percent more work by racing a backup instead of chasing a faster worst case. In a 16.6
millisecond budget, a dropped detail on one frame is invisible; a dropped frame is not. Spend a little
extra compute to protect the tail, because at 60 frames a second the tail is what the eye actually
sees.

---

## Sources

Primary:

- Barroso, Dean, Holzle, "Web Search for a Planet: The Google Cluster Architecture", IEEE Micro, 2003.
  The two phase query (index servers to docids, document servers to titles and snippets), document
  sharding with a pool per shard, replication and load balancing around dead replicas, and the point
  that index server CPU speed does not directly limit search performance.
  https://research.google/pubs/web-search-for-a-planet-the-google-cluster-architecture/
  Mirror PDFs: https://pages.cs.wisc.edu/~markhill/restricted/757/ieeemicro2003_google.pdf and
  https://www.cs.princeton.edu/courses/archive/fall15/cos518/papers/googlecluster.pdf
- Jeff Dean, "Challenges in Building Large-Scale Information Retrieval Systems", WSDM 2009 keynote,
  and related lecture decks. Document partitioning since 1997, the root/parent/leaf serving tree,
  group varint encoding (four integers per group, 2 bit length selectors, decode about 400 million
  numbers per second vs about 180 million for plain varint), and cache hit rates of roughly 30 to 60
  percent. https://research.google/pubs/challenges-in-building-large-scale-information-retrieval-systems-invited-talk/
  Group varint decode numbers also in Dean's compression slides:
  https://khoury.northeastern.edu/home/vip/teach/IRcourse/2_indexing_ngrams/slides/Jeff-Dean-compression-slides.pdf
- Dean and Barroso, "The Tail at Scale", Communications of the ACM, 2013. The fan out arithmetic (1
  percent slow leaves, 100 fan out, 63 percent of requests slow; worked example 99th percentile of
  140 ms, 95th of 70 ms), hedged requests (99.9th percentile 1,800 ms to 74 ms for about 2 percent
  more requests), and tied requests (median down about 16 percent, 99.9th percentile down nearly 40
  percent for about 1 percent more disk reads).
  https://cacm.acm.org/research/the-tail-at-scale/
  Summary: https://blog.acolyer.org/2015/01/15/the-tail-at-scale/

Supporting:

- Google, "How Search Works: organizing information". Index holds hundreds of billions of pages, well
  over 100,000,000 gigabytes.
  https://www.google.com/search/howsearchworks/how-search-works/organizing-information/
- Group VarInt background: https://plg.uwaterloo.ca/~ir/ir/book/addenda-06-index-compression.html
- Fan out tail probability table (9.6 percent at 10, 39.5 percent at 50, 63.4 percent at 100):
  https://clickhouse.com/resources/engineering/tail-latency

Note on method: in this cloud session the page fetcher could not resolve external hosts, so all of
the above was read through search result excerpts rather than full text. Numbers quoted as the
papers' own are from those excerpts; anything about today's exact serving stack (tiered serving,
vector retrieval blending) is labeled inference in section 7.
