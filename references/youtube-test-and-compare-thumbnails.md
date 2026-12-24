# References: YouTube Test & Compare (thumbnail / title A/B testing)

Keeper links for the 2026-12-24 teardown.

## Primary (YouTube / Google)

- YouTube Help, "Test & compare thumbnails" (answer 13861714): https://support.google.com/youtube/answer/13861714
  - CONFIRMED: up to 3 thumbnails; winner by share of watch time not CTR; not for Shorts; excludes made-for-kids / mature / private; labels Winner vs Preferred.
- YouTube Help, "A/B test titles and thumbnails" (answer 16391400): https://support.google.com/youtube/answer/16391400
  - CONFIRMED: feature expanded to titles; the title or title+thumbnail with highest watch time is shown to all viewers at the end of the test.
- YouTube Blog, René's Top Five (June 14, 2024): https://blog.youtube/creator-and-artist-stories/renes-top-five-june-14-2024/
  - CONFIRMED rationale: returns watch time rather than CTR and AVP separately "because watch time includes both." (Note: blog.youtube was not reachable from the cloud session's network; cited from search summary.)
- Tang, Agarwal, O'Brien, Meyer, "Overlapping Experiment Infrastructure: More, Better, Faster Experimentation," Google, KDD 2010: https://research.google/pubs/pub36500/
  - The engineering anchor (INFERENCE for YouTube, CONFIRMED for Google): hash-based diversion into orthogonal layers so one event joins many non-interfering experiments; assignment is a pure function, stored nowhere.
- Google Research blog summary: https://research.google/blog/overlapping-experiment-infrastructure-more-better-faster-experimentation/

## Secondary (press, treat as reporting)

- TechCrunch (June 12, 2024): https://techcrunch.com/2024/06/12/youtube-creators-can-test-multiple-video-thumbnails/
- Search Engine Journal, rollout to all channels: https://www.searchenginejournal.com/youtube-rolls-out-thumbnail-a-b-testing-to-all-channels/519281/
- Social Media Today, title testing added: https://www.socialmediatoday.com/news/youtube-adds-title-testing-youtube-studio/753015/

## The through-line

Assign by hash (store nothing), measure the metric that matters (watch time, not clicks), decide only when a confidence bound separates the variants (Winner vs Preferred vs none), then show one global winner to everyone. Deliberately an explainable A/B/n test, NOT a silent per-member contextual bandit (contrast with Netflix personalized artwork, 2026-06-19). Counting at scale uses sharded/approximate tallies (view count 08-22, Netflix Top 10 10-25); vendor lift percentages (vidIQ etc.) are marketing, not cited as fact.
