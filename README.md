# Phone Shred

Your phone is the snowboard. A pixel-art, PS2-style snowboarding game for iPhone (SwiftUI + SceneKit + CoreMotion). v1 is a single park with one kicker, one rail and one box.

## Requirements

- Mac with Xcode 16+
- An iPhone. Motion controls need a real device; the Simulator shows debug buttons instead.

## Run

1. Open `PhoneShred.xcodeproj`.
2. Select the PhoneShred target, then Signing & Capabilities, and pick your Team. Change the bundle id (`com.example.phoneshred`) if needed.
3. Choose your iPhone and press Run.

Fallback: if the project file gives trouble, install XcodeGen (`brew install xcodegen`) and run `xcodegen` in the repo root to regenerate it from `project.yml`.

## Controls

**Riding:** hold the phone upright in portrait like a board. Tilt left/right to carve. Tip the top away from you to tuck (go faster); tip it back to brake.

**Ollie:** jerk the phone up.

**Kicker:** time goes slow-mo. Toss, spin and catch the phone:
- Flat spin: 180 / 360 / 540
- End over end: backflip / frontflip
- Barrel roll: wildcat / tamedog
- Mixed rotations: corks / rodeos / misty
- Wonky catch: sketchy landing, or a bail

**Grabs:** only on airs without a toss. Press and hold a screen edge (top = nose, bottom = tail, sides = indy / melon) and release before landing.

**Rails:** ollie onto it. No turn = 50-50. Turn the phone 90 degrees flat = boardslide / lipslide. Tilt to stay balanced.

## Project layout

- `PhoneShred/App` - app entry point and settings
- `PhoneShred/Core` - pure Swift game logic, testable on any platform
- `PhoneShred/UI` - SwiftUI menus and procedural pixel art
- `PhoneShred/Game` - SceneKit scene and CoreMotion input

The Xcode project uses a folder-synchronized group, so any file added under `PhoneShred/` is built automatically.

## Known untested bits

- Built without Xcode, so the first build may need small fixes.
- Motion thresholds and sign conventions (steering direction, rail view counter-rotation) need tuning on a real phone. There are Invert Steer and Flip Rail View settings for this.
- No sound yet.
