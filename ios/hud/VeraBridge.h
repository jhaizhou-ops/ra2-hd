// The engine's touch HUD calls, exported by the Rust library (src/touch_hud.rs,
// src/app/mobile_hud.rs). The protocol is docs/en/wasm.md "Touch HUD".
// Every call belongs to the main thread.
#ifndef VERA_BRIDGE_H
#define VERA_BRIDGE_H

#include <stdint.h>
#include <stddef.h>

/// The overlay is attached: the engine starts publishing its state.
void vera_hud_ready(void);

/// The current state JSON (UTF-8), or NULL while there is none.
/// Free it with `vera_hud_free_string`.
char *vera_hud_state(void);
void vera_hud_free_string(char *s);

/// One press: the command JSON the protocol names.
void vera_hud_command(const char *json);

/// A cameo or superweapon picture. Returns 0 while it is being drawn (ask
/// again later), 1 when ready, 2 when there is none. When ready, `*rgba` points
/// to `w * h * 4` bytes of straight (non-premultiplied) RGBA, `*len` long;
/// free it with `vera_hud_free_pixels`.
int32_t vera_hud_picture(const char *id, uint32_t *w, uint32_t *h, uint8_t **rgba, size_t *len);
void vera_hud_free_pixels(uint8_t *rgba, size_t len);

// The resource pack's import (src/ios_pack_import.rs), from PackPicker.swift.

/// The player picked a ZIP: the card switches to its copying step.
void vera_pack_started(void);
/// Unpacks the picked ZIP at `path` (a file-system path) and reports the
/// outcome to the card. Blocks for the whole import; call it off the main
/// thread.
void vera_pack_install(const char *path);
/// The picked ZIP could not be opened; `reason` is UTF-8.
void vera_pack_failed(const char *reason);

#endif
