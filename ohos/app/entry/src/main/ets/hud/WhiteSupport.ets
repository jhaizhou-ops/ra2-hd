// Shared pieces of the phone overlay (WhiteHud.ets): its strings, JSON
// reading, geometry, haptics and the round keys' saved layout. A port of the
// parts of iOS's ios/hud/HudSupport.swift and WhiteHud.swift that the white
// gesture HUD uses, kept apart from the tablet overlay's HudSupport.ets.
import { i18n } from "@kit.LocalizationKit";
import { vibrator } from "@kit.SensorServiceKit";
import { BusinessError } from "@kit.BasicServicesKit";
import { preferences } from "@kit.ArkData";
import { common } from "@kit.AbilityKit";

// ---- Strings (iOS's HudText; Android's values/touch_hud.xml) ---------------

function systemChinese(): boolean {
  try {
    return i18n.System.getSystemLanguage().toLowerCase().startsWith("zh");
  } catch (error) {
    return false;
  }
}

const CHINESE: boolean = systemChinese();

function pick(en: string, zh: string): string {
  return CHINESE ? zh : en;
}

export class WhiteText {
  static readonly chinese: boolean = CHINESE;
  static readonly chat: string = pick("Chat", "聊天");
  static readonly alert: string = pick("Alert", "警报");
  static readonly base: string = pick("Base", "基地");
  static readonly cancel: string = pick("Cancel", "取消");
  static readonly stop: string = pick("Stop", "停止");
  static readonly guardOrder: string = pick("Guard", "警戒");
  static readonly deploy: string = pick("Deploy", "部署");
  static readonly scatter: string = pick("Scatter", "散开");
  static readonly send: string = pick("Send", "发送");
  static readonly forceFire: string = pick("Force fire", "强制开火");
  static readonly forceMove: string = pick("Force move", "强制移动");
  static readonly join: string = pick("Join", "加入");
  static readonly disband: string = pick("Disband", "解散");
  static readonly squad: string = pick("SQD", "队");
  static readonly squadSub: string = pick("", "SQD");
  static readonly layout: string = pick("Layout", "布局");
  static readonly attackMove: string = pick("A-move", "攻击移动");
  static readonly repairShort: string = pick("Repair", "维修");
  static readonly primaryShort: string = pick("Primary", "主厂");
  static readonly sellShort: string = pick("Sell", "出售");
  static readonly deselectShort: string = pick("Deselect", "取消");
  static readonly editCancelKey: string = pick("Cancel ×", "取消 ×");
  static readonly editSquadKey: string = pick("Team", "编队 队");
  static readonly editSize: string = pick("Size", "圆钮直径");
  static readonly editRing: string = pick("Ring", "编队环厚");
  static readonly editIdle: string = pick("Idle", "待机透明");
  static readonly save: string = pick("Save", "保存");
  static readonly reset: string = pick("Reset", "重置");
  static readonly aligned: string = pick("Aligned", "中线已吸附");

  static healthValues(hp: number, max: number): string {
    return CHINESE ? `生命 ${hp} / ${max}` : `Health ${hp} / ${max}`;
  }
}

// ---- JSON reading, with org.json's opt* semantics --------------------------

export function obj(value: ESObject, key: string): ESObject | null {
  const v: ESObject = value?.[key];
  return v !== null && v !== undefined && typeof v === "object" && !Array.isArray(v) ? v : null;
}

/** The array at `key`, or null when it is missing or not an array. */
export function arrOrNull(value: ESObject, key: string): ESObject[] | null {
  const v: ESObject = value?.[key];
  return Array.isArray(v) ? (v as ESObject[]) : null;
}

export function arr(value: ESObject, key: string): ESObject[] {
  return arrOrNull(value, key) ?? [];
}

export function num(value: ESObject, key: string, fallback: number = 0): number {
  const v: ESObject = value?.[key];
  if (typeof v === "number") {
    return v as number;
  }
  if (typeof v === "string") {
    const parsed = Number(v as string);
    return Number.isNaN(parsed) ? fallback : parsed;
  }
  return fallback;
}

