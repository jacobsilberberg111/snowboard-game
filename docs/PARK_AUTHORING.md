# Park authoring

A park is pure data: a `ParkSpec` (PhoneShred/Core/ParkSpec.swift) compiled into a
`Course` with `Course(spec:)`. The sim rides the `Course`; the renderer draws it.
Nothing in a spec is hand-placed geometry: every feature is a parametric primitive
whose physics surface and render surface come from the same function, so what you
see is what you ride.

Reference parks live in PhoneShred/Core/Parks.swift:

* `ParkSpec.starfallBasin` (PhoneShred/Core/Park_Starfall.swift): the shipping park, Starfall Basin (`Course.standard`).
* `ParkSpec.auroraPeak`: the previous 1.35 km park (`Course.auroraPeak`).
* `ParkSpec.testPark`: one of every primitive on varied pitch (`Course.testPark`).
  It is the physics test bed and the best example of how to lay a park out.

## Units and frame

* Metres, m/s, degrees in specs (the compiled `Course` uses radians).
* x runs across the run (0 = centre, ±`halfWidth` = edges). z runs down the run
  (0 = top, negative downhill). y is up, measured from the 15° slope frame.
* `yaw` is always "the direction you're heading when you hit it": 0 = straight
  downhill, +90 = toward +x, -90 = toward -x. A quarterpipe at yaw 90 is a wall
  you ride into while heading toward +x, so its face points toward -x.
* Heights in feature params are relative to the base surface (the pitch profile)
  at that spot. The compiler adds the base height, including for rails.

## ParkSpec

```swift
ParkSpec(name: "My Park", halfWidth: 36, startZ: 0, finishZ: -1400,
         pitch: [PitchKnot(z: -300, degrees: 15), PitchKnot(z: -340, degrees: 22), ...],
         features: [...], props: [...], routes: [...])
```

| field | meaning |
|---|---|
| `halfWidth` | Half the run's width. 30 to 40 m suits a multi-lane park. |
| `startZ`, `finishZ` | Start gate and finish line (z). |
| `pitch` | Absolute pitch knots, z descending, linearly interpolated. Empty = constant 15°. |
| `frameAngle` | Leave at 15. The renderer tilts the world by it. |
| `features`, `props`, `routes` | Described below. |

### Pitch profile

The base surface is the integral of the pitch: `baseHeight(atZ:)`, `baseSlope`,
`pitchDegrees`. It is closed-form, so it costs nothing. `validate()` limits how
fast pitch can change:

* getting steeper (a convex rollover): at most 0.3°/m (10° over 33 m or more);
* getting flatter: at most 0.6°/m.

A rollover that is too sharp throws fast riders off the snow. Measured speed on
plain snow, starting at 13 m/s, riding straight with no tuck:

| pitch | after 100 m | after 300 m | terminal |
|---|---|---|---|
| 5° | 16.7 | 17.0 | 17.0 |
| 7° | 17.7 | 18.4 | 18.5 |
| 10° | 19.5 | 21.8 | 22.3 |
| 12° | 20.8 | 23.9 | 24.5 |
| 15° | 22.8 | 26.7 | 27.5 |
| 18° | 24.1 | 28.6 | 29.5 |
| 22° and up | 25.9+ | 30 (cap) | 30 |

Use 15° for jump lines (design speeds 25 to 28 m/s), 5 to 8° for transition
gardens (12 to 18 m/s), and 22 to 30° for steeps (cliffs, pillows, gullies).

## Features

```swift
FeatureSpec(id: "c-cliff", name: "Cliff Drop", x: -19, z: -625, yaw: 0,
            shape: .cliff(CliffParams(...)), routes: ["freeride"], entrySpeed: nil, approach: nil)
```

* `id` must be unique; routes, tests and `featureEntered` events refer to it.
  Prefix by section (`a-`, `b-`) and the ids sort in order down the hill.
