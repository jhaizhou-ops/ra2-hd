// The HUD's building blocks, the iOS app's (ios/hud/HudViews.swift and
// HudArt.swift): icon keys and the bottom bar's cameo cells. The material is
// translucent black over the battlefield without a rim, so the field shows
// through every key; the side's colour fills a pressed or active key. Every
// key is at least 44 by 44 vp.
//
// iOS draws its keys' pictures with SF Symbols; ArkUI has no such set, so
// the pictograms are Android's (HudViews.kt's HudGlyph), drawn on a Canvas.
import { image } from "@kit.ImageKit";
import { HudPalette, hudBuzz, withAlpha } from "./HudSupport";

// ---- HudArt: the material -----------------------------------------------------

/** A key at rest: black at 32 %. */
export const HUD_KEY_FILL: string = "#52000000";
/** A panel (the info card): black at 42 %. */
export const HUD_PANEL_FILL: string = "#6B000000";
/** Every key's and panel's corner. */
export const HUD_RADIUS: number = 8;

/** A pressed or active key: the side's accent at 45 %. */
export function hudKeyDownFill(palette: HudPalette): string {
  return withAlpha(palette.accent, 0.45);
}

/** The soft shadow under the lettering, readable over any ground. */
const TEXT_SHADOW: ShadowOptions = { radius: 1.5, color: "#99000000", offsetX: 0, offsetY: 1 };
/** Semibold. */
const SEMIBOLD: number = 600;

/** How far a finger may move before a long press fails (UILongPressGestureRecognizer's). */
const HOLD_SLOP: number = 10;
/** How far a finger may leave a key before its release is no tap (UIControl's). */
const KEY_SLOP: number = 70;
/** A long press takes hold after this many ms. */
const HOLD_MS: number = 400;

// ---- Pictograms ---------------------------------------------------------------

/** The HUD's pictograms, drawn as strokes in a square of side `s` around (cx, cy). */
export enum HudGlyph {
  None,
  Base,
  Alert,
  Chat,
  Deploy,
  Guard,
  Stop,
  Scatter,
  ForceFire,
  ForceMove,
  Waypoint,
  Team,
  Repair,
  Sell,
  Primary,
  Cross,
  Check,
  Plus,
  SameType,
  Select,
}

function roundRectPath(ctx: CanvasRenderingContext2D, x0: number, y0: number, x1: number, y1: number,
  r: number): void {
  ctx.beginPath();
  ctx.moveTo(x0 + r, y0);
  ctx.lineTo(x1 - r, y0);
  ctx.arcTo(x1, y0, x1, y0 + r, r);
  ctx.lineTo(x1, y1 - r);
  ctx.arcTo(x1, y1, x1 - r, y1, r);
  ctx.lineTo(x0 + r, y1);
  ctx.arcTo(x0, y1, x0, y1 - r, r);
  ctx.lineTo(x0, y0 + r);
  ctx.arcTo(x0, y0, x0 + r, y0, r);
  ctx.closePath();
}

