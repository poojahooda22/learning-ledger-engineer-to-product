# References: 2026-12-23 Spotify Canvas (looping visuals on Now Playing)

Spotify has not published the internals of Canvas delivery. Specs and engagement
numbers below are CONFIRMED from Spotify's own pages and press. The under-the-hood
section of the teardown is clearly labeled INFERENCE and is anchored on the public
engineering sources in the second block.

## Confirmed: user-facing specs, flow, history, engagement

- Spotify Canvas guidelines (official support page): https://support.spotify.com/us/artists/article/canvas-guidelines/
- Spotify for Artists, Canvas landing: https://artists.spotify.com/canvas
- Spotify for Artists, 10 tips to get the most from your Canvas: https://artists.spotify.com/en/blog/10-tips-to-get-the-most-from-your-canvas
- Spotify for Artists, Fan Study (fan connection): Canvas lift figures. Tracks with a Canvas saved or playlisted over 4X more (Oct 2023 data); adding or refreshing a Canvas lifts off-platform shares by 10%+ (Jan to Mar 2021 data); a personal-playlist add drives 41% more streams and 12% more profile views (Jan 2021 data). https://artists.spotify.com/fan-study/fan-connection
- TechCrunch, Canvas launches into beta (Oct 10, 2019, UK, Ireland, Australia, NZ, Canada): https://techcrunch.com/2019/10/10/get-ready-to-see-more-looping-videos-on-spotify-as-canvas-launches-into-beta/
- TechCrunch, Spotify loops shareable to Instagram (Jan 27, 2020): https://techcrunch.com/2020/01/27/get-ready-to-see-spotifys-looping-videos-on-instagram/
- Rolling Stone, Canvas wide launch out of beta amid the "drivers license" craze (2021): https://www.rollingstone.com/pro/news/spotify-canvas-interactive-art-olivia-rodrigo-drivers-license-1130774/
- DistroKid guide: https://distrokid.com/he/resources/blog/add-looping-videos-to-spotify
- Ditto Music guide: https://dittomusic.com/en/blog/how-to-use-spotify-canvas-add-video-to-your-music
- iMusician guide (notes a 24fps minimum, not confirmed against Spotify): https://imusician.pro/en/resources/guides/spotify-canvas

Spec summary (CONFIRMED where sources agree): MP4 or JPG, vertical 9:16, height
720px to 1080px (minimum roughly 720x1280, recommended 1080x1920), length 3 to 8
seconds, file size cap around 10MB (third-party guides split 8MB vs 10MB; Spotify's
own page governs). Three loop styles: continuous loop, hard cut, rebound (forward
then reverse). Appears to listeners within about one hour of upload.

## Inference anchors: how short-form vertical video in a feed is actually built

- Google / Android Developers, "Elevating media playback: introducing preloading with Media3" (Sept 2025). Key confirmed facts reused as the prefetch anchor: the reactive buffer-on-tap model is too slow for short-form video; DefaultPreloadManager prioritizes by distance from the current item; sample preloads about 5 seconds of the next item and 3 seconds of the previous, prepares sources within four positions, and preloading starts only when no media is loading for the ongoing playback. https://developer.android.com/blog/posts/elevating-media-playback-introducing-preloading-with-media3-part-1
- Dailymotion Engineering, "Reducing video loading time": prefetch the manifest and first fragment during the ad slot; hls.js loads manifests and fragments over XHR. https://medium.com/dailymotion/reducing-video-loading-time-fa9c997a2294
- Platform playback primitives: Android ExoPlayer / Media3 (MediaCodec hardware decode, LoopingMediaSource / REPEAT_MODE_ALL), iOS AVFoundation (AVPlayer, AVPlayerLooper, VideoToolbox hardware decode).

## Cross-links to prior ledger teardowns reused as structural anchors

- Netflix per-title and per-shot encoding (2026-09-11): encode small once, offline.
- Instagram photo storage, Haystack and f4 (2026-07-11): many small immutable media objects.
- Netflix Open Connect CDN (2026-07-13): serve media from the nearest edge.
- Spotify instant playback and streaming (2026-07-07): the song is the latency budget.
- Spotify AI DJ (2026-10-16): prepare the next clip inside the cover of the current song.
- WhatsApp Channels broadcast (2026-12-22): immutable content-addressed object, edge cache, request coalescing for the flash crowd.
- lessons/100 image variants on the fly: immutability plus bounded cache keys plus coalescing at the miss.