* `name` is shown to the player.
* `x`, `z` is the feature's anchor: the start (uphill end) for jumps, rails, cliffs
  and pillows; the centre for pipes, balls, bowls, spines and walls.
* `routes` are the ids of the routes the feature belongs to.
* `entrySpeed` overrides the recommended speed (bots and UI hints use it).
* `approach` overrides where you ride in from (respawns, bots, banners).
  Otherwise it is 10 m before the feature on its axis.

### Jumps (kicker + sculpted deck and landing)

| shape | params (defaults) | notes |
|---|---|---|
| `.table(JumpSize)` | presets `.s .m .l .xl .xxl` | ramp 6 to 9.5 m, lip 1.4 to 3.2 m, deck 24 to 33 m, drop 3.5 to 7 m, design speed 25 to 28 m/s |
| `.tableCustom(TableParams)` | ramp 7.5, lip 2.0, width 9, deck 32, drop 5, speed 26 | |
| `.gap(GapParams)` | ramp 8, lip 2.4, knuckleDist 33, knuckleH 2.05, drop 5.5, speed 27 | ditch between lip and knuckle: come up short and you hit the face |
| `.stepUp(StepUpParams)` | lip1 1.5, faceDist 10, deckH 2.6, deckLen 40, lip2 1.0, knuckleDist 25, drop 3.5 | a step-up onto a deck with a step-down kicker at its end |
| `.stepDown(StepDownParams)` | rampUp 16, deckH 1.8, deckLen 10, lip 1.0, knuckleDist 22, drop 5.5 | ride up onto a deck, then jump down |
| `.kicker(KickerParams)` | ramp 5, lip 1.3, width 8, speed 25 | free-standing wedge, no landing sculpt; you land on whatever is downhill |
| `.hip(KickerParams)` | same | yaw it ±20 to 30°: throws you sideways |

Straight air distance off a 5 m / 1.3 m kicker on 15°, with no pop (measured):

| speed at lip | distance | peak over snow |
|---|---|---|
| 10 m/s | 15 m | 2.0 m |
| 14 m/s | 19 m | 2.3 m |
| 18 m/s | 24.5 m | 2.6 m |
| 22 m/s | 32 m | 3.2 m |
| 25 m/s | 39 m | 3.6 m |
| 28 m/s | 46 m | 4.1 m |

A full pop adds about 5 m. The preset tables are sized so a straight air at
the design speed clears the knuckle and lands on the upper half of the landing.
Landings are long and mellow (rise/run 0.13) and run out at 1:20.

### Transitions (analytic shapes)

Every wall is a `TransitionProfile`: a circular arc from the flat (0°) up to
`lipAngle` at the coping, then an optional straight `vert` extension. Its radius is
`height / (1 - cos(lipAngle))`.

| shape | params (defaults) | rideable range |
|---|---|---|
| `.halfpipe(HalfpipeParams)` | length 120, floorWidth 10, wallHeight 4.2, lipAngle 82, vert 0.3, entry 18, exit 26 | walls 3 to 5.5 m, lip 78 to 85°, floor 10 to 16 m, pitch 15 to 18° |
| `.quarterpipe(WallParams)` | `.quarterpipe`: length 30, height 3.5, lip 80, vert 0.25, deck 3, back 6, endFade 6 | 2.5 to 4.5 m |
| `.bank(WallParams)` | `.bank`: length 18, height 1.6, lip 34 | height 1 to 2.5 m, lip 25 to 45° |
| `.sideHit(WallParams)` | `.sideHit`: length 14, height 1.3, lip 38 | as bank, shorter |
| `.berm(WallParams)` | `.berm`: length 60, height 3.0, lip 42, endFade 12 | a carved turn: yaw it toward the run edge |
| `.wallride(WallParams)` | `.wallride`: length 22, height 3.0, lip 74, vert 0.5 | lip 65 to 80°; ride in at 20° or less to the wall |
| `.spine(SpineParams)` | length 24, height 2.6, lip 60, endFade 5 | height 1.8 to 3 m, lip 50 to 65° |
| `.bowl(BowlParams)` | length 34, width 22, depth 3.2, lip 78, vert 0.2, cornerRadius 9, exit 24 | depth 2.5 to 4 m; `exit` 0 makes a closed bowl |
| `.ball(BallParams)` | radius 6, height 4, fillet 3 | radius 4 to 8 m, height no more than radius |

