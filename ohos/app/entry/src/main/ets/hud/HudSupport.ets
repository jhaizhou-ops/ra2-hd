// Shared pieces of the touch HUD, the iOS app's (ios/hud/HudSupport.swift):
// palette, strings, JSON reading and the pure layout rules (Android's
// AimLayout.kt).
import { i18n } from "@kit.LocalizationKit";
import { vibrator } from "@kit.SensorServiceKit";
import { BusinessError } from "@kit.BasicServicesKit";

// ---- Palette ----------------------------------------------------------------

/**
 * The HUD's colours, the original sidebar's: its text in the side's colour
 * (light blue for the Allies, yellow for the Soviets and Yuri), which also
 * rims and fills an active key, and amber for warnings and counts. Colours
 * are ArkUI `#AARRGGBB` strings.
 */
export class HudPalette {
  /** `allied`, `soviet` or `yuri`. */
  side: string;
  accent: string;
  text: string;
  warning: string;

  constructor(side: string, text: string) {
    this.side = side;
    this.accent = text;
    this.text = text;
    this.warning = "#FFFFB627";
  }

  static forSide(side: string): HudPalette {
    if (side === "soviet") {
      return SOVIET;
    }
    return side === "yuri" ? YURI : ALLIED;
  }
}

/** `[Colors] SideText` of the built-in veraui.ini. */
const ALLIED: HudPalette = new HudPalette("allied", "#FFA4D2FF");
const SOVIET: HudPalette = new HudPalette("soviet", "#FFFFFF00");
const YURI: HudPalette = new HudPalette("yuri", "#FFFFFF00");

/** `color` (`#AARRGGBB` or `#RRGGBB`) with its alpha replaced by `alpha` (0...1). */
export function withAlpha(color: string, alpha: number): string {
  const rgb = color.length >= 9 ? color.substring(3, 9) : color.substring(1, 7);
  const a = Math.min(255, Math.max(0, Math.round(alpha * 255)));
  const hex = a.toString(16).toUpperCase();
  return "#" + (hex.length < 2 ? "0" + hex : hex) + rgb;
}

// ---- Strings (Android's values/touch_hud.xml and values-zh-rCN/touch_hud.xml) ----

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

export class HudText {
  static readonly chinese: boolean = CHINESE;
  static readonly chat: string = pick("Chat", "聊天");
  static readonly alert: string = pick("Alert", "警报");
  static readonly base: string = pick("Base", "基地");
  static readonly confirm: string = pick("Confirm", "确认");
  static readonly cancel: string = pick("Cancel", "取消");
  static readonly selectAllType: string = pick("Same type", "选择同类");
  static readonly select: string = pick("Select", "选择");
  static readonly close: string = pick("Close", "关闭");
  static readonly ready: string = pick("Ready", "就绪");
  static readonly held: string = pick("On hold", "暂停");
  static readonly repairSelected: string = pick("Repair selected building", "维修选中建筑");
  static readonly sellSelected: string = pick("Sell selected building", "出售选中建筑");
  static readonly primary: string = pick("Make primary factory", "设为主要工厂");
  static readonly forceFire: string = pick("Force fire", "强制开火");
  static readonly stop: string = pick("Stop", "停止");
  static readonly guardOrder: string = pick("Guard", "警戒");
  static readonly deploy: string = pick("Deploy", "部署");
  static readonly scatter: string = pick("Scatter", "散开");
  static readonly deselect: string = pick("Deselect", "取消选择");
  static readonly send: string = pick("Send", "发送");
  static readonly forceMove: string = pick("Force move", "强制移动");
  static readonly waypoint: string = pick("Waypoints", "路径点");
  static readonly team: string = pick("Make team", "编队");
  static readonly join: string = pick("Join", "加入");
  static readonly disband: string = pick("Disband", "解散");

  static teamNumber(n: number): string {
    return CHINESE ? `第 ${n} 队` : `Team ${n}`;
  }

  static healthValues(hp: number, max: number): string {
    return CHINESE ? `生命 ${hp} / ${max}` : `Health ${hp} / ${max}`;
  }

  static money(amount: number): string {
    const digits = amount.toLocaleString();
    return CHINESE ? `资金 ${digits}` : `$${digits}`;
  }

