# Figma Smart Animate: real motion between two still frames, for free

Date: 2026-12-25
Product: Figma
Feature: Smart Animate (the prototype transition that takes two frames, matches the layers that appear in both, and automatically animates the differences: position, size, rotation, opacity, fill)

Not the rendering engine itself (07-09), not multiplayer cursors (06-18), not the multiplayer sync engine (10-04), not Auto Layout (07-29), not components and instances (08-19), not vector networks (08-27), not the plugin sandbox (09-10). Those are about drawing, sharing, and structuring the document. Smart Animate is about one narrow magic trick on top of all of them: given a start frame and an end frame, figure out on its own what moved and tween it. It is the closest thing in this whole ledger to what Rare.lab does for a living, which is interpolate one state of a node graph into another and redraw at 60fps. That is why it is today's pick.

---

## 1. The user

Meet Devika, a product designer in Bengaluru, two years into the job, building a music app redesign. It is 3pm on a Tuesday. Her PM has a stakeholder review in ninety minutes and wants to "feel" the key interaction, not stare at a flat picture of it.

The interaction is simple to describe and annoying to fake: you tap a small song card sitting at the bottom of the screen (a mini player: tiny album art on the left, a title, a small play button), and it expands into a full screen player (the album art blown up and centered, the title bigger, the play button moved down into a row of controls, the background darkened). On a real app this is one smooth morph. In a static mockup it is two pictures with an arrow drawn between them in somebody's head.

Devika does not know After Effects. She does not want to hand-animate twelve layers. She has the two screens already drawn, because she had to draw them anyway. She just wants the thing between them.

---

## 2. The real problem

Said the way she would say it to a friend: "I already drew the before and the after. Why do I have to animate the in-between by hand? The computer can see that the album art is small here and big there. It can see the play button moved. Just move it for me."

That is the actual pain. The designer is forced to specify motion twice. Once implicitly, by drawing a start state and an end state that obviously differ. Then again explicitly, by describing every tween: this layer slides 240 pixels down, scales from 48 to 320, over 300 milliseconds, with this easing. The second description is pure tax. The information is already sitting in the two frames.

Before Smart Animate (Figma shipped it in 2019), you had two bad options. Option one: use the plain "Move in / Dissolve" transitions, which animate the whole frame as one block, so your album art cannot grow while your play button slides somewhere else. Everything moves together or not at all. Option two: leave Figma, rebuild the screens in After Effects or Principle or Framer, and animate there. Now your prototype and your real design are two separate files that drift apart the moment anyone edits the design. The motion lives in a different tool from the truth.

Smart Animate kills the tax. You keep drawing start and end. It reads the difference and animates it.

---

## 3. The feature in one sentence

Smart Animate is a prototype transition that matches each layer present in both the start frame and the end frame (by layer name and its position in the hierarchy), then automatically interpolates every supported difference between the matched pair (position, scale, rotation, opacity, fill) over a chosen duration and easing curve (CONFIRMED, Figma Help "Smart Animate layers between frames" and "Prototype easing and spring animations").

---

## 4. Jobs to be done

What is Devika really hiring Smart Animate to do?

- "I already drew both states. Animate the difference for me so I do not describe the same motion twice."
- "Let each layer move on its own. The album art should grow while the play button slides, not everything sliding as one slab."
- "Keep the motion inside the same file as the design, so when I change a color tomorrow the prototype does not rot."
- "Make it feel real enough that my PM can hand a phone to a stakeholder and they just get it, in ninety minutes, without me learning a motion tool."
- "Let me tune the feel (snappy, bouncy, gentle) without touching the layers."

That first job is the whole product. Smart Animate is a difference engine for two pictures.

---

## 5. How it works for the user

Devika has her two frames: "Mini Player" and "Full Player." Both contain layers named the same way, because she built the second by duplicating the first and resizing things: "Album Art", "Track Title", "Play Button", "Background".