How high a wall can be is set by energy. The surface physics is energy-exact (plus
a small arcade boost going downhill). To reach the coping of a wall of height `H`
with `a` metres of air, you need this speed toward the wall at its toe:

    v ≥ sqrt(2 g (H + a)),   g = 9.81

| wall | to reach coping | +1 m air | +2 m air |
|---|---|---|---|
| 1.5 m (bank) | 5.4 m/s | 7.0 | 8.3 |
| 3.0 m | 7.7 | 8.9 | 9.9 |
| 3.5 m (QP) | 8.3 | 9.4 | 10.4 |
| 4.5 m (pipe) | 9.4 | 10.4 | 11.3 |

Air time above the coping uses 1.4 times gravity, the same as all airs. Measured:
9.0 m/s at the toe of the 3.5 m QP peaks 0.7 m above the coping. Pipes on 18°
pitch build a lot of speed. Bots carving hard from wall to wall reach about 10 m
above the coping, so keep pipe pitch at 18° or less and length at 180 m or less.

Behaviour on transitions:

* Halfpipe, quarterpipe and bowl lips have the vert assist. On takeoff steeper
  than 62°, the horizontal velocity is squared up to 0.4 m/s back over the
  transition, so airs come back down into the pipe, not onto the deck.
* A spine gives a transfer assist: the across-ridge velocity is trimmed so you land
  on the far face.
* Walls blend steering over 10 to 35° of steepness (relative to the base slope).
  On a steep face, tilt steers along the face and gravity pulls you down it. If you
  stall on a face steeper than 30°, you turn down the fall line.
* Bail rules: a slam into a face (more than 8.5 m/s into it at more than 25°), or
  stuck on a shape below 1.2 m/s for 3.5 s.

### Natural terrain

| shape | params (defaults) | range |
|---|---|---|
| `.cliff(CliffParams)` | width 14, drop 4, faceAngle 72, landingDrop 4, landingLength 16, recoverySlope 0.1, skirt 9 | drop 2 to 6 m, face 60 to 80° |
| `.pillows(PillowParams)` | count 4, spacing 9, stepDrop 1.6, bump 0.9, width 12 | stepDrop 1 to 2 m, spacing 7 to 11 m |
| `.gully(GullyParams)` | length 120, width 16, depth 3.2, meander 4, meanderLength 60, fade 14 | depth 2 to 4 m, width 12 to 18 m |
| `.rollers(RollerParams)` | count 5, amplitude 1.1, wavelength 16, halfWidth 6 | amplitude 0.6 to 1.4 m, wavelength 12 to 20 m |
| `.moguls(MogulParams)` | length 50, width 18, amplitude 0.7, spacing 5.5 | amplitude 0.4 to 0.8 m, spacing 4.5 to 6.5 m |
| `.legacyBerm(side:length:height:)` | | Aurora's edge berms only |

Landings are graded by velocity into the surface, so steep landings are soft. A
cliff whose landing keeps dropping (`landingDrop` at least 0.8 times `drop`, over
12 to 20 m) lands at about 12 m/s into the snow, against 18 m/s for a flat bottom
(measured in the test park).

### Rails

```swift
.rail(RailParams(shape: .cRail(radius: 14, degrees: 40, drop: 0.3), style: .rail, height: 0.6))
```

