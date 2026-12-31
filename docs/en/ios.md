# iOS build

**Status: personal sideload, simulator-verified.** The desktop `vera20k` binary runs
as an iOS app: winit starts UIApplicationMain from its event loop and the game draws
through wgpu on Metal. On iOS 26.5 simulators (iPhone 17 Pro, iPhone 16e, iPad Air
11-inch) it plays the intro movie, skips it with a tap, reaches the shell, starts a
skirmish and plays it by touch with the native overlay. Nothing here is for the App
Store; the build is signed for your own devices.

## Building

The Rust targets come from rustup once:

```
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
```

`tools/ios_app.py` builds the binary with `tools.cargo_run`, wraps it in
`VERA20K.app` with `ios/Info.plist`, signs it and, if asked, installs and launches it:

```
python3 -m tools.ios_app --install --launch                    # booted simulator
python3 -m tools.ios_app --udid <simulator UDID> --install --launch
python3 -m tools.ios_app --device --udid <device UDID> --install --launch
```

The app lands next to the binary in the Cargo target directory. `--bundle-id`
changes the default `org.vera20k.personal`; `--profile` the Cargo profile (`fast`).

## Signing for a device

A device build is signed with an Apple Development identity from the keychain and
a provisioning profile Xcode has already downloaded. The script picks the newest
unexpired development profile whose app identifier covers the bundle id (an exact
match first, then a wildcard such as `TEAMID.*`) and whose device list holds the
UDID, embeds it, and signs with the keychain identity whose certificate the profile
names; ad hoc and expired profiles are skipped. To get one, sign into your Apple
account in Xcode, attach the device once, and let Xcode manage signing for an app
project. A paid team gets a wildcard team profile (`TEAMID.*`) that covers any
bundle id. A free team gets only a profile for the project's own bundle id, so
create the project with `org.vera20k.personal`, or pass the project's id with
`--bundle-id`. A free team's profiles expire after seven days, a paid one's after
a year.

A profile for the exact bundle id wins over the wildcard. Made with the
**Increased Memory Limit** capability (`com.apple.developer.kernel.increased-memory-limit`),
it lets the app use about twice the memory before iOS ends it (an iPhone 18 Pro Max:
about 6.1 GiB, against about 3.3 GiB), and the script signs with the profile's
entitlements. Xcode registers the App ID with the capability when an automatically
signed project with that entitlement is built for the device once.

## Game files

The app reads the retail files from its Documents folder, which the Files app (On
My iPhone → VERA20K) and Finder's device pane both show. Copy the whole game folder,
the one holding `ra2.mix` and `ra2md.mix`, into it. With no `config.toml` the app
takes the first top-level folder of Documents (by name) that holds both, else
`Documents/ra2`. Settings, logs (`logs/ra2.log`), saves and replays live in
Documents itself, beside the game folder.

On the simulator the folder is
`$(xcrun simctl get_app_container <UDID> org.vera20k.personal data)/Documents`.

## Screen

The game draws into the whole window at any size: every iPhone in landscape, and an
iPad in either orientation or a resized iPadOS window. Menus use the wide layouts
(`[VERA] WideMainMenu=`, on by default on iOS) and, like a match, fill the screen: their
backdrop reaches the edges while every scaled layout keeps its controls inside the
screen's horizontal safe area, clear of the camera cutout and the rounded corners
(`vera20k_gui::shell::geom::set_safe_sides`). `src/ios.rs` asks for this every frame and
`ios/hud/Entry.swift` lays the UIWindow over the screen, because winit lays its view over
the window's bounds. The surface takes the window's whole size: winit's iOS `inner_size` is the safe
area, which the view, its Metal layer and winit's `Resized` events do not follow.

winit sizes its window while the scene still stands upright, and a landscape app is
then turned: on an iPhone the window's bounds keep an origin half the length
difference away (236 points on an 874x402 iPhone 17 Pro), on an iPad the root view
does. Either moves the picture and every touch that far, so the same Swift code puts
both back on the scene's coordinates.

The app adopts the UIScene life cycle (`UIApplicationSceneManifest`, `ios/hud/Scene.swift`)
and `tools.ios_app` builds with the installed Xcode that has the newest iOS SDK. UIKit stops
an app built with the iOS 27 SDK that has no scene, and only an app built with that SDK fills
a newer kind of screen, such as an iPhone Duo's inner one, instead of running in a box at an
older size. winit 0.30 has no scenes: it makes its UIWindow at launch, and `Scene.swift` puts
that window on the scene, and on a new one when a fold moves the app to the other screen.
`UIRequiresFullScreen` is gone for the same reason, and the status bar is hidden by winit's
view controller, as the scene ignores the app-wide `UIStatusBarHidden`.