She goes into Prototype mode, drags a connection from the mini card to the full player, and in the interaction panel picks the trigger (On tap) and the animation (Smart Animate). She sets a duration (say 300ms) and an easing (say the "Gentle" spring, or "Ease Out"). That is the entire ask of her. She draws nothing in between.

She hits play. She taps the mini card. The album art smoothly grows from the corner thumbnail into the big centered cover, the title glides up and scales, the play button travels down into the controls row, the background fades from light to dark. All at once, each layer on its own path. It looks like a shipped app. She did not animate a single frame of it.

The one rule she has to respect, and the one that bites everyone: the layers must be named the same in both frames. "Album Art" in the mini frame and "Album Art" in the full frame morph into each other. If she had renamed it "Cover" in the second frame, Smart Animate would not recognize them as the same thing. It would fade the old one out and the new one in, a crossfade instead of a morph. Figma's own help docs say matching takes into account both the layer's name and where it sits in the hierarchy, and forum thread after forum thread traces a "why won't it animate" bug back to a rename (CONFIRMED, Figma Help; Figma Forum, multiple "animation doesn't work" threads).

---

## 6. The actual flow, step by step

Tap by tap, from Devika's screen into the machine.

1. Devika selects the connection from "Mini Player" to "Full Player" and sets Animation = Smart Animate, Easing = Ease Out, Duration = 300ms.
2. She clicks Present. Figma loads an interactive view of the prototype. Everything from here runs locally in her browser; this is not a server call per frame.
3. She taps the mini card. The runtime looks up the destination frame ("Full Player") and the transition settings on that connection.
4. The engine builds a match between the two frames. It walks both layer trees and pairs up layers that share the same name at the same spot in the hierarchy. "Album Art" to "Album Art". "Play Button" to "Play Button". "Background" to "Background". Anything present only in the start frame is marked fade-out; anything only in the end frame is marked fade-in.
5. For each matched pair, it computes the deltas of the supported properties: Album Art goes from x=16,y=620,w=48,h=48 to x=48,y=120,w=320,h=320, opacity stays 1. Play Button goes from one position to another. Background fill goes from near-white to near-black.
6. It starts a clock. On every animation frame (the browser calls back roughly every 16.7ms for 60fps), it computes a progress value t between 0 and 1 from elapsed time and the easing curve, then sets each animating property to start + (end minus start) times the eased t. Position, size, rotation interpolate numerically; fill color interpolates channel by channel; opacity lerps for the fade-in and fade-out layers.
7. After each property update the canvas redraws through Figma's normal GPU renderer. The same tile-based engine that draws the static design draws each in-between frame.
8. When elapsed time reaches the duration, t hits 1, every property equals its end value, the frame is now exactly "Full Player," and the clock stops.

The whole loop, steps 4 through 8, is the feature. Step 4 (matching) is the clever half. Steps 6 to 8 (interpolate and redraw) are the grind half.

---

## 7. Under the hood, like the engineer

Figma has published a lot about its document model and its renderer, and almost nothing about the exact code inside Smart Animate. So this section splits hard. The document model and the renderer are CONFIRMED from Figma's own engineering writing. The matching and interpolation internals of Smart Animate specifically are INFERENCE, clearly labeled, grounded in how this exact class of problem is solved everywhere (keyed list reconciliation, tweening, spring integration) and in what the feature visibly does.

### The ground truth it sits on (CONFIRMED)

A Figma file is a tree of nodes. Prior teardowns in this ledger covered it: the multiplayer document (06-18) is a tree of objects, each with a stable ID and a property map, child order kept by fractional indexing. Evan Wallace, Figma's co-founder and the author of the first renderer, describes the multiplayer system as a core part of the document model, and the file is serialized with Kiwi, a schema-based binary format he wrote (CONFIRMED, madebyevan.com/figma).