/** Draws `glyph` in `color`, a square of side `s` around (cx, cy), with 2 vp strokes. */
export function drawGlyph(ctx: CanvasRenderingContext2D, glyph: HudGlyph, cx: number, cy: number, s: number,
  color: string): void {
  const h = s / 2;
  ctx.lineWidth = 2;
  ctx.lineCap = "round";
  ctx.lineJoin = "round";
  ctx.strokeStyle = color;
  ctx.fillStyle = color;
  let fill = false;
  const line = (x0: number, y0: number, x1: number, y1: number): void => {
    ctx.beginPath();
    ctx.moveTo(cx + x0 * h, cy + y0 * h);
    ctx.lineTo(cx + x1 * h, cy + y1 * h);
    ctx.stroke();
  };
  const poly = (closed: boolean, points: number[]): void => {
    ctx.beginPath();
    ctx.moveTo(cx + points[0] * h, cy + points[1] * h);
    for (let i = 2; i + 1 < points.length; i += 2) {
      ctx.lineTo(cx + points[i] * h, cy + points[i + 1] * h);
    }
    if (closed) {
      ctx.closePath();
    }
    if (fill) {
      ctx.fill();
    } else {
      ctx.stroke();
    }
  };
  const circle = (x: number, y: number, r: number): void => {
    ctx.beginPath();
    ctx.arc(cx + x * h, cy + y * h, r * h, 0, Math.PI * 2);
    if (fill) {
      ctx.fill();
    } else {
      ctx.stroke();
    }
  };
  switch (glyph) {
    case HudGlyph.Base:
      fill = true;
      poly(true, [-0.9, -0.05, 0, -0.85, 0.9, -0.05, 0.65, -0.05, 0.65, 0.8,
        0.2, 0.8, 0.2, 0.3, -0.2, 0.3, -0.2, 0.8, -0.65, 0.8, -0.65, -0.05]);
      break;
    case HudGlyph.Alert:
      fill = true;
      poly(true, [0, -0.9, 0.95, 0.8, -0.95, 0.8]);
      fill = false;
      ctx.strokeStyle = "#FF000000";
      line(0, -0.35, 0, 0.2);
      circle(0, 0.5, 0.02);
      ctx.strokeStyle = color;
      break;
    case HudGlyph.Chat:
      roundRectPath(ctx, cx - 0.9 * h, cy - 0.75 * h, cx + 0.9 * h, cy + 0.45 * h, 0.35 * h);
      ctx.fill();
      fill = true;
      poly(true, [-0.55, 0.3, -0.6, 0.9, 0.05, 0.35]);
      break;
    case HudGlyph.Deploy:
      line(0, -0.85, 0, 0.35);
      poly(false, [-0.45, -0.1, 0, 0.35, 0.45, -0.1]);
      line(-0.75, 0.8, 0.75, 0.8);
      break;
    case HudGlyph.Guard:
      fill = true;
      poly(true, [0, -0.9, 0.8, -0.6, 0.7, 0.2, 0, 0.9, -0.7, 0.2, -0.8, -0.6]);
      break;
    case HudGlyph.Stop:
      roundRectPath(ctx, cx - 0.65 * h, cy - 0.65 * h, cx + 0.65 * h, cy + 0.65 * h, 0.15 * h);
      ctx.fill();
      break;
    case HudGlyph.Scatter:
      line(0, -0.9, 0, 0.9);
      line(-0.9, 0, 0.9, 0);
      poly(false, [-0.3, -0.6, 0, -0.9, 0.3, -0.6]);
      poly(false, [-0.3, 0.6, 0, 0.9, 0.3, 0.6]);
      poly(false, [-0.6, -0.3, -0.9, 0, -0.6, 0.3]);
      poly(false, [0.6, -0.3, 0.9, 0, 0.6, 0.3]);
      break;
    case HudGlyph.ForceFire:
      circle(0, 0, 0.6);
      circle(0, 0, 0.2);
      line(0, -0.95, 0, -0.75);
      line(0, 0.75, 0, 0.95);
      line(-0.95, 0, -0.75, 0);
      line(0.75, 0, 0.95, 0);
      break;
    case HudGlyph.ForceMove:
      line(-0.7, 0.7, 0.7, -0.7);
      poly(false, [-0.1, -0.7, 0.7, -0.7, 0.7, 0.1]);
      break;
    case HudGlyph.Waypoint:
      fill = true;
      circle(-0.7, -0.6, 0.17);
      circle(0.7, 0.6, 0.17);
      fill = false;
      ctx.beginPath();
      ctx.moveTo(cx - 0.7 * h, cy - 0.6 * h);
      ctx.bezierCurveTo(cx + 0.9 * h, cy - 0.6 * h, cx - 0.9 * h, cy + 0.6 * h, cx + 0.7 * h, cy + 0.6 * h);
      ctx.stroke();
      break;
    case HudGlyph.Team:
      circle(-0.35, -0.35, 0.28);
      // The shoulders: the upper half of the oval (-0.9, 0.05)...(0.2, 1.1).
      ctx.beginPath();
      ctx.ellipse(cx - 0.35 * h, cy + 0.575 * h, 0.55 * h, 0.525 * h, 0, Math.PI, Math.PI * 2);
      ctx.stroke();
      line(0.65, -0.5, 0.65, 0.1);
      line(0.35, -0.2, 0.95, -0.2);
      break;
    case HudGlyph.Repair:
      line(-0.65, 0.65, 0.25, -0.25);
      // The wrench's jaw: 300 degrees of the circle in (-0.05, -0.85)...(0.85, 0.05), from 100 degrees.
      ctx.beginPath();
      ctx.arc(cx + 0.4 * h, cy - 0.4 * h, 0.45 * h, Math.PI * 100 / 180, Math.PI * 400 / 180);
      ctx.stroke();
      break;
    case HudGlyph.Sell:
      circle(0, 0, 0.85);
      ctx.font = `bold ${1.2 * h}vp sans-serif`;
      ctx.textAlign = "center";
      ctx.textBaseline = "alphabetic";
      ctx.fillText("$", cx, cy + 0.42 * h);
      break;
    case HudGlyph.Primary:
      ctx.beginPath();
      for (let i = 0; i < 10; i++) {
        const r = i % 2 === 0 ? 0.95 : 0.4;
        const a = Math.PI * (i / 5 - 0.5);
        const x = cx + r * h * Math.cos(a);
        const y = cy + r * h * Math.sin(a);
        if (i === 0) {
          ctx.moveTo(x, y);
        } else {
          ctx.lineTo(x, y);
        }
      }
      ctx.closePath();
      ctx.fill();
      break;
    case HudGlyph.Cross:
      line(-0.6, -0.6, 0.6, 0.6);
      line(-0.6, 0.6, 0.6, -0.6);
      break;
    case HudGlyph.Check:
      poly(false, [-0.7, 0, -0.2, 0.55, 0.75, -0.55]);
      break;
    case HudGlyph.Plus:
      line(0, -0.7, 0, 0.7);
      line(-0.7, 0, 0.7, 0);
      break;
    case HudGlyph.SameType:
      roundRectPath(ctx, cx - 0.8 * h, cy - 0.2 * h, cx + 0.3 * h, cy + 0.85 * h, 4);
      ctx.stroke();
      poly(false, [-0.5, -0.45, 0.55, -0.45, 0.55, 0.55]);
      poly(false, [-0.2, -0.75, 0.85, -0.75, 0.85, 0.25]);
      break;
    case HudGlyph.Select:
      fill = true;
      poly(true, [-0.55, -0.85, 0.6, 0.15, 0.05, 0.2, 0.35, 0.8, 0.1, 0.9, -0.2, 0.3, -0.55, 0.65]);
      break;
    default:
      break;
  }
}

