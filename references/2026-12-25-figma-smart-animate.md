# References: Figma Smart Animate (2026-12-25)

Keeper links for the Smart Animate teardown.

## Primary (Figma)

- Figma Help, "Smart animate layers between frames": https://help.figma.com/hc/en-us/articles/360039818874
  - CONFIRMED matching rules: layer name must be identical; matching takes name plus position in hierarchy; all parent/ancestor frame names must match (top-level frames exempt); duplicate names resolved by index within the parent; text layers named implicitly from content can match if text styles match.
  - CONFIRMED animated properties: Scale, Position, Opacity, Rotation, Fill.

- Figma Help, "Prototype easing and spring animations": https://help.figma.com/hc/en-us/articles/360051748654-Prototype-easing-and-spring-animations
  - Presets: Linear, Ease In, Ease Out, Ease In and Out, plus Back variants. Spring presets: Gentle, Quick, Bouncy, Slow.
  - Custom bezier = cubic-bezier(x1, y1, x2, y2), same four numbers as CSS; y outside 0..1 gives wind-up/overshoot.
  - Custom spring editor exposes Stiffness, Damping, Mass (and a Bounce field). A spring has no fixed duration; it settles.
  - Newer: custom easing/spring can be saved as variables and reused across the design system.

- Figma Developers, Plugin API "Motion": https://developers.figma.com/docs/plugins/api/Motion/
  - Reaction transition duration and timelineOffset are expressed in seconds (API-level unit).

- Figma Blog, "Building a professional design tool on the web": https://www.figma.com/blog/building-a-professional-design-tool-on-the-web/
  - Quote: custom "highly-optimized tile-based engine with support for masking, blurring, dithered gradients, blend modes, nested layer opacity... All rendering is done on the GPU and is fully anti-aliased." C++ compiled to WebAssembly, WebGL.

- Figma Blog, "Figma rendering: Powered by WebGPU": https://www.figma.com/blog/figma-rendering-powered-by-webgpu/
  - Migrating WebGL to WebGPU for compute shaders that "move work off the CPU and onto the GPU." Kept GLSL shaders and translated to WGSL via an open-source tool plus a custom shader processor. Note: switching APIs alone does not guarantee a speedup.

- Evan Wallace, "Figma": https://madebyevan.com/figma/
  - Co-developed the initial renderer with Alec Miller, then a faster next-generation renderer. Multiplayer system is a core part of the document model. Kiwi = custom schema-based binary serialization format. WebGL bypasses most of the browser HTML pipeline.

## Secondary / community

- Figma Forum, "what are the layer matching rules of smart animate": https://forum.figma.com/
  - Real-world confirmation that renaming a layer or an ancestor frame breaks the morph (falls back to crossfade). Common "animation doesn't work" cause.

## Cross-references in this ledger

- 2026-06-18 Figma multiplayer cursors (document = tree of objects, stable IDs, property maps, fractional indexing).
- 2026-07-09 Figma canvas rendering engine (tile-based GPU renderer internals).
- 2026-10-04 Figma multiplayer sync engine.
- 2026-07-29 Figma Auto Layout; 2026-08-19 components/instances; 2026-08-27 vector networks; 2026-09-10 plugin sandbox.
- 2026-12-23 Spotify Canvas (frame-budget discipline for looping visuals).
- lessons/100 (immutable content-addressed variants, dirty-region / lazy compute mindset).

## Inference labels used in the report

- CONFIRMED: document model as node tree, renderer (tile-based, GPU, WebGL/WebGPU, WASM), matching rules, supported properties, easing/spring controls.
- INFERENCE (grounded): the keyed-reconciliation matching algorithm (hash map keyed by name-path + sibling index, intersect), the per-frame lerp/Bezier tween, the damped-oscillator spring integration, diff-once-then-O(changed) caching, and dirty-tile redraw being what carries the scale tiers. Figma has not published Smart Animate's exact code.