  /** A cameo's price, short enough for its bottom line. */
  static price(amount: number): string {
    return `$${amount}`;
  }
}

// ---- JSON reading, with org.json's opt* semantics -----------------------------

/** Missing or JSON null, like `JSONObject.isNull`. */
export function jsonIsNull(value: ESObject, key: string): boolean {
  const v: ESObject = value?.[key];
  return v === null || v === undefined;
}

function textNumber(text: string): number {
  const trimmed = text.trim();
  if (trimmed.length === 0) {
    return NaN;
  }
  return Number(trimmed);
}

export function jsonInt(value: ESObject, key: string, fallback: number = 0): number {
  const v: ESObject = value?.[key];
  if (typeof v === "number") {
    return Math.trunc(v as number);
  }
  if (typeof v === "string") {
    const n = textNumber(v as string);
    return Number.isFinite(n) ? Math.trunc(n) : fallback;
  }
  return fallback;
}

export function jsonDouble(value: ESObject, key: string, fallback: number = 0): number {
  const v: ESObject = value?.[key];
  if (typeof v === "number") {
    return v as number;
  }
  if (typeof v === "string") {
    const n = textNumber(v as string);
    return Number.isNaN(n) ? fallback : n;
  }
  return fallback;
}

export function jsonBool(value: ESObject, key: string): boolean {
  const v: ESObject = value?.[key];
  if (typeof v === "boolean") {
    return v as boolean;
  }
  if (typeof v === "string") {
    return (v as string).toLowerCase() === "true";
  }
  return false;
}

export function jsonString(value: ESObject, key: string, fallback: string = ""): string {
  const v: ESObject = value?.[key];
  if (typeof v === "string") {
    return v as string;
  }
  if (typeof v === "number") {
    return String(v as number);
  }
  return fallback;
}

export function jsonObject(value: ESObject, key: string): ESObject | null {
  const v: ESObject = value?.[key];
  return v !== null && v !== undefined && typeof v === "object" && !Array.isArray(v) ? v : null;
}

export function jsonArray(value: ESObject, key: string): ESObject[] | null {
  const v: ESObject = value?.[key];
  return Array.isArray(v) ? (v as ESObject[]) : null;
}

export function jsonObjects(value: ESObject, key: string): ESObject[] {
  const list: ESObject[] | null = jsonArray(value, key);
  if (list === null) {
    return [];
  }
  return list.filter((item: ESObject) => item !== null && item !== undefined && typeof item === "object" &&
    !Array.isArray(item));
}

export function arrayDouble(list: ESObject[], index: number, fallback: number = 0): number {
  if (index < 0 || index >= list.length) {
    return fallback;
  }
  const v: ESObject = list[index];
  return typeof v === "number" ? (v as number) : fallback;
}

export function arrayInt(list: ESObject[], index: number, fallback: number = 0): number {
  if (index < 0 || index >= list.length) {
    return fallback;
  }
  const v: ESObject = list[index];
  return typeof v === "number" ? Math.trunc(v as number) : fallback;
}

// ---- Rectangles and aim row placement (AimLayout.kt) ----------------------------

/** A rectangle in overlay vp, CGRect's way. */
export class HudRect {
  x: number;
  y: number;
  width: number;
  height: number;

  constructor(x: number, y: number, width: number, height: number) {
    this.x = x;
    this.y = y;
    this.width = width;
    this.height = height;
  }

  minX(): number {
    return this.x;
  }

  minY(): number {
    return this.y;
  }

  maxX(): number {
    return this.x + this.width;
  }

  maxY(): number {
    return this.y + this.height;
  }

  isEmpty(): boolean {
    return this.width <= 0 || this.height <= 0;
  }

  contains(px: number, py: number): boolean {
    return px >= this.x && px < this.x + this.width && py >= this.y && py < this.y + this.height;
  }

  /** The overlap with `other`; empty (zero-sized) when there is none. */
  intersection(other: HudRect): HudRect {
    const x0 = Math.max(this.x, other.x);
    const y0 = Math.max(this.y, other.y);
    const x1 = Math.min(this.maxX(), other.maxX());
    const y1 = Math.min(this.maxY(), other.maxY());
    if (x1 <= x0 || y1 <= y0) {
      return new HudRect(0, 0, 0, 0);
    }
    return new HudRect(x0, y0, x1 - x0, y1 - y0);
  }
}