// ---- Touches ------------------------------------------------------------------

function touchOf(event: TouchEvent): TouchObject | null {
  if (event.changedTouches !== undefined && event.changedTouches.length > 0) {
    return event.changedTouches[0];
  }
  return event.touches.length > 0 ? event.touches[0] : null;
}

/**
 * A tap and a 400 ms long press for a key or a cameo, as a UIControl and its
 * UILongPressGestureRecognizer play them: the long press fires as soon as it
 * takes hold and swallows the release; without one a slow press is still a
 * tap. One finger per key. In the scrolling bar a finger that moves gives the
 * touch up, so a drag that starts on a key scrolls the bar instead.
 */
class PressTracker {
  /** The key is held down now: drawn pressed. */
  onPressed: (down: boolean) => void = (down: boolean) => {};
  private finger: number = -1;
  private downX: number = 0;
  private downY: number = 0;
  private fired: boolean = false;
  private pressed: boolean = false;
  private timer: number = -1;
  private width: number = 0;
  private height: number = 0;

  size(width: number, height: number): void {
    this.width = width;
    this.height = height;
  }

  /** `hold` null: no long press. `scrolls`: the key sits in the scrolling bar. */
  touch(event: TouchEvent, usable: boolean, scrolls: boolean, tap: () => void, hold: (() => void) | null): void {
    const t = touchOf(event);
    if (t === null) {
      return;
    }
    if (event.type === TouchType.Down) {
      if (this.finger !== -1 || !usable) {
        return;
      }
      this.finger = t.id;
      this.downX = t.x;
      this.downY = t.y;
      this.fired = false;
      this.setPressed(true);
      clearTimeout(this.timer);
      if (hold !== null) {
        this.timer = setTimeout(() => {
          this.timer = -1;
          if (this.pressed && hold !== null) {
            this.fired = true;
            // The recognizer takes the touch: the key lets go.
            this.setPressed(false);
            hudBuzz();
            hold();
          }
        }, HOLD_MS);
      }
      return;
    }
    if (t.id !== this.finger) {
      return;
    }
    if (event.type === TouchType.Move) {
      const moved = Math.hypot(t.x - this.downX, t.y - this.downY);
      if (moved > HOLD_SLOP) {
        clearTimeout(this.timer);
        this.timer = -1;
        if (scrolls) {
          this.setPressed(false);
          return;
        }
      }
      if (!scrolls) {
        const outside = t.x < -KEY_SLOP || t.y < -KEY_SLOP || t.x > this.width + KEY_SLOP ||
          t.y > this.height + KEY_SLOP;
        // A UIControl lights up again when the finger comes back.
        if (!this.fired) {
          this.setPressed(!outside);
        }
      }
    } else if (event.type === TouchType.Up) {
      const wasPressed = this.pressed;
      this.reset();
      if (wasPressed && !this.fired && usable) {
        tap();
      }
    } else if (event.type === TouchType.Cancel) {
      this.reset();
    }
  }

