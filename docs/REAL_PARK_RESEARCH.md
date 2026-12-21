# Real Terrain Park Research (for level design)

Purpose: replace the "3 straight slopes with evenly spaced features" park with something that reads like a real mountain. Written for a designer authoring a park in data (positions, sizes, spacing).

**Confidence tags.** `[S]` = taken from a cited source. `[H]` = industry/design heuristic from general park-building knowledge, NOT verified by a fetched source (treat as tunable starting values). `[G]` = game-tuning suggestion (arcade scale). Where no source was found, this doc says so.

**Honest limits of the research.** Resorts do not publish jump-by-jump dimensions, and park builders keep specs private. NSAA says standards are "impossible" because of rider/snow variability (see the Springer/ASTM search results below). ASTM is still drafting a jump design guide (ASTM WK95801, https://www.astm.org/membership-participation/technical-committees/workitems/workitem-wk95801); terminology standard ASTM F3237 only defines jump profile terms (deck, knuckle, landing; https://dinmedia.de/en/standard/astm-f-3237/371905532). Several pages (Whistler, REI, FIS SBX PDF, Mammoth fact sheet) were blocked or unreadable. Numbers below mix sourced facts with clearly flagged heuristics.

---

## 0. Why the current park looks "AI/mathematical" (diagnosis)

Real parks differ from a generated one in five ways:
1. **Not one park, a district.** Park City has five named parks + two pipes on different lifts/trails ([parkcitymountain.com](https://www.parkcitymountain.com/the-mountain/about-the-mountain/terrain-parks.aspx)); Mammoth has 10 parks (2 XL, 3 L, 2 M, 3 S), 110 jibs, 50+ jumps, 30+ transition features, two pipes ([Mammoth park map](https://www.mammothmountain.com/on-the-mountain/unbound-terrain-parks/unbound-park-map)); Laax has 90+ obstacles over 4 parks ([FIS](https://www.fis-ski.com/snowboard-park-and-pipe/news/2018-19/articlelaax)).
2. **Lanes converge and diverge.** Park City's 3 Kings: four trails converge, three medium options (rails / jumps / mini pipe) funnel into one rail garden that returns to the lift [S].
3. **Parks are small shaped corridors on a winding trail**, not the whole hill; the terrain between them (cat tracks, rollers, trees, cruiser groomers) is a large share of the run.
4. **Feature sizes ramp inside a line and across parks** (S -> M -> L -> XL) and are signed at each takeoff [S, Burton].
5. **Variety of feature *types* and rhythm**: groups/clusters with gaps, not a metronome of identical spacing. Jump lines of 3, rail gardens (a cluster of many rails side by side), a pipe, a stray weird feature, a natural-terrain section.

---

## 1. Macro structure

### 1.1 Trails, pitch, width
| Item | Value | Source |
|---|---|---|
| Beginner pitch | ~6-25% (3.5-14 deg); some master plans use 8-12% | [S] Summit Daily / Wikipedia Piste summaries via search (https://www.summitdaily.com/explore-summit/explore-summit-magazine/green-blue-and-black-how-ski-areas-rate-their-terrain/) |
| Intermediate pitch | ~25-40% (14-22 deg) | [S] same |
| Expert pitch | >40% (>22 deg), often ungroomed, narrower | [S] same |
| Width rule of thumb | trail width in metres >= fall-line slope in percent (Europe) | [S] search summary; no official alpine width standard found |
| Ski cross average slope | ~11 deg +/- 2 (flatter often better) | [S] FIS Ski Cross Course Guidelines (https://res.cloudinary.com/fis-production/image/upload/v1536920570/fis-prod/assets/Ski_Cross_Course_Guidelines.pdf); snowboard cross analogous |
| Terrain park pitch | Park Lane at Breck "features a longer, milder pitch" than Freeway [S, https://www.breckenridgeskiandsport.com/?p=3702]. Jump parks sit on **~8-14 deg intermediate slope (15-25%)**; pipes need ~17-18 deg avg (PyeongChang Olympic pipe avg inclination) [S, search result]; steeper only for big natural features | [H] unless noted |
| Typical groomed trail width | 25-60 m; park corridors 30-60 m for 2-3 lanes; cat tracks 8-15 m | [H] |

### 1.2 How the mountain is organised (observed patterns)
- **Parks by ability, each on its own trail/lift** [S]: Park City: Little Kings (XS/S jumps, boxes, rollers, berms, under a beginner lift), Pick Axe (M), 3 Kings (M-L, "flagship", rail garden, mini pipe), Pick n Shovel (L), Eagle Superpipe (22 ft, 550+ ft long, visible from the base parking lot), mini pipe (13 ft). Gotcha Cut-off connects two parks so one run can combine them.
- Breckenridge [S, https://www.breckenridgeskiandsport.com/?p=3702]: Eldorado (small, Peak 9), Highway 9 (medium, incl. a new triple-jump line; shares Peak 9 with Eldorado so one run covers both), Park Lane (largest, Peak 8, experts, tube/flat box/down rail/big jumps). Freeway = flagship comp park at Peak 8 base (freeskier/whitelines results, undated).
- Laax [S, FIS + search]: Beginner park; Ils Plauns (medium, rails/boxes/kicker lines, between Crap Sogn Gion and Alp Dado); P60 (>=1,000 m slope length, "pro line of four Olympic-size kickers", rails, boxes, pyramid walls); NoName (big features + 200 m x 22 m superpipe, 6.9 m record air; starts at the summit); plus a mini pipe next to the pipe for first tries. Crap Sogn Gion slopestyle is at ~2,250 m.
- Whistler Blackcomb Highest Level: **1,720 ft long, 485 ft vertical** (~524 m / 148 m, avg ~16 deg), XL; jumps 40-80 ft; large tables, spines, rails ([whistler.com](https://www.whistler.com/skiing/terrain-parks/), [Teton Gravity](https://www.tetongravity.com/News-Whistlers-Blackcomb-Nintendo-Terrain-Park-Getsa-Major-Upgrade-6501407)); named large jump "Kong" [S]. Features built around a former lift line (Shack Left, Chairhit) [S].
- Mount Snow Carinthia: nine parks on two lifts ([Wikipedia](https://en.wikipedia.org/wiki/Terrain_park)) [S].
- Mammoth Main Park: advertised as the largest, large jumps, technical rails, 22 ft pipe; 4 XL jumps + 16 jibs in an older listing [S, undated]. South Park is the longest park at 0.75 mi (1.2 km) [S].
- Park length data points [S]: Highest Level ~525 m; Laax P60 >= 1 km (older guide ~1 km w/ ~30 obstacles; newer source says 2 km); Mammoth South Park 1.2 km; Sochi 2014 slopestyle course 635 m; slopestyle courses generally ~700 m. => a "big park" is 0.5-1.2 km of trail with 15-40 features; a small park 200-400 m with 6-12 features.

### 1.3 Winding, not straight
Sourced evidence is thin (no resort publishes centreline curvature). Design heuristics [H]:
- Trails follow the **fall line locally** but the hill is a series of spurs and bowls, so the centreline S-curves with 150-400 m radius; heading changes of 20-60 deg between segments.
- **Splits/merges**: a trunk run splits around an island of trees or a ridge and rejoins 150-300 m later (3 Kings does this in reverse: 4 trails converge). Use an island (trees/rocks, 10-30 m wide) as the divider.
- **Cat tracks** (flat, narrow, traversing connectors) join parks across the hill; ride them at low pitch (2-4 deg) with a cambered side bank. Roller and "pump" sections are common on them.
- **Cross-slope variation**: groomed runs are crowned or banked into gully sides; build a left/right bank of 1-4 m height on the outside of turns. Side walls/natural halfpipe gullies exist (Mt Baker's banked slalom drops into a natural halfpipe; [Snowboarder's Journal](https://thesnowboardersjournal.com/blogs/curated-content/the-2014-legendary-banked-slalom-ice-capades-at-mother-baker)).
- **Natural terrain between parks**: tree runs, bowls, cornice drop-ins, wind lips, cliff bands. Mammoth-style parks are "parks within a mountain" rather than separate worlds.
- **Pitch varies along a run**: steep headwall (20-30 deg) -> bench/flat (5-8 deg) -> steady slope (10-14 deg) -> runout. Parks sit on the bench/steady slope, not the headwall.

---

## 2. Lines and features

### 2.1 Size classes
Source basics: sizes XS/S/M/L/XL are **relative to each resort**, signed at the takeoff, orange-oval signs ([Burton](https://www.burton.com/discover/s/article/terrain-park-guide-for-beginners), [Wikipedia](https://en.wikipedia.org/wiki/Terrain_park), WinSport sign https://www.winsport.ca/assets/images/Safety/10469_S-M-L-XL-sign_11x17.pdf). Wikipedia's rough scale (note: its "height" is really jump length/gap in common usage) [S]: small = surface-level rails/boxes and short jumps; medium = 10-30 ft jumps; large = 30-90 ft. Slopestyle comp: jumps 55-70 ft (17-21 m) gap [S, NBC/Dew Tour results].

Suggested data table (tabletop jumps, gap measured lip-to-landing-start) [H, consistent with the sourced ranges]:

| Size | Gap (m / ft) | Lip height (m) | Takeoff ramp length (m) | Deck length (m) | Landing length (m) | Landing width (m) | Rider speed |
|---|---|---|---|---|---|---|---|
| XS | 2-3 / 6-10 | 0.3-0.5 | 3 | 1-2 (roller) | 4 | 6 | slow |
| S | 4-6 / 13-20 | 0.6-0.9 | 4-5 | 3-4 | 6-8 | 8-10 | slow-med |
| M | 8-12 / 26-40 | 1.0-1.5 | 6-8 | 6-10 | 10-14 | 10-12 | med |
| L | 14-18 / 45-60 | 1.5-2.2 | 8-10 | 12-16 | 16-22 | 12-14 | fast |
| XL | 20-27 / 65-90 | 2.2-3.0 | 10-14 | 18-24 | 24-30 | 14-18 | very fast |

Sourced geometry notes: terminology = takeoff (lip) / deck (table) / knuckle (transition to landing) / landing [S, ASTM F3237]; engineered jump research says a wider/longer landing allows a bigger jump, and the "sweet spot" length should be >= 2/3 of the deck length [S, search summary of Springer papers: https://link.springer.com/article/10.1007/s12283-015-0182-6, paywalled/redirected, so only the summary was seen]; beginner-jump guide (dirt, not snow) puts landing-to-next-takeoff spacing at 22-26 ft [S, weak].

### 2.2 Jump lines
- **Sets of 3** are the standard: Breck added a "triple jump line" (Highway 9) [S]; Laax P60 pro-line has four kickers [S]; Sochi slopestyle had three progressively bigger jumps [S]; comps use 3 jump sections [S].
- 2-4 tables in a row; **progressive** (S-M-L or M-L-XL) in progression parks, **same size** in a "flow line" at lower levels, **two-lane** pairs (a line with two takeoffs, e.g. a 30 ft jump with two takeoffs, Mammoth [S]).
- Distances (landing end of jump N to takeoff lip of N+1) [H]: S: 10-14 m; M: 14-20 m; L: 20-30 m; XL: 30-45 m. Rule: gap between landing end and next lip ~ 1.0-1.5x the preceding jump's gap, so that the rider has 1-2 s on snow (speed check/ re-adjust) between jumps.
- Landing decks ("transition landings") are steep, 25-35 deg on the first 60% then flatten into the runout; takeoff angle 20-28 deg for M-XL [H].
- Parallel lanes: **center-to-center spacing 14-20 m**, with a 3-6 m snow wall or bamboo/rope between landings [H].
- Variants [S, Wikipedia]: table top, step-up, step-down, gap, hip (one angled landing), spine (landing on both sides), channel gap, wedge/pyramid.

### 2.3 Rail / jib lines ("rail garden")
No numeric sources found for snow rail lengths. Heuristics [H]:
| Feature | Length (m) | Height (m) | Notes |
|---|---|---|---|
| Flat box (S) | 3-5 | 0.3-0.4 | entry from flat or small bump |
| Flat rail (S/M) | 3-6 | 0.4-0.6 | |
| Down rail (M/L) | 4-8 | 0.5 start, descends 0.8-1.5 | 15-30 deg down |
| Flat-down / down-flat | 6-10 | 0.5-1.2 | |
| Kink rail / rainbow | 4-7 | 0.6-0.9 | |
| C-box / tube / barrel | 4-6 | 0.4-0.6 | |
| Wallride | 6-10 | 1.5-2.5 wall | |
| Bonk / log / tree / picnic table / mailbox | 2-6 | 0.3-0.6 | "urban objects" mimic stair handrails and benches [S, Wikipedia] |
| Pole jam, tap feature, pyramid | -- | -- | [S, Wikipedia] |
- Sequences of 3-6 features per lane; lanes 5-8 m apart in a rail garden so they share a runout [H]; spacing between consecutive features in a lane 6-12 m (S/M), 10-18 m (L).
- Jibs usually factory-built steel/plastic with UHMWPE surfaces [S, Wikipedia] -> visually: bright metal, black/yellow plastic, stands.
- Rail features may be set into **hip/bump-to-rail** entries (take a small bump before the rail) [S, Wikipedia: "jibs requiring small jumps to mount"].
- Comp slopestyle rail sections: e.g. straight rail off a ledge; a rail on a ledge with two down rails below it (PyeongChang) [S]; Olympic format: min 6 sections, min 3 jump sections, min 2 line choices [S].

### 2.4 Pipes and transitions
| Item | Value | Source |
|---|---|---|
| Superpipe wall height | ~22 ft (6.7 m) (standard since mid-2000s); Laax raised some to 24 ft | [S] Snowbrains (https://snowbrains.com/the-22-foot-superpipe-from-hand-dug-trenches-to-precision-cut-giants/), FIS Laax |
| Width | ~64 ft / 19.5-20 m (Olympic 19-22 m); Laax NoName 22 m | [S] |
| Length | 400-600 ft / 122-183 m typical; Olympic min 150 m, rec 170 m; X Games ~567 ft; Park City Eagle 550+ ft; Laax NoName 200 m | [S] |
| Pitch | avg 17-18 deg (PyeongChang) | [S] |
| Walls | near vertical, long smooth transition; vertical top 0.3-0.5 m | [S] Snowbrains |
| Mini pipe | 11-13 ft (3.4-4 m) walls; Mammoth 11 ft, Park City 13 ft (changes through season) | [S] |
| Cut by | Zaugg Pipe Monster on a snowcat | [S] |
- Quarterpipe: single wall, 3-6 m (small) to 6-8 m at big events [H]; Mini pipe placed next to the full pipe for beginners [S, Laax].
- Placement: Park City's superpipe is visible from the base lot (a spectator/billboard feature) [S]; Laax NoName starts at the summit [S].

### 2.5 Banked slalom and boardercross
- **Mt Baker Legendary Banked Slalom** [S]: runs down a natural gully, ~2 min, icy ruts, steep berms, unexpected corners, drops into a natural halfpipe after long mellow sweepers; hand-set each year; one early Wikipedia snippet: ~500 ft course with 15 gates [weak]. Sources: https://en.wikipedia.org/wiki/Mt._Baker_Legendary_Banked_Slalom, Snowboarder's Journal link above. For the game: banked turns of 4-6 m height alternating left/right every 20-40 m.
- **Boardercross (SBX)** [S, FIS race minutes via search]: e.g. Mont-Sainte-Anne WC 2024: 1020 m long, 37 elements, 22 features; Cortina 2024: 99 m vertical (-> avg ~5.5 deg over 1 km). Elements = berms, rollers (wave sections), jumps, step-ups, "pumps". Specific widths not found (FIS SBX PDFs unreadable); [H] width 25-40 m, berms 1.5-3 m high with 15-25 m radius, rollers 6-12 m wavelength x 0.5-1.2 m amplitude, jumps 6-15 m gap.

### 2.6 Natural features (no sourced dimensions found; heuristics)
Cliff drops (3-10 m), pillows/cornices (2-5 m), wind lips (1-3 m), side hits (small kickers along trail edges, 3-8 m gap), gullies/natural halfpipes (5-15 m wide, 1.5-4 m walls), tree jibs / tree-well slalom (trees spaced 4-8 m), cat-track kickers, "transfers" (bump-to-bump) -- place along trail edges and in the trees near the parks so riders can diverge from the groomed line [H].

### 2.7 Weird/creative features at known parks
Found in sources: rainbows, barrels, tubes, mailboxes, picnic tables, benches, trees/logs, pole jams, wallrides, pyramid walls, a rail section built around a former lift line (Whistler Shack Left/Chairhit), lift-tower feature (Mammoth, old list), "industry pipes" (Laax P60), 30 ft jump with two takeoffs (Mammoth). Nothing more specific was verified.

---

## 3. Spacing and flow rules

Sourced [S] (Burton, Whistler/REI summaries): drop-in call out; rider in front has right of way; keep spacing; scope run first; look above/below before crossing lanes; **spectators stand fully outside the landing zone or past the last feature**; rule of thumb: wait until the rider ahead clears the **next** feature before dropping in; park entrances/exits are designated, areas fenced off, rules on a large sign at the top; size signs at each takeoff.

Heuristics for game data [H/G]:
- **Run-in** before the first jump of a line: 25-40 m (S/M), 40-70 m (L/XL); the first feature must be reachable at *its* intended speed; in-game, use a flat-ish start deck 8-12 m long below a "drop-in" lip.
- **Time between features:** target 1.5-3 s of ground time (S/M), 2-4 s (L/XL). At arcade speeds of 12-20 m/s that is 20-50 m centre-to-centre.
- **Rhythm:** cluster 3 features, then 40-80 m "breather" (flat/roller/turn), then next cluster. Never use the same gap twice in a row.
- **Speed checks:** a short flat or uphill roller before a larger jump; a berm turn between lines.
- **Chaining:** lines should end on a common **runout** that funnels into a cat track or back toward the lift; lines should not cross unless there's a >=10 m clear zone.
- **Lane separation:** snow walls/ropes between landings; no feature takeoff inside another's landing envelope. Keep a landing envelope = landing width x (landing length + 8 m runout).
- **Line starts:** a drop-in deck (platform ~6 x 6 m) with one sign; a start shack or flag gate for event runs. **Line ends:** the runout opens into a gathering area / cat track.
- **Spectators:** along the lift side, at the base of the last jump (outside landing), and at the top deck.

---

## 4. Dressing / decoration

What real parks look like (mostly [H]; confirmed items marked [S]):
- Features signed XS-XL at takeoff, orange oval signs, big rules sign at the park top [S, Burton, Wikipedia].
- Park fenced/roped off with orange fencing or ropes, designated entrance/exit [S, Burton].
- Boundary markers: bamboo poles with coloured flags (blue/red/black) along lines; orange snow fencing; hay bales at pipe ends [H].
- Groomed corduroy on landings and runouts; raw, sculpted, sharp edges on takeoffs/knuckles; dark "dirt/slush" streaks on lips; snow sidewalls 1-2 m high with cut tracks [H].
- Start shacks / timing huts / event scaffolding, banners and sponsor flags, speakers, flood lights/night lighting poles along pipes [H].
- Lift lines alongside the park (people on chairs watch the features; Park City's pipe is visible from the base) [S].
- Park crew vehicles: snowcats + a pipe cutter; shovelers; a hand-dug feel [S, Snowbrains].
- Jibs: shiny steel rails, black UHMWPE boxes, yellow/orange bases [S/H].

**Sign placement (to stop overlap):** one size sign **per line start**, placed 2 m left of the first takeoff (outside lane); never sign each feature in a lane; rail garden = one board at the entry; difficulty ovals only at park entrances (one per park) and at splits; minimum 12 m between any two sign billboards; signs face uphill; nothing in a landing envelope. In data: `sign.pos = line.startPos + lane.leftNormal * (laneHalfWidth + 2)`, with an assert that no two signs are <12 m apart and none within any feature's landing AABB.

**HUD note (from user complaint):** combo/score popups should not occlude the features: keep popups in a fixed screen zone (top-centre or side), small and short (<1 s), and cap concurrent popups at 2.

---

## 5. Blueprint: ~2.5-3 km game mountain

Total centreline ~2.8 km, ~330 m vertical (avg ~7 deg; use 12-18 deg in parks, 4-6 deg on connectors, 22-28 deg on a headwall). Heading S-curves with 3 major bends. Park zones are *corridors* 40-60 m wide off a ~100 m wide trunk.

| # | Zone | Dist from top (m) | Length | Pitch | Terrain character |
|---|---|---|---|---|---|
| 0 | Summit / drop-in / big headwall | 0-150 | 150 | 24 deg | steep, wind lips, cornice entry, rocks; sign "choose your run" |
| 1 | Natural gully run + trees | 150-500 | 350 | 14-18 | gully with 2 m walls, 3 side hits, tree island splitting the run |
| 2 | **Park A: Rookie Flow (S)** | 500-800 | 300 | 9-11 | wide, gentle; 2 lanes |
| 3 | Cat track east + rollers | 800-1000 | 200 | 3-4 | narrow, bank turns, 4 rollers |
| 4 | Bench / lift line | 1000-1100 | 100 | 6 | flat, speed check |
| 5 | **Park B: Main (M)** | 1100-1600 | 500 | 11-14 | 3 lanes, rail garden, jump line; includes mini pipe |
| 6 | Merge / split island | 1600-1750 | 150 | 8 | trunk splits to B and D |
| 7 | **Park C: Banked Slalom / SBX** | 1750-2150 | 400 | 8-10 | gully-based; 10 berms, 6 rollers, 2 jumps |
| 8 | **Park D: Big Line (L/XL) + Superpipe** | 2150-2700 | 550 | 13-16 | XL jumps, rail line, pipe at the side |
| 9 | Finish / spectator / DJ area | 2700-2850 | 150 | 3 | lifts, lights, banners |

### Zone details (positions are distance along the zone, x = lane offset, m)
**Park A: Rookie Flow (S/XS)**
- Lane L (x=-10): drop-in deck at 20; XS roller 40; XS roller 62; S table (gap 4, deck 3) 90; S table 115 (spacing ~25).
- Lane R (x=+10): flat box 45, flat box 70, tiny kinked rail 95, funbox 125.
- Berms: 2 mini berms at 150 and 180 (1 m high).
- Signs: 1 at the entry (green oval), 1 per lane start.

**Park B: Main (M)**, three lanes ~16 m apart
- Lane 1 jump line (x=-18): drop-in 30; run-in 40; M1 (gap 8, deck 6, land 10) at 70; M2 (gap 10) at 100; M3 (gap 12) at 135; lane ends in funnel.
- Lane 2 (x=0) rail garden: flat-down rail 70; C-box 92; kink rail 112; tube 135; wallride 160; flat box 185.
- Lane 3 (x=+18) flow line: 4 mixed features (hip, spine, step-up, step-down), spacing 25-35 m.
- Mini pipe (11 ft; here 3.4 m) at 330-450 off to the right with a 20 m gap.
- Common funnel at 300 into rail garden (3 Kings pattern [S]).
- Features sequence after funnel: mailbox + picnic table + bonk lined up on a 6 m wide lane.

**Park C: Banked slalom / SBX**
- Entry berm pair at 30; alternate L/R berms every 28-36 m, height 2-3 m, radius ~20 m; 3 roller sets (4 rollers each, wavelength 8 m, amplitude 0.6 m); 2 jumps (gap 8 m, 10 m) at ~250 and ~340; finish stretch with a final roller. Width 30 m. Timer gate at start and end (flags).

**Park D: Big Line**
- Lane A XL line (x=-15): start deck at 20; run-in 60 m; XL1 (gap 20, deck 18) at 80; spacing 35; XL2 (gap 24) at 140; spacing 45; XL3 (gap 27) at 220. Landing rib / banner at the end.
- Lane B (x=+15) L line: L1 gap 14 at 80; L2 gap 16 at 125; L3 gap 18 at 175 (progressive, 45 m spacing).
- Rail line (x=+40): down-rail 100, kink 130, flat-down 165, big rail to wallride 205, bonk bonk 235.
- Superpipe (22 ft; in game use ~6 m walls, 18-20 m wide, 130-170 m long, 17 deg) at x=-70, entrance at 100, with its own drop-in and pit area; spectators along the east side.
- Quarterpipe (5-6 m) mid-way at x=-50 as a "transfer" option.

### Natural / secret stuff between parks
- Zone 1: 3 side hits (gap 4-6 m) along the left edge at 220, 280, 340; cliff drop 5 m behind a tree island at 400.
- Between B and C: tree run (trees 5-8 m apart) with a log jib and 2 pillow kickers.
- Between D and finish: wide gully "natural halfpipe" (2.5 m walls, 70 m long).
- Big-air bonus: a 30 m gap over the access road at ~1500 m (road gap).

### Tuning for arcade [G]
- Compress gaps by ~0.6-0.7x vs. the realistic table above if player speed is ~12 m/s and airtime needs to be <1.5 s for S/M.
- Keep at least one "wow" XL feature per park D and a recurring leitmotif (e.g. a yellow wallride).
- Total features: A: ~10, B: ~22, C: ~20 elements, D: ~25, natural: ~12 -> ~90, comparable to Laax's 90+ obstacles [S].
- Dressing budget: fence ropes, 1 sign per lane start, ~6 banners, 2-3 lifts visible, 1 DJ stage at the finish.

---

## Source list
- Wikipedia, Terrain park: https://en.wikipedia.org/wiki/Terrain_park
- Burton, Terrain Park Guide: https://www.burton.com/discover/s/article/terrain-park-guide-for-beginners
- Park City terrain parks: https://www.parkcitymountain.com/the-mountain/about-the-mountain/terrain-parks.aspx
- Breckenridge guide: https://www.breckenridgeskiandsport.com/?p=3702
- Mammoth Unbound park map: https://www.mammothmountain.com/on-the-mountain/unbound-terrain-parks/unbound-park-map
- FIS Laax: https://www.fis-ski.com/snowboard-park-and-pipe/news/2018-19/articlelaax
- Whistler Highest Level: https://www.whistler.com/skiing/terrain-parks/ (via search snippet; page itself 403), https://www.tetongravity.com/News-Whistlers-Blackcomb-Nintendo-Terrain-Park-Getsa-Major-Upgrade-6501407
- Superpipe: https://snowbrains.com/the-22-foot-superpipe-from-hand-dug-trenches-to-precision-cut-giants/
- Slopestyle/Olympic structure: https://www.nbcolympics.com/news/scope-out-olympic-snowboard-slopestyle-course-genting-snow-park, https://www.nbcsports.com/olympics/news/sochi-2014-slopestyle-skiing-snowboarding-course
- Banked slalom: https://en.wikipedia.org/wiki/Mt._Baker_Legendary_Banked_Slalom
- ASTM WK95801 / F3237: links above
- Not found / blocked: Snow Park Technologies design guide, NSAA size definitions, jump-by-jump specs, FIS SBX dimensions, rail dimensions in snow parks, alpine trail width standard, cat-track standards.
