# HarmonyOS build

**Status: initial HarmonyOS NEXT support.** One HAP for phones, tablets and
2-in-1 / PC devices (`deviceTypes` phone, tablet, 2in1; arm64; HarmonyOS 6.0.2, API 22, and
later). It
cross-compiles the same client the desktop and Android builds run, renders with
Vulkan (`VK_OHOS_surface`), plays sound through OHAudio, and plays like the
iOS build on touch screens ([ios.md](ios.md)) and like the macOS game with a
keyboard and a mouse. Device verification is listed at the bottom.

## How it is put together

HarmonyOS NEXT reports `target_os = "linux"` with `target_env = "ohos"`, so the
shared crate's Linux-desktop gates (X11, Wayland, ALSA, `arboard`) are narrowed
to `all(target_os = "linux", not(target_env = "ohos"))`, and the mobile gates
Android already has (the touch mapper, the touch HUD, BACK, the asset import,
the Touch Controls and RA2 Mode boxes) take `target_env = "ohos"` too. The
pieces of the protocol iOS's overlay added (`order` with `at`, `zoom`, the
state's `zoom` and `zoomBase`, the overlay's long press) are on for HarmonyOS
as well; `src/ohos_hud.rs` answers what `src/ios.rs` asks UIKit (may two
fingers pinch, does the overlay take a long press) from flags the ArkTS
overlay keeps current, since ArkTS cannot be called back during a touch. The
Ability hands the system language to the engine (`setSystemLanguage`, as
`LANG`), so the interface follows it, Simplified Chinese on a Chinese phone,
unless Options names a language.