  reset(): void {
    clearTimeout(this.timer);
    this.timer = -1;
    this.finger = -1;
    this.setPressed(false);
  }

  private setPressed(down: boolean): void {
    if (this.pressed !== down) {
      this.pressed = down;
      this.onPressed(down);
    }
  }
}

// ---- Keys ---------------------------------------------------------------------

/**
 * A key: a pictogram, a title, or both, at least 44 by 44 vp. A small badge
 * in its corner carries a count or a state; `hold` answers a long press with
 * a short buzz.
 */
@Component
export struct HudKey {
  title: string = "";
  glyph: HudGlyph = HudGlyph.None;
  /** With a pictogram, the title is spoken, not shown, unless this. */
  showTitle: boolean = false;
  /** In the scrolling bar: a drag scrolls it. */
  scrolls: boolean = false;
  /** Spoken in place of the title when set. */
  spoken: string = "";
  /** Drawn in the palette's accent (an armed order, a team waiting for the selection). */
  @Prop @Watch("redraw") active: boolean = false;
  /** A count or a state in the top-right corner; empty hides it. */
  @Prop badge: string = "";
  /** A disabled key is faded and does nothing. */
  @Prop usable: boolean = true;
  @Prop @Watch("redraw") ink: string = HudPalette.forSide("allied").text;
  @Prop accent: string = HudPalette.forSide("allied").accent;
  @Prop warning: string = HudPalette.forSide("allied").warning;
  action: () => void = () => {};
  /** A long press, for the second meaning of a key (lock an order, a team's Join and Disband). */
  hold: (() => void) | null = null;
  @State @Watch("redraw") pressed: boolean = false;
  private press: PressTracker = new PressTracker();
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  aboutToAppear(): void {
    this.press.onPressed = (down: boolean) => {
      this.pressed = down;
    };
  }

  aboutToDisappear(): void {
    this.press.reset();
  }

  private down(): boolean {
    return this.active || this.pressed;
  }