The renderer is custom. Figma did not lean on the browser to draw. In their own words, "We've implemented our own rendering engine... a highly-optimized tile-based engine with support for masking, blurring, dithered gradients, blend modes, nested layer opacity, and more. All rendering is done on the GPU and is fully anti-aliased" (CONFIRMED, Figma blog "Building a professional design tool on the web"). The engine core is C++ compiled to WebAssembly, drawing through WebGL, and Figma is now migrating that path to WebGPU specifically to get compute shaders that "move work off the CPU and onto the GPU" (CONFIRMED, Figma blog "Figma rendering: Powered by WebGPU").

Two facts matter enormously for Smart Animate and they are both already true before Smart Animate exists: every layer is a node with a stable name and a property map, and there is a fast GPU path that can redraw the canvas many times a second. Smart Animate is a thin layer that exploits both.

### The matching half (INFERENCE, grounded)

This is a keyed reconciliation problem, the same one React solves when it diffs two lists of elements by their `key`. You have two trees. You need to decide which node in tree A "is the same thing as" which node in tree B, so you can animate one into the other instead of crossfading.

The naive answer, match by position (the third child here becomes the third child there), is wrong and Figma clearly does not do it, because you can reorder layers and the morph still works, and you can add a layer in the middle without everything after it teleporting. The answer Figma visibly uses is match by a stable key built from the name plus the path of ancestor names. Figma's help docs spell out the rule precisely, and it reads exactly like a key definition (CONFIRMED behavior):

- The layer name must be identical in both frames. "Album Art" matches "Album Art"; "Album Art" does not match "Cover".
- All parent and ancestor frames must also have matching names, because the key is the whole name-path down the hierarchy, not just the leaf. Top-level frame names are the one exception (they are the start and end of the transition, so they are allowed to differ).
- When two or more layers inside the same parent share a name, the index within that parent breaks the tie: the first "Dot" matches the first "Dot".
- Text layers get a small exception: a text layer named implicitly from its content can match without identical names if their text styles match.

So the plausible implementation is: walk the start tree, build a hash map keyed by (ancestor-name-path, name, index-among-same-named-siblings) to node. Walk the end tree, build the same map. Intersect the key sets. Each key in both is a matched pair to animate. Keys only in start are fade-outs. Keys only in end are fade-ins. That is an O(n) build plus an O(n) intersection over the number of layers, using a hash map, which is the right structure because you need average O(1) "does the other frame have this exact layer" lookups and nothing here is ordered.

This also explains, exactly, the single most common Smart Animate bug. Rename one ancestor frame and every key underneath it changes, so nothing matches, so the whole thing crossfades and the designer swears it is broken. It is not broken. The key moved. The forums are full of this (CONFIRMED pattern, Figma Forum).

The concrete walk for Devika: start-frame keys include (`Full Player`-path.. no, start is `Mini Player`) `MiniPlayer/AlbumArt#0`, `MiniPlayer/PlayButton#0`, `MiniPlayer/Background#0`. End-frame keys, because top-level frame names are exempt, normalize to `*/AlbumArt#0`, `*/PlayButton#0`, `*/Background#0`. They intersect on AlbumArt, PlayButton, Background. Three matched pairs, zero fades. Perfect morph.

### The interpolation half (INFERENCE, grounded)

Once you have the matched pairs, this is textbook tweening. For each pair and each supported property (position x and y, width and height or scale, rotation, opacity, fill color), you have a start value and an end value. On each frame you need the in-between.

The time-based curves (Linear, Ease In, Ease Out, Ease In and Out, and the Back variants) are cubic Bezier easing. You hold a start timestamp; each frame you compute raw progress = (now minus start) / duration, clamp to [0,1], push it through the Bezier easing function to get eased t, then set each property to start + (end minus start) times eased t. Position, size, and rotation are plain numeric lerps (rotation lerps the angle; the renderer already composes a transform matrix per node, so this is just feeding it new numbers). Fill color lerps per channel. Opacity lerps for the fade layers. Figma exposes the custom Bezier directly: you can type a `cubic-bezier(x1, y1, x2, y2)`, the same four numbers as CSS, and y values outside 0 to 1 give you wind-up and overshoot (CONFIRMED, Figma Help "Prototype easing and spring animations").

