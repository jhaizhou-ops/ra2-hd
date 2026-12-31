// The engine's side of the touch overlay (ohos/lib_main/src/touch_hud.rs),
// reached through the same libvera20k_ohos.so NativeAbility loads.
import { image } from "@kit.ImageKit";
import { hilog } from "@kit.PerformanceAnalysisKit";

const DOMAIN = 0x5241;
const TAG = "VERA20k-HUD";

let native: ESObject | null = null;

function module(): ESObject | null {
  if (native === null) {
    try {
      const loaded: ESObject = loadNativeModule("libvera20k_ohos.so");
      native = typeof loaded?.hudState === "function" ? loaded : (loaded?.default ?? null);
    } catch (error) {
      hilog.error(DOMAIN, TAG, "cannot reach the engine: %{public}s", String(error));
    }
  }
  return native;
}

export class HudNative {
  static ready(): void {
    module()?.hudReady();
  }

  static detach(): void {
    module()?.hudDetach();
  }

  static state(): string {
    const value: ESObject = module()?.hudState();
    return typeof value === "string" ? (value as string) : "";
  }

  static command(json: string): void {
    module()?.hudCommand(json);
  }

  /**
   * Whether two fingers may pinch the battlefield's zoom: not under the phone
   * overlay, which zooms from its view distance strip (iOS's
   * `vera_ios_pinch_allowed`).
   */
  static setPinchAllowed(allowed: boolean): void {
    module()?.hudSetPinch(allowed);
  }

  /**
   * Whether the overlay would take a battlefield long press that takes hold
   * now, off the player's own objects (the phone overlay's order wheel; iOS's
   * `vera_ios_long_press`). Kept current on every touch.
   */
  static setLongPressReady(ready: boolean): void {
    module()?.hudSetLongPressReady(ready);
  }

  /** True once after the engine handed a long press to the overlay. */
  static takeLongPress(): boolean {
    return module()?.hudTakeLongPress() === true;
  }

  /** True once after a long press took hold: one short vibration. */
  static takeHaptic(): boolean {
    return module()?.hudTakeHaptic() === true;
  }

  /** The picker the engine asks for: 0 none, 1 a folder, 2 a ZIP (ohos/lib_main/src/import.rs). */
  static pickerRequest(): number {
    const value: ESObject = module()?.pickerRequest();
    return typeof value === "number" ? (value as number) : 0;
  }

  /** The picked folder's or ZIP's path; empty when cancelled. */
  static pickerResult(path: string): void {
    module()?.pickerResult(path);
  }

  /** The screen's top-left cutout and rounded corner, in screen pixels. */
  static displayInsets(left: number, top: number): void {
    module()?.setDisplayInsets(Math.round(left), Math.round(top));
  }

  /** The shares of the window's width its cutouts hide, for the menus. */
  static safeSides(left: number, right: number): void {
    module()?.setSafeSides(left, right);
  }

  /** Whether a match is up. */
  static matchShows(): boolean {
    return module()?.matchShows() === true;
  }

  /** Whether the screen must stay on now; it does until the engine answers. */
  static keepAwake(): boolean {
    return module()?.keepAwake() !== false;
  }

  /** Mirrors `updateCursorPosition` of the framework's default page. */
  static cursor(x: number, y: number): void {
    const m: ESObject | null = module();
    if (m !== null && typeof m.updateCursorPosition === "function") {
      m.updateCursorPosition(x, y);
    }
  }

  /**
   * A cameo: `undefined` while the engine still draws it, `null` when there
   * is none.
   */
  static picture(id: string): image.PixelMap | null | undefined {
    const value: ESObject = module()?.hudPicture(id);
    if (value === null || value === undefined) {
      return undefined;
    }
    const bytes = value as Uint8Array;
    if (bytes.length < 8) {
      return null;
    }
    const view = new DataView(bytes.buffer, bytes.byteOffset, 8);
    const width = view.getUint32(0, true);
    const height = view.getUint32(4, true);
    if (width <= 0 || height <= 0 || width * height * 4 !== bytes.length - 8) {
      return null;
    }
    const rgba = bytes.buffer.slice(bytes.byteOffset + 8, bytes.byteOffset + bytes.length);
    try {
      return image.createPixelMapSync(rgba, {
        size: { width: width, height: height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        alphaType: image.AlphaType.UNPREMUL,
      });
    } catch (error) {
      hilog.warn(DOMAIN, TAG, "cameo %{public}s: %{public}s", id, String(error));
      return null;
    }
  }
}