  redraw(): void {
    if (this.glyph === HudGlyph.None) {
      return;
    }
    this.ctx.clearRect(0, 0, 22, 22);
    drawGlyph(this.ctx, this.glyph, 11, 11, 18, this.down() ? "#FFFFFFFF" : this.ink);
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Row({ space: this.glyph !== HudGlyph.None && this.showTitle ? 6 : 0 }) {
        if (this.glyph !== HudGlyph.None) {
          Canvas(this.ctx)
            .width(22)
            .height(22)
            .onReady(() => this.redraw())
        }
        if (this.glyph === HudGlyph.None || this.showTitle) {
          Text(this.title)
            .fontSize(14)
            .fontWeight(SEMIBOLD)
            .fontColor(this.down() ? "#FFFFFFFF" : this.ink)
            .textShadow(TEXT_SHADOW)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .textAlign(TextAlign.Center)
        }
      }
      .height(44)
      .constraintSize({ minWidth: 44 })
      .padding({ left: 10, right: 10 })
      .justifyContent(FlexAlign.Center)

      if (this.badge.length > 0) {
        Text(` ${this.badge} `)
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontFamily("monospace")
          .fontColor("#FF000000")
          .backgroundColor(this.warning)
          .borderRadius(7)
          .height(14)
          .constraintSize({ minWidth: 14 })
          .textAlign(TextAlign.Center)
          .margin({ top: 2, right: 2 })
      }
    }
    .backgroundColor(this.down() ? withAlpha(this.accent, 0.45) : HUD_KEY_FILL)
    .borderRadius(HUD_RADIUS)
    .opacity(this.usable ? 1 : 0.35)
    .accessibilityText(this.spoken.length > 0 ? this.spoken : this.title)
    .onAreaChange((_old: Area, area: Area) => {
      this.press.size(Number(area.width), Number(area.height));
    })
    .onTouch((event: TouchEvent) => {
      this.press.touch(event, this.usable, this.scrolls, () => this.action(), this.hold);
    })
  }
}

// ---- Cameos -------------------------------------------------------------------

/**
 * One cameo of a factory or the selection: what it shows and what it does.
 * Updated in place while the game updates a queue, so progress never steals
 * a pending long press.
 */
@Observed
export class HudCameoData {
  key: string;
  title: string = "";
  /** The cameo's id for `HudNative.picture`; empty for none. */
  picture: string = "";
  pixels: image.PixelMap | null = null;
  enabled: boolean = true;
  /**
   * 0...1 while building or charging: the unfinished part is shaded by a
   * clock wipe, as on the original sidebar. Negative: none.
   */
  progress: number = -1;
  /** A word over the picture: Ready, On hold, a price. Empty: none. */
  status: string = "";
  /** How many are queued, or selected. */
  count: number = 0;
  /** Rimmed in the accent: ready to place, or armed. */
  lit: boolean = false;
  /** The command a tap sends (JSON); empty: none. */
  tap: string = "";
  /** The command a long press sends (JSON); empty: none. */
  hold: string = "";

  constructor(key: string) {
    this.key = key;
  }

  assign(other: HudCameoData): void {
    this.title = other.title;
    this.picture = other.picture;
    this.pixels = other.pixels;
    this.enabled = other.enabled;
    this.progress = other.progress;
    this.status = other.status;
    this.count = other.count;
    this.lit = other.lit;
    this.tap = other.tap;
    this.hold = other.hold;
  }
}

/** The clock wipe over a cameo's unfinished share. */
@Component
struct HudWipe {
  @Prop @Watch("draw") progress: number = -1;
  cellW: number = 66;
  cellH: number = 53;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  draw(): void {
    const w = this.cellW;
    const h = this.cellH;
    this.ctx.clearRect(0, 0, w, h);
    if (this.progress < 0 || this.progress >= 1) {
      return;
    }
    // The unfinished share, swept clockwise from twelve o'clock past the
    // finished one, reaching past the corners.
    const radius = Math.hypot(w, h);
    const start = -Math.PI / 2 + 2 * Math.PI * Math.max(this.progress, 0);
    this.ctx.fillStyle = "#99000000";
    this.ctx.beginPath();
    this.ctx.moveTo(w / 2, h / 2);
    this.ctx.arc(w / 2, h / 2, radius, start, 1.5 * Math.PI, false);
    this.ctx.closePath();
    this.ctx.fill();
  }

