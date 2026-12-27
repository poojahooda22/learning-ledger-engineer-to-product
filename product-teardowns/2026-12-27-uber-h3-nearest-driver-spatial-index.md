# Uber "cars near you": how it finds the closest drivers in milliseconds with the H3 hexagon grid

Date: 2026-12-27
Product: Uber
Feature: Nearest driver search and the H3 hexagonal spatial index underneath it

A note on scope. This is not surge pricing (torn down 2026-06-14), not batched matching and dispatch (07-02), not map matching of a moving car to the road (08-08), not ETA prediction (07-15), and not upfront fares (09-13). All of those sit on top of one quieter thing: a way to answer "which cars are near this exact point, right now" fast enough that the app feels alive. That answer comes from a spatial index. Uber built its own, called H3, open sourced it in 2018, and now runs most of its location math on it. This teardown is about that index and the one user moment it powers most visibly: the little cars that move around the map near you before you even book.

A second note on sources. Uber's own engineering blog "H3: Uber's Hexagonal Hierarchical Spatial Index" (Isaac Brodsky, June 2018) and the open H3 documentation at h3geo.org confirm the grid design: the resolutions, the 122 base cells, the 12 pentagons, the one seventh area rule, and the 64 bit index. Those are marked CONFIRMED below. How Uber wires H3 into the exact nearest driver query is not fully public, so that part is marked INFERENCE and built on the standard way this class of problem is solved. In this cloud session the pages could be read only through search excerpts, because direct page fetch is blocked by the network policy.

---

## 1. The user

Rohan is 31, standing outside Terminal 1 at Bengaluru airport at 11:40 pm, bag on his shoulder, tired. He opens Uber. Before he types anything, the map centers on him and five or six little car icons are already crawling around the roads near the pickup lane. He drops the pin on the kerb he is standing at. The app says "Finding trips nearby" and shows an estimate: a car 3 minutes away. He taps to request. None of this feels like a computer searching anything. It feels like the cars are just there.

What Rohan wants is simple and impatient: see that a ride is actually close, and get picked up before the airport marshal moves him on.

## 2. The real problem

The hard part hides behind the word "near".

At any second Uber is tracking millions of drivers, each sending a new GPS point every few seconds. When Rohan opens the app, the server has to answer one question against that moving haystack: of all those drivers, which handful are close to this one point outside Terminal 1, so the app can draw their cars and pick candidates to offer the trip to.

Doing it the obvious way does not work. You cannot loop over every driver on Earth and compute the straight line distance to Rohan, throw away the far ones, and keep the near ones. That is millions of distance calculations for one map open, and the app opens millions of times a minute worldwide. The phone cannot do it either, because the phone does not have everyone's location, and you would never ship every driver's position to every phone.

So the real problem is a filtering problem before it is a distance problem. You need a cheap way to say "only look at drivers in roughly this patch of the city" so the expensive exact math runs on fifty cars, not five million. That cheap patch is what a spatial index gives you. The whole report hangs on one idea: turn a point on the round Earth into a small fixed label for the patch it sits in, so "near" becomes "same label or a neighboring label", which is a lookup, not a sweep.

## 3. The feature in one sentence

Uber turns every driver's live GPS point and your pickup point into a hexagon cell id, then finds nearby drivers by grabbing the cells around your cell, so "who is close" becomes a fast key lookup instead of a scan over millions.

## 4. Jobs to be done

What is Rohan really hiring this for?

- "Show me that a car is actually close, before I commit." (the moving cars on the map)
- "Pick my driver from the ones who can reach me fast, not from someone across town." (candidate filtering)
- "Do it the instant I open the app, every time, even at a busy airport." (low latency at scale)
- "Keep the estimate honest as cars move around." (a grid that does not jump when a car drifts a few meters)

## 5. How it works for the user

Rohan opens the app. Three things happen that he can see.

First, his own dot appears and the map snaps to it. Second, within a moment the nearby cars appear and start moving, redrawn every few seconds as their real drivers roll down the road. Third, when he sets the pickup pin, the ETA to him ("3 min away") appears and updates. If he drags the pin two streets over, the set of cars and the ETA can change, because he is now asking about a different patch of the city.

He never sees a hexagon. The grid is invisible on purpose. All he sees is the result of a patch being looked up: a short list of close cars and a believable wait.

## 6. The actual flow, step by step