The springs (the Gentle, Quick, Bouncy, Slow presets, and custom springs with Stiffness, Damping, Mass) are not a fixed-duration curve at all. A spring is a little physics simulation. Each frame you integrate a damped harmonic oscillator: the property has a position and a velocity, a spring force pulls it toward the target proportional to Stiffness, a damping force resists proportional to Damping, divided by Mass, stepped forward by the frame's delta time. The animation ends not at a fixed duration but when the oscillator settles (velocity and displacement both near zero). This is why a spring transition's real length depends on how far the layer travels and how bouncy you made it, and why Figma's spring editor exposes Stiffness, Damping, and Mass rather than a duration box (CONFIRMED controls, Figma Help; the integration method is the standard inference). Figma also now lets you save a custom easing or spring as a variable and reuse it across the whole design system (CONFIRMED, newer Figma Help), which is the "define the curve once, apply it everywhere" idea that section 9 steals for Rare.lab.

Crucially, where does the work happen? All of it on the client, in the browser, on Devika's laptop. There is no server in the 16.7ms loop. The matching runs once when the tap fires; the interpolation runs per frame; the redraw is the same local GPU path that draws the static canvas. Smart Animate adds no network and, between frames, no new geometry: it feeds new numbers (transforms, opacity, color) into an already-built scene and asks the renderer to draw again. Hold that thought, because it is the entire performance story and the entire Rare.lab lesson.

### The scale story, honestly reframed

An animation feature does not scale on "catalog size" the way search does. There is no inverted index and no 10 million row table in the hot path. What grows here is the number of nodes in the file being animated and the cost of redrawing them 60 times a second. So the three tiers are tiers of document and scene complexity, which is the honest version of the question.