/** Where the aimed building or superweapon icon is, as window fractions. */
export class AimAnchor {
  x: number;
  y: number;
  w: number;
  h: number;
  fieldX: number;
  fieldY: number;
  fieldW: number;
  fieldH: number;

  constructor(x: number, y: number, w: number, h: number, fieldX: number, fieldY: number, fieldW: number,
    fieldH: number) {
    this.x = x;
    this.y = y;
    this.w = w;
    this.h = h;
    this.fieldX = fieldX;
    this.fieldY = fieldY;
    this.fieldW = fieldW;
    this.fieldH = fieldH;
  }
}

/** The aimed target's SHP rectangle in overlay vp. */
export function aimTargetRect(anchor: AimAnchor, screenW: number, screenH: number): HudRect {
  return new HudRect(Math.round(anchor.x * screenW), Math.round(anchor.y * screenH),
    Math.round(anchor.w * screenW), Math.round(anchor.h * screenH));
}

function overlapArea(a: HudRect, b: HudRect): number {
  const width = Math.max(Math.min(a.maxX(), b.maxX()) - Math.max(a.minX(), b.minX()), 0);
  const height = Math.max(Math.min(a.maxY(), b.maxY()) - Math.max(a.minY(), b.minY()), 0);
  return width * height;
}

/**
 * The confirm row's rectangle above the aimed target, always above it (the
 * target's SHP y decides the height), kept in the safe area and moved aside
 * from the corner controls, the minimap and the target itself where possible.
 */
export function aimRect(anchor: AimAnchor, screenW: number, screenH: number, rowW: number, rowH: number,
  insetLeft: number, insetRight: number, insetTop: number, margin: number, obstacles: HudRect[]): HudRect {
  const target = aimTargetRect(anchor, screenW, screenH);
  const safeLeft = insetLeft + margin;
  const maxLeft = Math.max(screenW - insetRight - margin - rowW, safeLeft);
  const minTop = insetTop + margin;
  const centerX = Math.round(target.minX() + target.width / 2 - rowW / 2);
  const aboveTop = Math.max(target.minY() - rowH - margin, minTop);
  // Ordered and de-duplicated, like Kotlin's linkedSetOf.
  const xs: number[] = [];
  const addX = (x: number): void => {
    if (xs.indexOf(x) < 0) {
      xs.push(x);
    }
  };
  addX(centerX);
  addX(safeLeft);
  addX(maxLeft);
  obstacles.forEach((obstacle: HudRect) => {
    addX(obstacle.minX() - rowW - margin);
    addX(obstacle.maxX() + margin);
  });
  addX(target.minX() - rowW - margin);
  addX(target.maxX() + margin);
  const ys: number[] = aboveTop === minTop ? [aboveTop] : [aboveTop, minTop];
  const clampX = (x: number): number => Math.min(Math.max(x, safeLeft), maxLeft);
  let best = new HudRect(clampX(centerX), aboveTop, rowW, rowH);
  let bestScore = Number.MAX_VALUE;
  xs.forEach((x: number) => {
    ys.forEach((y: number) => {
      const candidate = new HudRect(clampX(x), Math.max(y, minTop), rowW, rowH);
      let score = Math.abs(candidate.minX() - centerX) * 0.01;
      obstacles.forEach((obstacle: HudRect) => {
        score += overlapArea(candidate, obstacle);
      });
      // Covering the target is worse than covering a control.
      score += overlapArea(candidate, target) * 4;
      if (score < bestScore) {
        bestScore = score;
        best = candidate;
      }
    });
  });
  return best;
}

// ---- Haptics ------------------------------------------------------------------

/** One short tap of the vibrator (iOS's medium impact): a long press took hold. */
export function hudBuzz(): void {
  try {
    const effect: vibrator.VibrateTime = { type: "time", duration: 20 };
    const attribute: vibrator.VibrateAttribute = { id: 0, usage: "touch" };
    vibrator.startVibration(effect, attribute, (error: BusinessError) => {
      // No vibrator, or haptics off: nothing to do.
    });
  } catch (error) {
    // No vibrator on this device.
  }
}