1. Rohan opens the app. The phone sends his location to Uber.
2. The server converts that latitude and longitude into one H3 cell id, a single 64 bit number naming the hexagon patch he is standing in.
3. The server asks for the cells around that one: his cell plus the ring of neighbors out to some distance (the k ring, explained below). That is a small set of cell ids, maybe 7 or 19 or 37 of them.
4. For each of those cells, the server looks up which drivers are currently inside it. Drivers keep reporting their location, and each report files that driver under the cell they are in.
5. Now the candidate set is small, say forty cars across those cells. Only now does the server do the expensive work: estimate real road ETA from each candidate to Rohan, not straight line distance.
6. The closest few are drawn on Rohan's map as moving cars, and the best candidates feed the dispatch and ETA systems from the earlier teardowns.
7. A second later every driver has moved, filed themselves under possibly new cells, and the whole thing repeats.

## 7. Under the hood, like the engineer

This is the heart of it. The job splits into two halves, and they are different: indexing (turn a point into a cell) and traversal (find the cells near a cell). H3 is built so both are cheap.

### Why a grid, and why hexagons (CONFIRMED)

Start with the naive alternative, a square grid. Lay squares over the city, label each driver by the square it is in, and to find neighbors look at the 8 squares around a square. It works, but it has an ugly flaw. A square has two kinds of neighbor: the 4 that share an edge, and the 4 that touch only at a corner. The corner neighbor is farther away than the edge neighbor. So "one step away" means two different distances depending on direction. Uber's blog puts it plainly: squares have two center to neighbor distances, triangles have three, and hexagons have one. Every one of a hexagon's 6 neighbors sits the same distance from the center.

That single distance is worth a lot. When you smooth demand across a city, or measure how supply changes as you step outward, or watch a car drift from one cell to the next, a hexagon behaves the same in every direction. Uber says this "greatly simplifies" analysis and "minimizes the quantization error" as users move through a city. Quantization error is the little lie you tell when you replace a car's true point with the center of its cell. With hexagons that lie is roughly the same size no matter which way the car moves. With squares it jumps around.

Concrete picture: imagine a driver circling the roundabout outside Terminal 1. On a square grid, as he comes around, some steps snap him to an edge neighbor and some to a diagonal corner neighbor, so the "distance to the next cell" stutters. On the hexagon grid every step to a new cell is the same size. The surge map, which Uber literally computes by "measuring supply and demand in hexagons in each city", does not flicker because of grid geometry.

### The catch: you cannot tile a sphere with only hexagons (CONFIRMED)

Here is the deep part. You cannot cover a sphere with hexagons alone. This is not an engineering limit, it is geometry. A soccer ball is the proof: it is hexagons plus exactly 12 pentagons. H3 lives with the same tax. Uber builds the grid on an icosahedron (the 20 sided die shape), projects hexagons onto its faces with a gnomonic projection, and is forced to place exactly 12 pentagons, one at each of the icosahedron's 12 vertices.

A pentagon is a scar. Around it the clean "6 neighbors, all equal" rule breaks. So Uber did something clever and cheap: it oriented the whole grid, using R. Buckminster Fuller's icosahedron orientation, so that all 12 vertices fall in the ocean. The pentagons sit out in open water where almost no rides happen. Rohan at Bengaluru airport will never touch one. Code that walks neighbors still has to handle the pentagon case (the k ring functions can return zeros where the disk crosses a pentagon, and the library offers a "safe" slow path and a "fast" path that can fail near one), but in practice land stays clean.

### The cell id: a 64 bit number that carries its own address (CONFIRMED)

Each cell is named by a single 64 bit integer, and the bits are not random. Reading from the top: 1 reserved bit, 4 bits for the mode (mode 1 means "this is a cell"), 3 reserved bits, 4 bits for the resolution (0 to 15), 7 bits for the base cell (0 to 121, which is why there are 122 base cells), then 3 bits for each finer digit from resolution 1 down to 15. Each of those 3 bit digits is a number 0 to 6. Unused trailing digits are filled with 7s.

Why this matters: the id is hierarchical by construction. There are 16 resolutions. Each finer resolution splits a cell into children with about one seventh the area (aperture 7). Resolution 0 cells average about 4,357,449 square kilometers (continent sized). Resolution 9, a common city working size, averages about 0.1 square kilometers, roughly a couple of city blocks. Resolution 15, the finest, is under 1 square meter. Because the digits are packed in order, you get a cell's parent by chopping off the low digits. No lookup, no table, just a bit mask. That is the "hierarchical" in the name doing real work: you can zoom a driver's id from "this doorway" to "this neighborhood" to "this city" with shifts and masks, which matters when the surge map works at a coarse resolution and dispatch works at a fine one off the same point.