| `RailShape` | geometry |
|---|---|
| `.straight(length:)` | flat bar |
| `.down(length:drop:)` | straight down |
| `.kinked(flat:down:drop:)` | flat, then down |
| `.downFlatDown(down1:flat:down2:drop1:drop2:)` | down, flat, down |
| `.rainbow(length:rise:)` | arc up and over (`rise` at the middle) |
| `.cRail(radius:degrees:drop:)` | curved in plan (+ = curves toward +x heading downhill) |
| `.sRail(radius:degrees:drop:)` | two opposite arcs |
| `.gapRail(length:)` | long straight; put a gully or cliff under it |
| `.poleJam(length:endHeight:)` | rises out of the snow; ride onto the low end |
| `.profile([LinePoint])` | straight in plan with (along, height) knots |
| `.custom([Vec3])` | anything: (along, across, height) points |

| `RailStyle` | default width | how you get on |
|---|---|---|
| `.rail` | 0.18 | ollie |
| `.box` | 1.1 | ride on from the snow (first 8 m), or ollie |
| `.ledge` | 0.9 | ride on or ollie |
| `.tube` | 0.55 | ollie |
| `.log` | 0.45 | ollie |
| `.poleJam` | 0.16 | ride onto the low end (first 3 m) |

`height` is the start height above the base surface (ignored by pole jams and
profile/custom shapes). `baseHeight` lifts the whole rail, for example onto a deck.
The rail follows pitch changes: long segments are subdivided every 3 m.

What it takes to get on (sim constants):

* Lock-on from the air: within 2.0 m laterally of a rail (box: half width + 1.4 m),
  no more than 1.5 m before its start, at least 1 m of rail left, rider between
  0.6 m below and 1.5 m above the bar, and not rising faster than 1 m/s.
  In the air you drift toward a rail lined up within 4 m (box: half width +
  3.5 m) and up to 22 m ahead, unless you steer hard away from it.
* A full ollie peaks about 1.35 m above flat snow. Keep ollie-on rails at 0.3 to
  1.2 m. A rail higher than about 1.6 m needs a kicker or a deck to ride from.
* Touching a rail or tube from the snow for longer than the late-pop grace counts
  as "Ate the rail" (grace 0.3 s). Riding into the side of a box beyond its first 8 m is "Hit the
  box".
* Grinding on 15°: a 12 m flat rail goes from 12.8 to 14.4 m/s. Grinds speed up on
  anything steeper than about 7° and stall when climbing below 1.5 m/s.

### Props (decoration)

```swift
Prop(kind: .pineCluster, x: 44, z: -320, yaw: 0, scale: 1.4)
Prop(kind: .bannerArch, x: 0, z: -600, text: "THE STEEPS", color: RGBColor(1, 0.5, 0.1))
Prop(kind: .fence, x: -30, z: -100, yaw: 0.3, length: 24)
```

Kinds: pine, pineCluster, deadTree, rock, boulder, flag, bannerArch, sign,
lightTower, fence, hut, snowman, inflatable, cone, tent, speaker, crowd, lantern,
totem. Props are visual only: the physics never reads them, so keep them off
riding lines, outside the run or between lanes.

## Routes

```swift
Route(id: "jibs", name: "Jibs", color: RGBColor(0.70, 0.36, 1.0), features: ids("jibs"), path: [
    LinePoint(x: 18, z: 0), LinePoint(x: 18, z: -340), LinePoint(x: 22, z: -370), ...])
```

* `features` is an ordered list of feature ids. `Course.features(onRoute:)` returns
  them as `FeatureLine`s.
* `path` is optional (z descending). Without it, a path is built through the
  features' approach points. Give an explicit path whenever a route has to dodge
  another route's features. Bots, respawns and route dashes follow it.
* A feature may belong to several routes (for example a finale jump on every
  route).
* `Course.guide(route:)` returns the `LineGuide` (`x(atZ:)`).
* Legacy `ParkLine` values (`.jump`, `.jib`, `.freeride`, `.finale`) map from route
  ids for the old UI and colours.

