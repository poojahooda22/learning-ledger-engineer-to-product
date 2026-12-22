# References: WhatsApp Channels (one-way broadcast)

Keeper links for the 2026-12-22 teardown. WhatsApp has NOT published Channels internals, so the confirmed material is product behavior + launch facts; the fan-out architecture is inference anchored on the fan-out literature.

## Primary (WhatsApp / Meta)
- Launch blog, "Introducing WhatsApp Channels: a private way to follow what matters" (June 2023). Confirms: one-way broadcast; text/photo/video/sticker/poll; followers react with emoji + vote in polls, cannot reply; admin phone/photo hidden from followers; following does not reveal a follower's number. https://blog.whatsapp.com/introducing-whatsapp-channels-a-private-way-to-follow-what-matters
- "WhatsApp Channels are going global" (Sept 2023). Global rollout to 150+ countries, enhanced directory auto-filtered by country, sortable new / most active / popular by follower count. https://blog.whatsapp.com/whatsapp-channels-are-going-global
- FAQ, "Building Private, Safe, and Secure WhatsApp Channels." Confirms: channel updates NOT end-to-end encrypted by default; history kept on servers up to 30 days. (Host faq.whatsapp.com did not resolve inside the cloud session's network policy; facts cited via the launch coverage below. To fetch directly, allow faq.whatsapp.com in the session network settings.) https://faq.whatsapp.com/958928238510970/

## The key quote (not E2E, on purpose)
- Fast Company: Meta's Channels is a one-way broadcast tool, not end-to-end encrypted. https://www.fastcompany.com/90907220/meta-whatsapp-channels-broadcast-tool-one-way
- TechCrunch launch piece (June 8, 2023): piloted Colombia + Singapore, "given the aim of Channels is to reach a wide audience, channels are not end-to-end encrypted by default," Meta exploring opt-in encrypted channels for nonprofits/health orgs. https://techcrunch.com/2023/06/08/whatsapp-launches-channels-feature-for-broadcast-messages/
- MacRumors: 30-day server history. https://www.macrumors.com/2023/06/08/whatsapp-introduces-channels/
- GSMArena: one-way broadcasting overview. https://m.gsmarena.com/whatsapp_channels_brings_oneway_broadcasting_for_creators_and_organizations_-news-58812.php

## Scale numbers (treat trackers as approximate, not Meta's own counts)
- Whametrics WhatsApp statistics: 500M+ Channels monthly users (early 2024, Meta's most recent official figure); 1.5B daily users of the whole Updates tab incl Status (June 2025, so NOT a Channels-only count). https://www.whametrics.com/research/whatsapp-statistics
- MessagingMe follower leaderboard (Feb 2026): Real Madrid ~67-68M, FC Barcelona ~51-53M, Netflix ~32M; sports dominate. https://www.messagingme.fr/en/top-10-most-followed-whatsapp-channels-globally-february-2026/

## Class-of-problem anchor (the inference is grounded here)
- Martin Kleppmann, "Designing Data-Intensive Applications," Ch.1: the Twitter timeline fan-out-on-write vs fan-out-on-read trade-off and the celebrity hybrid. The clean broadcast case (identical content for all) is the pure pull case.
- DEV Community, "Twitter's Fanout Strategy at Scale: the trade-off most designs miss": push vs pull, the celebrity write-storm (30-80M writes), hybrid threshold. https://dev.to/gabrielanhaia/twitters-fanout-strategy-at-scale-the-trade-off-most-designs-miss-55oa

## Prior ledger anchors used for contrast / inference
- Instagram home-feed fan-out (2026-09-04): personalized per-reader merge, push for normal / pull for celebrities.
- WhatsApp presence (2026-10-19): subscribe-on-demand, push-small/pull-large, confirmed Erlang/BEAM + XMPP stack.
- WhatsApp delivery receipts (2026-06-15): the server-as-post-office store-and-forward model.
- Netflix Top 10 counting (2026-10-25): Count-Min Sketch approximate counting of a firehose.
- On-the-fly image variants + request coalescing (lessons/100): the flash-crowd / coalesce-at-the-miss pattern.
- Instagram photo storage Haystack/f4 (2026-07-11) and Netflix Open Connect (2026-07-13): large-media CDN delivery.