/** `num`, truncated like Swift's `Int`. */
export function int(value: ESObject, key: string, fallback: number = 0): number {
  return Math.trunc(num(value, key, fallback));
}

export function bool(value: ESObject, key: string): boolean {
  const v: ESObject = value?.[key];
  if (typeof v === "string") {
    return (v as string).toLowerCase() === "true";
  }
  return v === true;
}

export function str(value: ESObject, key: string, fallback: string = ""): string {
  const v: ESObject = value?.[key];
  if (typeof v === "string") {
    return v as string;
  }
  if (typeof v === "number") {
    return String(v as number);
  }
  return fallback;
}

/** Missing or JSON null, like `JSONObject.isNull`. */
export function isNull(value: ESObject, key: string): boolean {
  const v: ESObject = value?.[key];
  return v === null || v === undefined;
}

/** A number of a JSON array, `fallback` when out of range or not a number. */
export function numAt(list: ESObject[] | null, index: number, fallback: number = 0): number {
  if (list === null || index < 0 || index >= list.length) {
    return fallback;
  }
  const v: ESObject = list[index];
  return typeof v === "number" ? (v as number) : fallback;
}

/** `{"c": name, ...params}`, the overlay command's wire form. */
export function wire(name: string, params: Record<string, Object>): string {
  const json: Record<string, Object> = { "c": name };
  Object.keys(params).forEach((key: string) => {
    json[key] = params[key];
  });
  return JSON.stringify(json);
}

// ---- Geometry (vp, as iOS's points) ----------------------------------------

export class Pt {
  x: number;
  y: number;

  constructor(x: number, y: number) {
    this.x = x;
    this.y = y;
  }
}

/** A CGRect: origin and size. */
export class Box {
  x: number;
  y: number;
  w: number;
  h: number;

  constructor(x: number, y: number, w: number, h: number) {
    this.x = x;
    this.y = y;
    this.w = w;
    this.h = h;
  }

  static zero(): Box {
    return new Box(0, 0, 0, 0);
  }

  get minX(): number {
    return this.x;
  }

  get minY(): number {
    return this.y;
  }

  get maxX(): number {
    return this.x + this.w;
  }

  get maxY(): number {
    return this.y + this.h;
  }

  get midX(): number {
    return this.x + this.w / 2;
  }

  get midY(): number {
    return this.y + this.h / 2;
  }

  /** `CGRect.insetBy`: negative values grow it. */
  inset(dx: number, dy: number): Box {
    return new Box(this.x + dx, this.y + dy, this.w - dx * 2, this.h - dy * 2);
  }

  contains(p: Pt): boolean {
    return this.w > 0 && this.h > 0 && p.x >= this.x && p.x < this.x + this.w && p.y >= this.y && p.y < this.y + this.h;
  }
}

/** The safe area's insets. */
export class Insets {
  left: number = 0;
  top: number = 0;
  right: number = 0;
  bottom: number = 0;
}

export function clamp(value: number, low: number, high: number): number {
  return Math.min(Math.max(value, low), Math.max(low, high));
}

export function hypot(dx: number, dy: number): number {
  return Math.sqrt(dx * dx + dy * dy);
}

/** Seconds on a monotonic-enough clock, as `CACurrentMediaTime`. */
export function nowSeconds(): number {
  return Date.now() / 1000;
}

/** The aimed target's SHP rectangle in overlay vp (iOS's `aimTargetRect`). */
export function aimTargetBox(x: number, y: number, w: number, h: number, screenW: number, screenH: number): Box {
  return new Box(Math.round(x * screenW), Math.round(y * screenH), Math.round(w * screenW), Math.round(h * screenH));
}

// ---- Haptics (iOS's feedback generators) ------------------------------------

function buzz(ms: number): void {
  try {
    const effect: vibrator.VibrateTime = { type: "time", duration: ms };
    const attribute: vibrator.VibrateAttribute = { id: 0, usage: "touch" };
    vibrator.startVibration(effect, attribute)
      .catch((error: BusinessError) => {
        // No vibrator, or touch feedback is off.
      });
  } catch (error) {
    // No vibrator.
  }
}