Tier one, about 1,000 nodes (Devika's two screens, a few dozen layers each). Matching is a hash-map build and intersect over a thousand keys: microseconds. Only three layers actually differ, so per frame you touch three property sets and redraw. 60fps is trivial. Nothing here is hard. This is 99% of real prototypes.

Tier two, about 100,000 nodes (a large product file, a full design-system page, a dense dashboard with thousands of instances). Now two things could break if you were naive. First, if you re-ran the tree match every single frame, that is 100k key builds times 60 per second, 6 million key operations a second just to re-discover pairs that have not changed. That blows the 16.7ms budget on bookkeeping. The fix is obvious and almost certainly what Figma does: compute the matched-pair list and the per-pair deltas once, when the transition starts, cache it, and in the per-frame loop only touch the layers that actually differ. Per-frame cost collapses from O(nodes) to O(changed). Second, redrawing a 100k-node canvas in full 60 times a second is heavy. This is where the tile-based renderer earns its keep: it only redraws the tiles (screen regions) that the animating layers overlap, not the whole document. A morphing mini-player covers maybe a few hundred pixels of tiles; the thousands of static dashboard widgets outside those tiles are not re-rasterized. Dirty-region redraw is the thing that keeps tier two at 60fps.

Tier three, 10 million plus. A single Figma file almost never has 10 million nodes in one animating frame, so the honest statement is: the animation's own match-and-tween does not hit ten million. What hits ten million is (a) the whole document the renderer may have to carry while a small part animates, and (b) the feature running on millions of weak client machines Figma does not control, from a flagship laptop to a cheap Chromebook in a classroom. The wall at this tier is not the match, it is the per-frame redraw on the slowest device. Figma's survival moves are the ones they have actually shipped and written about: push rasterization fully onto the GPU, move expensive effects like blur off the CPU using WebGPU compute shaders, keep the engine in WebAssembly so the math is near-native, and only ever redraw dirty tiles inside the viewport so offscreen and unchanged content costs nothing (CONFIRMED direction, Figma WebGPU blog). The principle that carries across all three tiers: the only per-frame work allowed to grow is the number of pixels that actually changed, never the number of nodes that exist.

---

## 8. The retention and habit mechanic

Smart Animate's loop is a craft loop, and it is sneakier than a notification.

The hook is that motion is the part of design that used to require a second tool and a second skill, and Smart Animate hands it to you for the price of naming your layers consistently. The first time a designer sees their two flat screens turn into a real-feeling morph with one dropdown, it is a small jolt of delight, and delight in a tool is what makes you reach for it again. The loop: draw two states, connect them, press play, feel the payoff, go draw the next transition. The designer stays inside Figma for the one job (motion, interaction feel) that used to pull them out of it.

The metric it moves is engagement and retention, specifically keeping the prototype, and therefore the truth, inside Figma instead of in After Effects or Principle where it would drift and die. And there is a collaboration-virality kick on top, the same one that powers multiplayer (06-18, 10-04): a Smart Animate prototype is a shareable link a PM hands to a stakeholder in a browser, no app install, which pulls non-designers into Figma as viewers and commenters. The ninety-minute stakeholder review is a real, observed use of exactly this.

The most interesting real mechanic, though, is a behavior change Figma engineered on purpose. Because matching is keyed on layer names, Smart Animate rewards designers for naming their layers cleanly and identically across frames, and punishes sloppy naming with a crossfade instead of a morph. That quietly trains a whole generation of designers into Figma's naming discipline. A designer who has learned to keep "Album Art" named "Album Art" everywhere so their animations work is a designer whose files are now organized the Figma way, which is a soft but strong form of lock-in. The feature does not just retain users; it shapes how they work so that leaving feels costly. (I am not citing an adoption percentage here because Figma has not published one for Smart Animate specifically, and the vendor-style numbers floating around are marketing, not measurement.)

---

## 9. The lesson for Rare.lab

Rare.lab is a node-based shader and visual-effects editor that compiles a graph to shippable code, plus an embeddable runtime. Smart Animate is, almost exactly, the problem Rare.lab solves when a user animates one state of an effect into another: "morph preset A into preset B," "ease this bloom from subtle to lush," "tween these uniforms over 400ms." Figma has already walked the rake you are about to step on. Take all of it, biased to scale and performance.

1. Interpolate by stable identity, never by position. Figma matches layers by a key (name plus ancestor path plus sibling index), not by their order in a list, which is why a reordered or inserted layer does not teleport and a renamed layer silently stops morphing. Rare.lab already has stable node IDs and stable parameter names. Use them as the key. When the user tweens graph state A into state B, pair uniforms and nodes by stable ID, not by their slot in an array. A node reorder or an inserted node must not reshuffle which parameter animates into which. Give every animatable uniform a stable key so "morph A to B" always interpolates the right pairs and never swaps the glow radius into the noise scale.

2. Diff once at the start of the tween, then make the per-frame loop O(changed), never O(graph). Figma's survival at the 100k-node tier is computing the matched pairs and deltas once when the transition fires and caching them, so each frame only touches the layers that differ. Rare.lab's 60fps frame loop must do the same: resolve which uniforms differ between A and B once, build a tiny delta list, and per frame only evaluate the easing and push the changed uniforms. You have 16.7ms. Spending any of it re-diffing a graph that has not changed is the first way you drop frames.

3. This is the one that matters most for a compiler: an animation must push new uniform values into an already-built pipeline, never recompile the shader per frame. Figma's transition changes transforms, opacity, and fill, which are data fed to a renderer that is already built, not changes to the renderer itself. Rare.lab compiles the graph to code, so you must classify every node input at compile time into two bins: uniform-animatable (hot data: a float, a color, a vector that the compiled shader reads as a uniform) and structural (cold: adding a node, rewiring an edge, changing a type, which genuinely needs a recompile). Tweening may only ever touch the hot bin. If animating a parameter forces even an occasional shader recompile, you will see a stutter exactly when the motion should be smoothest. Make "can this be animated without recompiling?" a property the compiler decides and the editor surfaces, so a designer knows which knobs are free to animate at 60fps and which are structural edits.

4. Split the curve from the thing it drives, and make curves reusable first-class objects. Figma separates easing (a Bezier or a spring with Stiffness, Damping, Mass) from the property delta, and now lets you save a curve as a variable and reuse it across the system. Do the same: an easing or spring in Rare.lab is a cheap scalar function evaluated per frame, defined once, applied to many animated uniforms. The expensive thing (the compiled pipeline) is built zero times during the tween; only the cheap scalar curve runs per frame and only the uniforms update. For springs, integrate a damped oscillator per animated scalar rather than a fixed duration, so motion settles naturally, but keep that integration in the cheap hot loop next to the uniform push.

5. In the embeddable runtime across millions of installs, redraw only what changed, only where it is visible. Figma's tile-based renderer redraws just the dirty tiles the animating layers cover, and WebGPU compute shaders push the heavy effects onto the GPU. Rare.lab's runtime must re-run only the effect passes whose inputs changed this frame, and only for visible regions, culling offscreen passes. An animated uniform changing one value should dirty one pass, not force a full-scene recompute, and ten million installs should each pay only for the pixels actually moving on their screen this frame, never for the whole graph. The invariant that carried Figma through all three tiers is the one to carry: the only per-frame cost allowed to grow is the number of outputs that actually changed, never the size of the graph.

One line: Smart Animate turns "describe the motion by hand" into "draw two states and let the machine diff them," by matching layers on a stable name-key (not position), computing the deltas once, and then per frame doing nothing but cheap easing math plus feeding new numbers into an already-built GPU renderer that redraws only the dirty tiles. Build Rare.lab's animation the same way: match by stable ID, diff once, keep animatable inputs as uniforms that never trigger a recompile, make easing curves cheap reusable objects, and in the runtime redraw only the passes and pixels that actually changed.

---

## Sources

- Figma Help, "Smart animate layers between frames" (matching rules: name plus hierarchy, parent frames, duplicate-name index, text-layer exception; supported properties scale, position, opacity, rotation, fill): https://help.figma.com/hc/en-us/articles/360039818874
- Figma Help, "Prototype easing and spring animations" (Linear, Ease In/Out, Back variants, Gentle/Quick/Bouncy/Slow spring presets, custom cubic-bezier, custom spring with Stiffness/Damping/Mass, saving curves as variables): https://help.figma.com/hc/en-us/articles/360051748654-Prototype-easing-and-spring-animations
- Figma Developers, Plugin API "Motion" (reaction/transition duration and timelineOffset expressed in seconds): https://developers.figma.com/docs/plugins/api/Motion/
- Figma Blog, "Building a professional design tool on the web" (custom tile-based GPU renderer, fully anti-aliased, WebGL, C++ to WebAssembly): https://www.figma.com/blog/building-a-professional-design-tool-on-the-web/
- Figma Blog, "Figma rendering: Powered by WebGPU" (migration from WebGL to WebGPU, compute shaders moving work off the CPU, shader translation to WGSL): https://www.figma.com/blog/figma-rendering-powered-by-webgpu/
- Evan Wallace, "Figma" (co-developed the initial and next-generation rendering engines; multiplayer as a core part of the document model; Kiwi binary serialization; WebGL bypassing the browser HTML pipeline): https://madebyevan.com/figma/
- Figma Forum, "what are the layer matching rules of Smart Animate" and multiple "animation doesn't work" threads (real-world confirmation that renames break matching): https://forum.figma.com/