Walk one real point through it. Rohan at roughly 13.199, 77.710 (Bengaluru airport) at resolution 9 becomes one specific 64 bit H3 id. A driver idling 200 meters away on the access road becomes a different id, probably an adjacent cell. A driver parked in the same pickup lane becomes the same id. That sameness is the whole trick: same id means same bucket in a hash map.

### The two halves, as data structures (half CONFIRMED, half INFERENCE)

Half one, indexing, is CONFIRMED: latToCell(lat, lng, res) is a pure function that returns the 64 bit id. Pure means it stores nothing and needs no database. Same point and same resolution always give the same id, on any machine, with no coordination. At Uber's scale that property is gold, because billions of location reports a day can each be labeled independently, in parallel, with zero shared state.

Half two, traversal, is the gridDisk function (older name kRing), also CONFIRMED in shape: give it a center cell and a radius k, and it returns every cell within k steps. k equals 0 is just the origin. k equals 1 is the origin plus its 6 neighbors, 7 cells. k equals 2 is 19 cells. Each ring k adds 6k cells, so the disk grows as roughly 1 + 3k(k+1). This is the neighbor query. The internal walk uses a local coordinate system on the hexagon faces (IJK coordinates) and has to rotate when it crosses between base cells, with the pentagon special case mentioned above. That internal walk is in the open source C library; the exact way Uber calls it in the live nearest driver path is INFERENCE.

Now the nearest driver query as an engineer would actually build it (INFERENCE, standard pattern):

- Keep a big in memory map from cell id to the set of drivers currently in that cell. This is a hash map keyed by a 64 bit integer, so lookups are O(1).
- Every driver location report does two cheap things: compute the driver's H3 id (pure function), and move the driver from their old cell's set to the new one. Most reports do not change the cell at all, because a car that moved 5 meters is usually still in the same resolution 9 hexagon, so there is nothing to update. That is a quiet but huge saving.
- When Rohan opens the app, compute his cell, call gridDisk(k) to get the ring of nearby cell ids, union the driver sets in those cells, and you have your candidate list. Only then compute real ETAs.

Matching and ranking are two different halves here too, exactly like a search engine. The grid does the matching half: cheaply fetch the candidate set of nearby drivers, which is the "inverted index" of this world, a map from a place key to the things in that place. The ETA and dispatch systems do the ranking half: of those candidates, who actually reaches Rohan fastest once you account for the airport exit road, the one way lanes, and current traffic. The grid does not rank. It only shrinks five million down to forty.

### The scale story at three tiers

Tier one, 1,000 drivers in one small town. Honestly you do not need H3. A single list scanned top to bottom finds the nearest car in under a millisecond. You could even ship all positions to the phone. Shipping H3 here is over engineering. The point of noting this: the index earns its keep only when the haystack is big.

Tier two, 100,000 drivers across a metro like Bengaluru. Now the full scan hurts. One map open is 100,000 distance calculations, and thousands of people open the app each second. The grid fixes it: label every driver by cell, keep the cell to drivers map, and a nearest query touches maybe 19 cells and a few hundred drivers instead of 100,000. The thing that broke was the linear scan, and the fix was turning "near" into a key lookup. One more thing breaks at this tier: picking the resolution. Too coarse (resolution 7, cells about 5 square kilometers) and a single cell at the airport holds too many cars to be a useful filter. Too fine (resolution 11) and a car crosses cells every few seconds, so you pay constant map updates and your k ring has to be wide. Uber reportedly works around resolution 8 or 9 for this kind of city math, which keeps a cell to roughly a neighborhood.

Tier three, 10 million plus drivers worldwide, billions of location updates a day, New Year's Eve spikes. Three new walls appear. First, no single machine holds the whole cell to drivers map. The fix is sharding, and H3 hands you the shard key for free: route a cell id (or its coarse parent, got by truncating digits) to a server, so all drivers in a region live on the same shard and a nearby query usually hits one shard. Second, the update firehose. Billions of GPS points a day would melt any store if each wrote a row. The fix is the pure function plus the "same cell, no write" trick: most reports are a no op at the cell level, and the writes that remain are in memory set moves, not disk rows. Third, the airport hot cell. On a surge night, thousands of cars and riders pile into the same few cells near Terminal 1, so one bucket gets huge and one shard gets hammered. The fixes are the ones every hot key problem uses: drop to a finer resolution right in that area so the crowd spreads across more cells, cap and sample the candidate set (you do not need all 3,000 cars near the airport, 100 is plenty to offer a trip), and cache the hot cells' contents for the fraction of a second they stay roughly valid.