export class Haptics {
  /** `UISelectionFeedbackGenerator.selectionChanged`. */
  static selection(): void {
    buzz(10);
  }

  /** `UIImpactFeedbackGenerator(style: .medium)`, also the engine's long press. */
  static impact(): void {
    buzz(20);
  }

  /** `UINotificationFeedbackGenerator` success or warning. */
  static notice(): void {
    buzz(30);
  }
}

// ---- The round keys' layout -------------------------------------------------

const LAYOUT_STORE = "vera_white_hud";
const LAYOUT_KEY = "hud.phone.layout.v1";

/**
 * Where the round keys sit and how they look, kept in the app's preferences
 * (iOS's `UserDefaults`). X is vp from the safe area's left, Y a share of the
 * screen's height.
 */
export class WhiteHudLayout {
  static readonly minD: number = 40;
  static readonly maxD: number = 96;
  static readonly minRing: number = 22;
  static readonly maxRing: number = 48;
  static readonly minIdle: number = 0.15;
  static readonly maxIdle: number = 0.85;

  cancelX: number = 62;
  cancelY: number = 0.76;
  cancelD: number = 62;
  cancelIdle: number = 0.36;
  groupX: number = 62;
  groupY: number = 0.55;
  groupD: number = 52;
  groupIdle: number = 0.36;
  ring: number = 30;

  static defaults(): WhiteHudLayout {
    return new WhiteHudLayout();
  }

  copy(): WhiteHudLayout {
    const other = new WhiteHudLayout();
    other.assign(this.values());
    return other;
  }

  private values(): number[] {
    return [this.cancelX, this.cancelY, this.cancelD, this.cancelIdle, this.groupX, this.groupY, this.groupD,
      this.groupIdle, this.ring];
  }

  private assign(v: number[]): void {
    this.cancelX = v[0];
    this.cancelY = v[1];
    this.cancelD = v[2];
    this.cancelIdle = v[3];
    this.groupX = v[4];
    this.groupY = v[5];
    this.groupD = v[6];
    this.groupIdle = v[7];
    this.ring = v[8];
  }

  private static store(context: common.Context | undefined): preferences.Preferences | null {
    if (context === undefined) {
      return null;
    }
    try {
      return preferences.getPreferencesSync(context, { name: LAYOUT_STORE });
    } catch (error) {
      return null;
    }
  }

  static load(context: common.Context | undefined): WhiteHudLayout {
    const store = WhiteHudLayout.store(context);
    if (store === null) {
      return WhiteHudLayout.defaults();
    }
    let values: number[] = [];
    try {
      const none: number[] = [];
      const stored = store.getSync(LAYOUT_KEY, none);
      if (Array.isArray(stored)) {
        values = stored as number[];
      }
    } catch (error) {
      values = [];
    }
    if (values.length !== 9 || values.some((v: number) => typeof v !== "number")) {
      return WhiteHudLayout.defaults();
    }
    const fit = (x: number, low: number, high: number): number => Number.isFinite(x) ? Math.min(Math.max(x, low), high) : low;
    const r = WhiteHudLayout.defaults();
    r.assign([
      fit(values[0], 0, 2000), fit(values[1], 0.1, 0.95), fit(values[2], WhiteHudLayout.minD, WhiteHudLayout.maxD),
      fit(values[3], WhiteHudLayout.minIdle, WhiteHudLayout.maxIdle),
      fit(values[4], 0, 2000), fit(values[5], 0.1, 0.95), fit(values[6], WhiteHudLayout.minD, WhiteHudLayout.maxD),
      fit(values[7], WhiteHudLayout.minIdle, WhiteHudLayout.maxIdle),
      fit(values[8], WhiteHudLayout.minRing, WhiteHudLayout.maxRing),
    ]);
    return r;
  }

  save(context: common.Context | undefined): void {
    const store = WhiteHudLayout.store(context);
    if (store === null) {
      return;
    }
    try {
      store.putSync(LAYOUT_KEY, this.values());
      store.flush().catch((error: BusinessError) => {
        // Kept in memory for this run.
      });
    } catch (error) {
      // Kept in memory for this run.
    }
  }
}