At runtime, `GameSim.currentFeature` holds the `FeatureLine` you are on (shape,
rail or kicker), and `FeelEvent.featureEntered(id:name:)` fires when it changes.

## Spacing rules

1. Jumps: the next feature on a line starts at least 10 m past the previous
   landing's end (the runout).
2. Rails: from one rail's end to the next one's start, leave at least 0.6 × speed
   (16 m at 25 m/s). Leaving a rail pops you up for about 0.5 s. The test park's
   jib line went from 1 bail per run to none at this spacing.
3. Lanes: keep at least 4 m of clear snow across between features in neighbouring
   lanes, and keep each route's corridor clear of other routes' features. The
   test park keeps x -3 to 3 clear from z -600 to -1080 as a shared corridor.
4. Respawn: bails respawn on clear snow up to 24 m (`Course.respawnRunIn`) uphill
   of the feature. "Clear" means a 3 × 3 sample grid (±1.5 m across, ±3 m down)
   with no kicker ramp, no analytic shape, a gradient under 0.1, and no rail
   within 2.5 m. Leave such a spot before every feature.
5. Walls (berm, QP, bank, side hit, wallride) may lean on the run's edge. Their
   centre only has to be inside the run. Everything else must fit inside
   ±`halfWidth`.
6. Transition gardens ride best on 5 to 8° (12 to 18 m/s). Halfpipes ride best on
   15 to 18°. Don't put a pitch change inside a feature's footprint.

## Validation

`ParkSpec.validate()` returns a list of problems (empty = good):

* missing or duplicate ids, and routes that reference unknown ids;
* pitch changes that are too sudden;
* features outside the run's width or length;
* overlapping footprints. Bounding boxes are tested first, then the actual snow,
  at 1 m resolution where both features contribute more than 5 cm. Rails may cross
  terrain.

Then ride the park with the bots in Tools/simtest/main.swift:

```swift
let c = Course(spec: .myPark)
let plan = routePlan(c, "jibs")            // the route's features, z descending
let r = parkBot(plan: plan, course: c, route: "jibs", verbose: true)
check(r.finished && r.bails == 0, "my park jib bot")
```

`parkBot` rides the route's guide path, tucks or checks speed to each kicker's
`entrySpeed`, ollies onto rails, steers around features that aren't in its plan,
and logs launches, grinds and bail reasons. Also run the fuzz (random
steer/pop/tuck for full runs). It must stay finite and in bounds. Run everything with:

    SWIFTC=/path/to/swiftc Tools/simtest/run.sh

## Rendering notes

* `Course.meshLines(minX:maxX:minZ:maxZ:coarse:)` gives the rows and columns a
  terrain mesh should use: a coarse base grid, every shape's key lines (toes,
  copings, deck edges, exact for axis-aligned shapes) and fine lines across curvy
  parts (`TerrainShape.detail`, 0.2 to 0.6 m).
* `Course.sampleHeights(xs:zs:terrainOnly:)` samples heights on those lines, base
  surface included. `terrainOnly` leaves out free-standing kicker ramps, which are
  drawn as separate meshes.
* `Course.suggestedSpacing(x:z:)` gives the local mesh density for adaptive
  meshing.
* `Course.surface(x:z:)` gives height, gradient, normal, steepness and the
  kicker/shape under a point, with analytic gradients for shapes. Lookups go
  through a spatial hash and are cheap enough for per-vertex use.
* `Rail.points` is the rail's 3D polyline, with base height already added.
  `Rail.point(at:)` and `Rail.tangent(at:)` take arc length. `RailStyle` and
  `width` choose the look.
* Each `TerrainShape` has `kind`, `id`, `name`, `minX/maxX/minZ/maxZ`,
  `keyLines`, and `point(s:t:)` (local to world), for decals, dye lines and
  coping strips.
* `Course.props` and `Route.color` are visual-only data.