The through line across all three tiers: the grid converts an expensive geometry problem (distance over a sphere against millions of moving points) into a cheap integer problem (hash map lookups on 64 bit keys, plus truncation for zoom and a fixed ring walk for neighbors). Geometry is computed once, offline, into the shape of the grid. The live path just does integer lookups.

## 8. The retention and habit mechanic

The habit here is quiet, which is the point. The moving cars on the map before you book are a trust loop. Cue: you open the app unsure whether a ride is even available right now, at this odd hour, at this odd spot. Action: you glance at the map. Reward: cars are already there, moving, close. That removes the hesitation that would otherwise send you to a competitor or to a kerbside auto. You did not have to request and wait to learn that supply exists. You saw it.

Which metric does it move? Mostly activation of the individual session and conversion: the share of app opens that turn into a booked trip. A believable "3 min away" with visible cars converts far better than a blank map and a spinner. It feeds retention indirectly, because the app that always shows a close car is the one you open first next time.

Real observed example: the same hexagon layer powers the surge map, and Uber has said it computes surge by supply and demand per hexagon per city. When you see "fares are higher due to demand" tied to a specific area, that is the grid being shown to you as a reason, which (handled well) reads as honesty about why the price moved, and nudges you to wait a few minutes or walk one cell over. The grid is both the engine of the close car promise and the explanation of the price.

## 9. The lesson for Rare.lab

Rare.lab is a node based shader and visual effects editor that compiles to shippable code, plus an embeddable runtime. The H3 lesson is about turning an expensive spatial sweep into a cheap key lookup, and it maps straight onto two parts of Rare.lab.

First, the editor canvas. When an artist drags a node, or the mouse hovers, you constantly ask "what is near this point": which nodes, which wires, which control handles are under or close to the cursor, which connection ports can snap. The wrong way is to loop over every node in the graph each mouse move. The right way is H3's way at flat 2D scale: lay a fixed grid over the canvas, bucket every node and port into its cell by a pure function of its position, and on a hover grab the cell under the cursor plus its ring of neighbors. Hit testing and snapping then touch a handful of candidates, not the whole graph. A 10,000 node shader graph then costs the same per mouse move as a 50 node one, because the query is a hash lookup, not a scan. Bucket once on node move, and a node that moved a few pixels inside its cell triggers no rebucket, exactly like the driver who stayed in his hexagon.

Second, and more important for the runtime, steal the hierarchical id. H3 packs resolution into the id so you get a cell's coarse parent by chopping bits, with no lookup. Rare.lab should give every compiled effect and every spatial lookup structure the same property: an id or key that carries its level of detail inside it, so that zooming a particle field or a volumetric effect from fine to coarse is a bit mask, not a re-query. For an embeddable runtime shipped to millions of devices you do not control, the same discipline that saves Uber is the one that saves you: compute the heavy geometry once, offline, into the shape of a fixed structure, and make the per frame path on the device nothing but integer lookups and a fixed small neighbor walk. The device should never sweep the whole scene to find what is near a point. It should compute one key and read one bucket.

One line: Uber made "who is near me" a hash map lookup on a 64 bit hexagon id instead of a distance sweep over millions of moving points, and Rare.lab should make "what is near this point" and "what is this at a coarser level" the same cheap key lookups, both on the canvas and in the shipped runtime.

---

## Sources

- Isaac Brodsky, "H3: Uber's Hexagonal Hierarchical Spatial Index", Uber Engineering Blog, June 2018. https://www.uber.com/blog/h3/
- H3 documentation, "Tables of Cell Statistics Across Resolutions". https://h3geo.org/docs/core-library/restable/
- H3 documentation, "H3 Cell Index" (64 bit index bit layout, modes). https://h3geo.org/docs/library/index/cell
- H3 documentation, grid traversal (gridDisk / kRing, pentagon zeros, safe vs fast). https://h3geo.org/docs/api/traversal/
- H3 open source library, uber/h3 on GitHub. https://github.com/uber/h3
- Oracle Spatial H3 edge length reference (cross check on resolution edge lengths). https://docs.oracle.com/en/database/oracle/oracle-database/26/spatl/sdo_util-h3_hex_edgelen.html
- Esri hexagon reference (cross check on resolution 0 area). https://doc.esri.com/en/arcgis-business-analyst/latest/web/understand-hexagons.html

Note: in this session the primary pages could be read only through search excerpts; direct page fetch was blocked by the network policy. Numbers marked CONFIRMED came through consistent excerpts from the sources above. The live nearest driver wiring is marked INFERENCE and follows the standard spatial index pattern, since Uber has not published that exact code path.
