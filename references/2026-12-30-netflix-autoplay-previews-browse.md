# References: Netflix autoplay previews on the browse screen (2026-12-30)

Keeper links for the teardown at `product-teardowns/2026-12-30-netflix-autoplay-previews-browse.md`.

## Primary (Netflix and first-party)
- Netflix newsroom, "New Netflix TV Experience Includes Video Previews That Speed Your Next Selection" (6 Dec 2016). TV previews launch, consoles/Roku first, smart TVs after; stated that testing showed members browse less and watch more.
  https://about.netflix.com/en/news/new-netflix-tv-experience-includes-video-previews-that-speed-your-next-selection
- Netflix newsroom, "Introducing Mobile Previews" (19 Apr 2018). The Stories-style row of ~30s vertical clips on the iOS app.
  https://about.netflix.com/en/news/introducing-mobile-previews
- Falcor docs, "Why Falcor" and "JSON Graph". Netflix's data-fetching library: one virtual JSON Graph model, Reference nodes to dedupe, opportunistic batch and dedupe of network requests.
  https://netflix.github.io/falcor/starter/why-falcor.html
  https://netflix.github.io/falcor/documentation/jsongraph.html
- Netflix web performance case study (dev-channel). XHR prefetch of JS/CSS bundles during landing-page dwell time; the same "warm the next thing during idle attention" idea.
  https://medium.com/dev-channel/a-netflix-web-performance-case-study-c0bcde26a9d9

## Secondary / press
- TechCrunch, "Netflix rolls out video previews worldwide, but only on its TV app" (6 Dec 2016).
  https://techcrunch.com/2016/12/06/netflix-rolls-out-video-previews-worldwide-but-only-on-its-tv-app
- The Ringer, "Netflix's Quest to Reinvent the Preview Screen (and Much More)" (10 Feb 2017). ~30s clip created per show; devices lacked the memory to load and play a clip within a few seconds until ~2017.
  https://www.theringer.com/2017/2/10/16040586/netflixs-quest-to-reinvent-the-preview-screen-and-much-more-51c6412aa823
- TechCrunch, "Netflix launches 30-second preview videos on mobile" (19 Apr 2018).
  https://techcrunch.com/2018/04/19/netflix-launches-30-second-preview-videos-on-mobile
- TechCrunch, "Netflix's horrible autoplay previews can be turned off" (6 Feb 2020). Per-profile setting "Autoplay previews while browsing on all devices".
  https://techcrunch.com/2020/02/06/netflixs-horrible-autoplay-previews-can-be-turned-off/
- MacRumors, "Netflix Is Finally Letting You Turn Off Those Annoying Autoplay Previews" (6 Feb 2020).
  https://www.macrumors.com/2020/02/06/netflix-disable-annoying-autoplay-previews/

## Engineering context (rendering + the one-decoder reality)
- Jake Archibald, "Netflix functions without client-side React, and it's a good thing" (2017). Context on Netflix's TV and web rendering choices.
  https://jakearchibald.com/2017/netflix-and-react/
- InfoQ on Falcor batching and deduping (2015).
  https://www.infoq.com/news/2015/08/falcor/
- Android Developers blog, "Instagram and Facebook deliver instant playback ... with Media3 PreloadManager" (2026). Non-Netflix, same class of problem: preload ONLY the current video to keep memory/data footprints small on mid/low-end devices. The clearest public statement of the current-only preload pattern this teardown infers for Netflix on cheap TVs.
  https://android-developers.googleblog.com/2026/03/instagram-and-facebook-deliver-instant.html
- Gibbon (Netflix's TV rendering engine): React-style JS rendered through a canvas-like API rather than HTML, tuned for single-core smart TVs with a JIT-less JS engine. Discussed in Netflix engineer accounts and conference talks; treat specifics as secondary.

## Notes for future runs
- Netflix teardowns already done: personalized artwork (06-19), ABR (06-30), Open Connect (07-13), Continue Watching (07-27), personalized homepage (08-06), Skip Intro (08-14), scrubbing/trickplay thumbnails (08-17), Download offline (10-08), per-title/per-shot encoding (09-11), Top 10 row (10-25), and now autoplay browse previews (12-30).
- Candidate future Netflix features not yet covered: profiles / Kids experience, My List, the detail page "More Like This" rail, subtitle/dub delivery and timed-text sync, interactive titles (Bandersnatch) state machine.
- The about.netflix.com and theringer.com pages were not directly fetchable from this session's network sandbox; facts above were taken from search-result summaries that quoted them, and the canonical URLs are recorded here for later verification.
