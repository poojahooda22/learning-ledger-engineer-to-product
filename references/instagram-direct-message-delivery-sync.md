# References: Instagram Direct message delivery and sync (Meta Messenger stack)

Instagram Direct runs on Meta's shared Messenger messaging foundation, so the primary engineering sources are Meta's Messenger write ups. Instagram specific internals are not separately published; treat them as inference from the shared stack.

## Transport (MQTT)
- Meta Engineering, "Building Facebook Messenger" (2011). MQTT adopted from Beluga, persistent connection, battery friendly, phone to phone delivery in hundreds of milliseconds. https://engineering.fb.com/2011/08/12/production-engineering/building-facebook-messenger/
- Meta Engineering, "Launching Instagram messaging on desktop" (2022). Chat was the first feature on the Instagram website to need a real time channel, first primary web use of MQTT there. https://engineering.fb.com/2022/07/26/web/launching-instagram-messaging-on-desktop/

## Sync (Iris: ordered per user queue, sequence id, snapshot plus delta)
- Meta Engineering, "Building mobile first infrastructure for Messenger" (Iris). Ordered queue of updates, pointers for app vs storage, snapshot then incremental deltas over MQTT, MySQL on flash with semi synchronous replication, roughly 40 percent less non media data, about 20 percent fewer send failures. https://engineering.fb.com/production-engineering/building-mobile-first-infrastructure-for-messenger/
- High Scalability, "Facebook Mobile Drops Pull For Push Based Snapshot + Delta Model". Secondary summary of the Iris design, including the sequence number and full resync escape hatch. https://highscalability.com/facebook-mobile-drops-pull-for-push-based-snapshot-delta-mod/
- Airbnb Engineering, "Messaging Sync, Scaling Mobile Messaging at Airbnb". Same class of design: client sends last known sequence id, server returns only the change since then; screenful snapshot with on demand thread loads. https://medium.com/airbnb-engineering/659142036f06

## Client as a database (LightSpeed, MSYS)
- about.fb.com, "Introducing a Faster, Smaller and Simpler Messenger" (March 2020). Core code cut 84 percent (1.7M to 360K lines), about a quarter the size, Meta's claim of roughly twice as fast to start. https://about.fb.com/news/2020/03/faster-smaller-simpler-messenger/
- Meta Engineering, "Project LightSpeed: rewriting the Messenger codebase" (2020). UI driven by SQLite, custom stored procedures, CG SQL toolkit compiling a T SQL like language to C loaded as a SQLite module. https://engineering.fb.com/2020/03/02/data-infrastructure/messenger/
- InfoQ, "Facebook Messenger Rewrite" (2020). CG SQL and SQLite extension summary. https://infoq.com/news/2020/03/facebook-messenger-rewrite
- At Scale, "Messaging at Scale" (2023). MSYS started 2018, headless messaging engine, all feature state in relational tables managed by the sync system, UI queries tables and renders view models, motivated by slow feature shipping and the missing message on app restart bug class. https://atscaleconference.com/messaging-at-scale/
- Meta Engineering, "An inside look at Meta's transition from C++ to Rust on mobile" (2025). The shared messaging library is being rewritten and ships in every Facebook, Messenger, Instagram, Instagram Lite, VR headset and wearable build. https://engineering.fb.com/2025/07/01/developer-tools/an-inside-look-at-metas-transition-from-c-to-rust-on-mobile/

## Scale and load shedding
- IEEE Spectrum, "How Facebook's software engineers prepare Messenger for New Year's Eve" (2018). Target delivery under 100 milliseconds, under peak load the team drops lower priority traffic such as read receipts and pauses background cleanup to free CPU for user composed messages, and once steered traffic away from a struggling data center. https://spectrum.ieee.org/how-facebooks-software-engineers-prepare-messenger-for-new-years-eve

## Instagram interop context
- Fortune (Sept 2020), cross app chat launch between Instagram and Messenger, part of merging onto one infrastructure; earlier 2019 reporting on rebuilding Instagram chat on Messenger technology. https://fortune.com/2020/09/30/instagram-messenger-facebook-update-message-across-apps-interoperability/
- Cross app chat was discontinued for EU users in December 2023 under the Digital Markets Act.

## Fact vs inference
- Confirmed for Messenger: MQTT transport, Iris ordered queue with sequence id and snapshot plus delta, MySQL on flash, LightSpeed rewrite numbers, MSYS design, New Year's Eve load shedding.
- Inference for Instagram specifically: that Instagram Direct uses the same Iris style per user sequenced queue and MSYS tables. This follows from Meta's public statements that Instagram chat was rebuilt on the Messenger stack and that the shared library ships in Instagram, but the per user sequence mechanics are documented for Messenger, not separately for Instagram.