| Path | What it is |
|---|---|
| `ohos/lib_main/` | The `vera20k-ohos` cdylib (`libvera20k_ohos.so`), its own Cargo workspace targeting `aarch64-unknown-linux-ohos`. `#[ability]` (openharmony-ability) is the entry: it adopts the app's files folder as the data directory, builds the winit loop on the OpenHarmony backend ([richerfu/winit `feat-openharmony`](https://github.com/richerfu/winit)) and hands it to `vera20k::entry::run_with_loop`, which on HarmonyOS returns once the Ability's callbacks own the app. |
| `ohos/lib_main/src/touch_hud.rs` | The touch overlay's NAPI side (`hudReady`, `hudState`, `hudCommand`, `hudPicture`, and iOS's hooks `hudSetPinch`, `hudSetLongPressReady`, `hudTakeLongPress`, `hudTakeHaptic`), as `src/ios.rs` is the Swift overlay's C side. |
| `ohos/lib_main/src/import.rs` | The startup card's "Import game files": the picker request the page polls, and the copy into a staging folder that becomes an installation and is published by atomically replacing `config.toml` (Android's `AssetImportJob`). Folders and ZIPs. |
| `src/audio/ohos_output.rs` | The mixer's output: an OHAudio renderer (48 kHz, stereo, S16LE, `USAGE_GAME`) pulling the same rodio mixer the browser build's own output does (`cfg(own_audio_output)`). cpal has no OpenHarmony host. |
| `ohos/app/` | The DevEco / hvigor project. `EntryAbility` extends `NativeAbility` (`@ohos-rs/ability`) and makes the window immersive (maximized on a PC). `pages/GamePage` stacks the engine's XComponent and, on phones and tablets, `hud/HudHost.ets`, which mounts iOS's overlay by the same rule (`HudChoice`): below a 600 vp short side `hud/WhiteHud.ets` (ArkUI port of `ios/hud/WhiteHud.swift`), from it `hud/TouchHud.ets` (port of `ios/hud/TouchHud.swift`). `platform/ImportPicker.ets` opens `DocumentViewPicker` for the import. |
| `ohos/tools/` | `build_native.sh` (Cargo with the SDK's clang), `build_hap.sh` (stages the app, sets the bundle name, runs hvigor) and `sign_hap.sh` (hap-sign-tool, material kept outside the repository). |

## Controls

* **Phone and tablet:** as on iOS ([ios.md](ios.md), "Touch"): the original
  sidebar at the right edge, one finger commanding and drawing the select box,
  two fingers moving the view, a long press toggling one of your units or
  showing an object's card, and iOS's overlay over it: the tablet's left
  column, team keys and context bar from a 600 vp short side, the phone's
  white gesture HUD (view distance strip, team ring, order wheel) below it. A
  foldable swaps them as it opens or folds. The system back gesture is the
  game's BACK, as on Android.
* **PC (2in1):** no overlay. The mouse and the keyboard reach the engine as on
  macOS and Windows: left and right buttons, the wheel, edge scrolling with the cursor
  kept in the window (Options → Lock Cursor), the game's own cursor, and every
  hotkey.

## Building

On Windows, in Git Bash (the linker wrappers in `ohos/tools/toolchain/` are
`.cmd` files), with DevEco Studio (its SDK, `ohpm`, `hvigor` and Java;
`DEVECO_HOME` overrides its folder) and Rust's `aarch64-unknown-linux-ohos`
target. From the repository root:

```bash
rustup target add aarch64-unknown-linux-ohos
bash ohos/tools/build_native.sh     # -> ohos/app/entry/libs/arm64-v8a/libvera20k_ohos.so
bash ohos/tools/build_hap.sh        # -> ohos/build/packages/VERA20k-org.vera20k-<rev>-unsigned.hap
```

`BUNDLE=<name>` builds under another bundle name: a signing profile is issued
for one bundle. `sign_hap.sh <unsigned hap>` signs with hap-sign-tool from the
paths in `OHOS_SIGN_KEYSTORE`, `OHOS_SIGN_PASSWORD` (a file), `OHOS_SIGN_ALIAS`,
`OHOS_SIGN_CERT` and `OHOS_SIGN_PROFILE`, and never copies or prints them. A
debug profile installs only on the devices it lists: `hdc install -r <signed hap>`.

`build_native.sh` first runs `patch_wgpu_hal.sh`, which downloads the
wgpu-hal crate from crates.io, checks its hash, applies `ohos/patches/` and
puts it in `ohos/lib_main/patched/`. The patch stops wgpu from handing an
empty binding-flags list to `vkCreateDescriptorSetLayout`: the Huawei Maleoon
GPU driver crashes on it when the game creates its device.

It then runs `patch_winit.sh`, which does the same for the winit OpenHarmony
backend at its pinned commit. Frames that outlast the VSync period otherwise
follow one another inside one task of the system's main handler, which counts
as a UI thread that does not answer. A second patch drops the touch
that ArkUI sends along with a mouse's left button: the game took it for a finger's
tap, so every click counted twice. A third sets the game's cursor through the
NDK, passes the soft keyboard's Backspace on as a key, and keeps the window
active while the overlay's text field has the focus. The ArkTS bridge took a
cursor's picture byte by byte: an animated one held the UI thread and halved
the frame rate of a large battle.

## Game files

No game data ships with the app. On first start the startup card offers
**Import game files**: pick the Red Alert 2 / Yuri's Revenge folder, or one ZIP
of it, in the system picker, and the game copies it into its own files folder
and asks for a restart. For a debug build, the files can also be pushed
while the app is running, with
`hdc file send -b <bundle> <file> data/storage/el2/base/files/<path>`, along
with a `config.toml` naming them (`[paths] ra2_dir = "..."`).

A mod, such as an HD art mod with its `hd_art/pack` and `widescreen`
folders, goes in `files/Mods/<folder>`. With no Mods page, `config.toml`
names it (`[paths] mod = "<folder>"`), and `VERA.INI` turns on what it
carries (`[VERA] HdArt=yes`, `SmoothSidebar=yes`, `WideMainMenu=yes`).

HarmonyOS ends an app whose UI thread does not answer for 6 seconds
(`THREAD_BLOCK_6S`), and the game runs on that thread. A match start decodes
a map's pictures in the browser build's bounded batches, each on its own
thread between frames, instead of all at once: on the Pura X the HD mod's
105 picture files took 5.6 seconds in one go.

## Threads, power and leaving the app

* The system schedules a thread by its QoS level. winit raises the UI thread's;
  the game raises its simulation, worker and frame hand-off threads' to match
  (`util::thread_priority`). An eight-player battle of about 600 units ran 25
  frames and 18 ticks a second with the mouse on a tablet, and runs about 54 of
  both with this and the cursor.
* Tablets and PCs hand frames over on a thread of their own, a phone inline
  (`render::frame_handoff`).
* An offline match saves itself (`autosave.sav`) as the app leaves the screen,
  since the system may end it there, and on a phone or tablet it stands still
  while a call or the notification panel is in front.
* In a match the page turns the system's edge swipe for Back off, and on the
  main menu it lets the screen turn off (`WindowPolicy.ets`).
* The library may name no system call newer than API 22: the loader refuses it
  on an older system. `api_level.rs` finds the one newer call when it is made.

## Status and open items

* Runs on a phone (Pura X): menus, a skirmish with the touch controls, and
  leaving and returning to the app, on the native renderers. With an HD
  art mod it has run on `feature/webp-picture-twins`, whose packs are WebP. Its Maleoon
  driver loses a unorm-to-sRGB texture copy once the source is drawn again
  (the main menu drew as scattered gray dots), so the shell presentation
  keeps its quantized frame in the window's own format and copies sRGB to
  sRGB (`render::shell_surface_present`).
* Runs on a tablet (MatePad Pro Max) and has run on a PC (MateBook Fold).
* The overlay's chat uses an inline field, not a dialog.
* No Mods page and no HD map previews yet: both start a copy of the game as
  a separate program, which a HarmonyOS app cannot.
* Network: LAN and online play need the INTERNET permission the app declares;
  not yet exercised on a device.