  build() {
    Canvas(this.ctx)
      .width(this.cellW)
      .height(this.cellH)
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => this.draw())
  }
}

/** A cameo cell of the bottom bar. */
@Component
export struct HudCameoCell {
  @ObjectLink data: HudCameoData;
  cellW: number = 66;
  cellH: number = 53;
  @Prop ink: string = HudPalette.forSide("allied").text;
  @Prop accent: string = HudPalette.forSide("allied").accent;
  @Prop warning: string = HudPalette.forSide("allied").warning;
  /** Sends a cameo's tap or hold command (JSON). */
  send: (json: string) => void = (json: string) => {};
  @State pressed: boolean = false;
  private press: PressTracker = new PressTracker();

  aboutToAppear(): void {
    this.press.onPressed = (down: boolean) => {
      this.pressed = down;
    };
  }

  aboutToDisappear(): void {
    this.press.reset();
  }

  private usable(): boolean {
    return this.data.enabled && this.data.tap.length > 0;
  }

  private spoken(): string {
    const parts: string[] = [this.data.title];
    if (this.data.status.length > 0) {
      parts.push(this.data.status);
    }
    if (this.data.count > 1) {
      parts.push(`×${this.data.count}`);
    }
    return parts.join(", ");
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.data.pixels !== null) {
        Image(this.data.pixels)
          .width(this.cellW)
          .height(this.cellH)
          .objectFit(ImageFit.Cover)
          .interpolation(ImageInterpolation.Medium)
          .opacity(this.pressed ? 0.6 : 1)
      } else {
        Text(this.data.title)
          .width(this.cellW)
          .height(this.cellH)
          .padding({ left: 3, right: 3, top: 2, bottom: 2 })
          .fontSize(10)
          .maxFontSize(10)
          .minFontSize(7)
          .fontWeight(SEMIBOLD)
          .fontColor(this.ink)
          .textShadow(TEXT_SHADOW)
          .maxLines(3)
          .textAlign(TextAlign.Center)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      HudWipe({ progress: this.data.progress, cellW: this.cellW, cellH: this.cellH })
      if (this.data.status.length > 0) {
        Text(this.data.status)
          .width(this.cellW)
          .height(15)
          .position({ x: 0, y: this.cellH - 15 })
          .fontSize(11)
          .fontWeight(SEMIBOLD)
          .fontColor(this.data.lit ? this.accent : this.ink)
          .textShadow(TEXT_SHADOW)
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .backgroundColor("#8C000000")
      }
      if (this.data.count > 1) {
        Row() {
          Text(` ${this.data.count} `)
            .fontSize(11)
            .fontWeight(FontWeight.Bolder)
            .fontFamily("monospace")
            .fontColor("#FF000000")
            .backgroundColor(this.warning)
            .borderRadius(7)
            .height(14)
            .constraintSize({ minWidth: 14 })
            .textAlign(TextAlign.Center)
        }
        .width(this.cellW)
        .justifyContent(FlexAlign.End)
        .padding({ top: 2, right: 2 })
      }
    }
    .width(this.cellW)
    .height(this.cellH)
    .clip(true)
    .backgroundColor(HUD_KEY_FILL)
    .borderRadius(6)
    // Only a cameo ready to place or armed wears a rim.
    .border({ width: this.data.lit ? 2 : 0, color: this.accent, radius: 6 })
    .opacity(this.usable() ? 1 : 0.4)
    .accessibilityText(this.spoken())
    .onAreaChange((_old: Area, area: Area) => {
      this.press.size(Number(area.width), Number(area.height));
    })
    .onTouch((event: TouchEvent) => {
      const hold = this.data.hold;
      this.press.touch(event, this.usable(), true, () => {
        if (this.data.tap.length > 0) {
          this.send(this.data.tap);
        }
      }, hold.length > 0 ? () => this.send(hold) : null);
    })
  }
}