## Touch

The menus use the original mouse interface through the shared touch mapper
(`src/app/input/touch.rs`): a tap is a left click, a drag is a slider drag. In a
match one finger commands and two fingers move the view:

- a tap selects, moves or attacks; a double tap selects every unit of that type
  on screen;
- one finger dragged on the battlefield draws the select box;
- a long press on one of your own units adds it to the selection or takes it out;
  on anything else it shows the object's info card;
- two fingers dragged pan the map, pinched zoom (on the iPad overlay only: the
  iPhone's zooms from its view distance strip, so a pan is never a pinch), and a two-finger tap is the right
  click (cancel, deselect). A finger left down as the other lifts draws no box.

No arrow follows the finger. winit reports a trackpad as touches, so a trackpad acts
as a finger. With Touch Controls off a long press is a right click.

The match's buttons are a native UIKit overlay (`ios/hud`, Swift), built by `build.rs`
with `swiftc` and linked into the binary. It speaks the same touch HUD protocol as
Android's (`src/touch_hud.rs`, `src/app/mobile_hud.rs`) through the C functions in
`src/ios.rs`. `HudChoice.phoneOverlay` in `ios/hud/Entry.swift` picks it by the
window's short side: from 600 points (an iPad) the keys are small frameless glyphs
on translucent dark rounded backs, and nothing else covers the battlefield:

- **Right:** the original sidebar, 130 points wide on a phone and 200 on an iPad. A
  tap on it is a click, a long press a right click, and a drag on it does nothing
  except on the radar, where it scrolls the map.
- **Left:** Base, the latest alert while there is one, and Chat; under them team keys 1–5. A tap selects the team, a
  quick second tap centres the camera on it, and a tap on an empty key while units
  are selected makes them that team. A long press opens Join (add the selection to
  the team) and Disband.
- **Bottom:** shown only while something of yours is selected. For units: one chip
  per type with its count (tap keeps only that type, hold selects all of that type),
  then Deploy (when a selected type deploys), Guard, Stop, Scatter, Force fire, Force
  move, Waypoint, Team and Deselect. For a building: Repair, Sell, Primary on a
  factory, and a factory's buildables with prices or their queue state.

Placing a building or aiming a superweapon starts with its target at the centre of
the screen. One finger dragged anywhere moves the target by the same amount, so the
finger never covers it, and the target stays on the battlefield, clear of the
sidebar. Only Confirm places or fires and Cancel stops; taps, including a
two-finger tap, do neither. Touches
outside the controls fall through to the game.

Below 600 points (a phone) the overlay is the white gesture HUD
(`ios/hud/WhiteHud.swift`, after Android's tablet HUD in
[tablet-touch-hud.md](../zh-CN/tablet-touch-hud.md)): thin white frosted keys
with a dark under-stroke, all left of the sidebar.

- **Top left:** the view distance tag; a tap opens the strip with the 0.75, 1.0
  and 1.25 detents (of the match's starting zoom), Base, Alert, Chat and Layout.
- **Team:** hold it and slide to a team on the ring (01 at 12 o'clock, 02 at 3,
  `+` at 6, more teams spread round the circle) and lift: an empty team takes the
  selection, a team selects, and the same team again within 1.2 s centres on it.
  Holding a team for 0.42 s while units are selected joins them to it; sliding past
  the ring on a team disbands it. **×** deselects, or stops aiming.
- **On demand:** Deploy, Stop and Scatter next to × while units are selected; one
  chip per type when two or more types are; ✓ under the aimed building.
- **Long press** on the battlefield with something selected (not on one of your
  own units, which still toggles it) opens a wheel at the finger: Attack-move,
  Force fire, Force move and Guard for units, Repair, Primary, Sell and Deselect
  for a building; slide and lift on a sector, and the order goes to the wheel's
  centre.
- **Layout** drags the two round keys (snapping to each other's centre line),
  sets their size, the ring's width and the idle opacity, and keeps them in
  `UserDefaults`.

For it the iOS build adds to the protocol: `order` takes `at` (`[x, y]` window
fractions) to arm the order and click there, `zoom` (`to`) eases the camera to a
zoom, the state has `zoom` and `zoomBase`, and `vera_ios_long_press` lets the
overlay take a long press before the engine shows the info card.

## Open items

- Menu text fields (the player name) have no on-screen keyboard yet; in-match chat
  uses the HUD's Chat button, which opens one.
- HD map previews run in a helper process on desktop and Android; iOS apps cannot
  start processes, and this path is untested.
- Not yet run on a device; the device steps above are the procedure, not a
  verified result.
