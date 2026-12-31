# References: Google Search query serving (scatter-gather retrieval) (2026-12-31)

Saved for the 2026-12-31 teardown. Sourcing note: in this cloud session the page
fetcher could not resolve external hosts, so every item below was read through
search-result excerpts, not full text. Numbers attributed to the papers are from
those excerpts. Anything about Google's current serving stack (tiered serving,
vector retrieval) is labeled inference in the report.

## Primary: the architecture [CONFIRMED FACT via excerpts]

- Barroso, Dean, Holzle, "Web Search for a Planet: The Google Cluster Architecture",
  IEEE Micro, 2003.
  https://research.google/pubs/web-search-for-a-planet-the-google-cluster-architecture/
  Mirrors (PDF): https://pages.cs.wisc.edu/~markhill/restricted/757/ieeemicro2003_google.pdf
  and https://www.cs.princeton.edu/courses/archive/fall15/cos518/papers/googlecluster.pdf
  Key facts: query runs in two phases. Phase 1, index servers intersect posting
  lists within their shard and return an ordered list of document IDs (docids).
  Phase 2, document servers turn the chosen docids into title, URL, and a
  query-specific summary. The index is split into shards; a pool of machines
  (replicas) serves each shard; the cluster has one pool per shard. A dead
  replica is simply dropped by the load balancer. The CPU speed of an index
  server does not directly limit search performance, because you can increase the
  number of shards. 15,000+ commodity PCs; price/performance over peak performance.

## Primary: the serving tree and index encoding [CONFIRMED FACT via excerpts]

- Jeff Dean, "Challenges in Building Large-Scale Information Retrieval Systems",
  WSDM 2009 keynote (and related CS276 / 2010 decks).
  https://research.google/pubs/challenges-in-building-large-scale-information-retrieval-systems-invited-talk/
  Key facts: the index has been partitioned by document since 1997. A multi-level
  serving tree (root, parent, leaf) distributes a query; leaf servers answer index
  and document requests from in-memory data. Cache servers reach hit rates roughly
  30 to 60 percent depending on update frequency and query mix. Engineering
  difficulty scales with the product of (documents, queries per second, index
  freshness, query latency, per-document info, scoring complexity).

- Group VarInt (Dean's compression slides):
  https://khoury.northeastern.edu/home/vip/teach/IRcourse/2_indexing_ngrams/slides/Jeff-Dean-compression-slides.pdf
  Background: https://plg.uwaterloo.ca/~ir/ir/book/addenda-06-index-compression.html
  Key facts: encode four integers per group; one prefix byte holds the four byte
  lengths as 2-bit selectors; decoder uses the prefix byte to index a 256-entry
  lookup table. Decode throughput: plain varint ~180M numbers/sec, group varint
  ~400M numbers/sec. Point of compression is to fit the index in RAM and move
  fewer bytes RAM-to-CPU, not to save disk.

## Primary: the tail [CONFIRMED FACT via excerpts]

- Dean, Barroso, "The Tail at Scale", Communications of the ACM, 2013.
  https://cacm.acm.org/research/the-tail-at-scale/
  Summary (The Morning Paper): https://blog.acolyer.org/2015/01/15/the-tail-at-scale/
  Key facts: if a single server is slow (>1s) 1 percent of the time and a request
  fans out to 100 servers, 1 - 0.99^100 ~ 63 percent of user requests hit at least
  one slow server. Even 1-in-10,000 slow with a 2,000-server fan-out leaves ~1 in 5
  slow. Worked example: leaves typically 1ms with a 99th percentile of 10ms give a
  whole-request 99th percentile of 140ms and 95th of 70ms. HEDGED requests: send a
  second copy only after the first passes its 95th percentile; on a 1,000-value
  benchmark this cut the 99.9th percentile from 1,800ms to 74ms for ~2% more
  requests. TIED requests: enqueue on two replicas that know about each other, the
  one that starts first cancels the twin; cut median ~16% and 99.9th percentile
  ~40% for ~1% more disk reads.

- Fan-out probability table (independent, matches the paper's math):
  https://clickhouse.com/resources/engineering/tail-latency
  9.6% slow at fan-out 10, 39.5% at 50, 63.4% at 100.

## Supporting [CONFIRMED FACT via excerpts]

- Google, "How Search Works: organizing information".
  https://www.google.com/search/howsearchworks/how-search-works/organizing-information/
  The index holds hundreds of billions of pages and is well over 100,000,000
  gigabytes; building it took over a million computing hours.

## Why these are keepers

This set is the canonical primary literature for the retrieval/serving half of a
large search engine (as opposed to index building or ranking). The two-phase split,
document sharding, the root/parent/leaf tree, group varint, and the tail-at-scale
mitigations (hedged and tied requests) recur in every teardown that fans a request
out across many machines and must beat the slowest one. Reuse for any future
scatter-gather, fan-out latency, or in-memory-index teardown.
