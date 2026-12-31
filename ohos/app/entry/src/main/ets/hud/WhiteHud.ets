// The phone's overlay, a port of iOS's ios/hud/WhiteHud.swift (Android's
// Y700HudView, docs/zh-CN/tablet-touch-hud.md) to an ArkUI Canvas: thin white
// frost and lines, nearly invisible at rest and solid while held. Always
// shown: a small view distance tag at the top left and two round keys at the
// left, Team and Cancel. On demand: the aimed building's ✓, the selection's
// Deploy, Stop and Scatter, the mixed selection's type chips, and the long
// press's order wheel. The engine still plays the battlefield
// (src/app/input/touch.rs): taps, the select box and two-finger pan; it has no
// pinch (`HudNative.setPinchAllowed(false)`), the strip zooms. Nothing is drawn
// over or taken from the original sidebar.
//
// Touches: the overlay covers the window and sees every finger. A finger that
// lands on one of its keys (iOS's `hitTest`) is blocked from the game; any
// other falls through to the XComponent below, which plays it, while the
// overlay still follows it for the long press's hold ring and order wheel
// (iOS's `TouchTracker`).
import { window } from "@kit.ArkUI";
import { image } from "@kit.ImageKit";
import { common } from "@kit.AbilityKit";
import { HudNative } from "./HudNative";
import { HudRoute } from "./HudRoute";
import * as Glass from "./WhiteHudArt";
import { Rgb } from "./WhiteHudArt";
import {
  aimTargetBox, arr, arrOrNull, bool, Box, clamp, Haptics, hypot, Insets, int, isNull, num, numAt, nowSeconds, obj,
  Pt, str, WhiteHudLayout, WhiteText, wire,
} from "./WhiteSupport";

const HOLD_FEEDBACK = 0.11;
/** `LONG_PRESS` of `src/app/input/touch.rs`: the engine decides the long press. */
const LONG_PRESS = 0.4;
const JOIN_HOLD = 0.42;
const ZOOM_COLLAPSE = 4.5;
const ZOOM_LEVELS: number[] = [0.75, 1.0, 1.25];
const TAP_SLOP = 16;
const SNAP = 14;

// What the overlay's own finger holds.
const H_NONE = "none";
/** The touch that opened the view distance strip: its lift does nothing. */
const H_OPENED = "opened";
const H_FAN = "fan";
const H_ZOOM_TRACK = "zoomTrack";
const H_TAP = "tap";
const H_EDIT = "edit";

// The layout editor's drag.
const E_NONE = "none";
const E_CANCEL = "cancel";
const E_GROUP = "group";
const E_SLIDER = "slider";

// Tap targets.
const T_CANCEL = "cancel";
const T_CONFIRM = "confirm";
const T_INFO = "info";

// The other controls a touch may land on.
const C_GROUP = "@group";
const C_ZOOM_TAG = "@zoomTag";
const C_TRACK = "@track";

const BAR_BASE = "base";
const BAR_ALERT = "alert";
const BAR_CHAT = "chat";
const BAR_LAYOUT = "layout";
const BAR_COLLAPSE = "collapse";

const ORDER_DEPLOY = "deploy";
const ORDER_STOP = "stop";
const ORDER_SCATTER = "scatter";

function barTarget(key: string): string {
  return "bar:" + key;
}

function orderTarget(key: string): string {
  return "order:" + key;
}

function chipTarget(index: number): string {
  return "chip:" + index;
}

class KeyBox {
  key: string;
  rect: Box;

  constructor(key: string, rect: Box) {
    this.key = key;
    this.rect = rect;
  }
}

class FanItem {
  slot: number;
  add: boolean;
  label: string;
  center: number;
  step: number;

  constructor(slot: number, add: boolean, label: string, center: number, step: number) {
    this.slot = slot;
    this.add = add;
    this.label = label;
    this.center = center;
    this.step = step;
  }
}

class EditorRow {
  label: string;
  share: number;
  value: string;

  constructor(label: string, share: number, value: string) {
    this.label = label;
    this.share = share;
    this.value = value;
  }
}

class PanelKey {
  rect: Box;
  label: string;
  on: boolean;

  constructor(rect: Box, label: string, on: boolean) {
    this.rect = rect;
    this.label = label;
    this.on = on;
  }
}

/** The layout editor's panel at the top of the battlefield. */
class EditorPanel {
  frame: Box = Box.zero();
  cancelTab: Box = Box.zero();
  groupTab: Box = Box.zero();
  rows: Box[] = [Box.zero(), Box.zero(), Box.zero()];
  tracks: Box[] = [Box.zero(), Box.zero(), Box.zero()];
  save: Box = Box.zero();
  reset: Box = Box.zero();
  cancel: Box = Box.zero();

  layout(area: Box): void {
    const width = Math.min(320, Math.max(240, area.w - 40));
    const height = 196;
    this.frame = new Box(area.minX + Math.max((area.w - width) / 2, 16), area.minY + 10, width, height);
    const pad = 12;
    const tabW = (width - pad * 2 - 8) / 2;
    const tabY = this.frame.minY + 10;
    this.cancelTab = new Box(this.frame.minX + pad, tabY, tabW, 30);
    this.groupTab = new Box(this.cancelTab.maxX + 8, tabY, tabW, 30);
    const rowTop = tabY + 30 + 8;
    const rowH = 34;
    for (let index = 0; index < 3; index++) {
      const y = rowTop + index * rowH;
      this.rows[index] = new Box(this.frame.minX + pad, y, width - pad * 2, rowH);
      this.tracks[index] = new Box(this.frame.minX + 80, y + rowH / 2 - 10, width - 80 - 54, 20);
    }
    const buttonY = this.frame.maxY - 40;
    const gap = 8;
    const buttonW = (width - pad * 2 - gap * 2) / 3;
    this.save = new Box(this.frame.minX + pad, buttonY, buttonW, 30);
    this.reset = new Box(this.save.maxX + gap, buttonY, buttonW, 30);
    this.cancel = new Box(this.reset.maxX + gap, buttonY, buttonW, 30);
  }
}

function step(value: number, target: number, delta: number): number {
  return Math.abs(value - target) <= delta ? target : value + (target > value ? delta : -delta);
}

/** The signed angle from `mid` to `angle`, in -180..<180: no seam at nine o'clock. */
function wrapDelta(angle: number, mid: number): number {
  const d = (angle - mid) % 360;
  return (d + 540) % 360 - 180;
}

/** `1.0×`, `0.75×`: a share of the start zoom. */
function shareLabel(share: number): string {
  const rounded = Math.round(share * 100) / 100;
  let label = rounded.toFixed(2);
  if (label.endsWith("0")) {
    label = label.substring(0, label.length - 1);
  }
  return label + "×";
}

function twoDigits(slot: number): string {
  return String(slot).padStart(2, "0");
}

/** The chat line's field, iOS's alert with one text field, Cancel and Send. */
@CustomDialog
struct WhiteChatDialog {
  controller?: CustomDialogController;
  onSend: (line: string) => void = (line: string) => {};
  onClose: () => void = () => {};
  @State line: string = "";

  private finish(send: boolean): void {
    if (send) {
      this.onSend(this.line);
    }
    this.onClose();
    this.controller?.close();
  }

  build() {
    Column({ space: 12 }) {
      Text(WhiteText.chat)
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
      TextInput({ text: this.line })
        .enterKeyType(EnterKeyType.Send)
        .defaultFocus(true)
        .onChange((value: string) => {
          this.line = value;
        })
        .onSubmit(() => this.finish(true))
      Row({ space: 12 }) {
        Button(WhiteText.cancel)
          .layoutWeight(1)
          .onClick(() => this.finish(false))
        Button(WhiteText.send)
          .layoutWeight(1)
          .onClick(() => this.finish(true))
      }
      .width("100%")
    }
    .padding(16)
  }
}

@Component
export struct WhiteHud {
  /** The page is on screen (onPageShow / onPageHide): iOS's app activity. */
  @Prop @Watch("foregroundChanged") pageShown: boolean = true;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasReady: boolean = false;
  private drawPending: boolean = false;
  private chatOpen: boolean = false;
  private chatDialog: CustomDialogController = new CustomDialogController({
    builder: WhiteChatDialog({
      onSend: (line: string) => this.sendChat(line),
      onClose: () => {
        this.chatOpen = false;
      },
    }),
    autoCancel: true,
    cancel: () => {
      this.chatOpen = false;
    },
  });

  // The window, in vp, and its safe area.
  private w: number = 0;
  private h: number = 0;
  private insets: Insets = new Insets();

  private foreground: boolean = false;
  private hidden: boolean = true;
  private state: ESObject = null;
  private lastWire: string = "";
  /** A zoom sent from the strip, shown until the next state confirms it; -1 none. */
  private zoomOverride: number = -1;
  private playing: boolean = false;
  private pollTimer: number = -1;
  private lastSafeWire: string = "";
  private bitmaps: Map<string, image.PixelMap | null> = new Map();
  private waitingPictures: Set<string> = new Set();
  private linkTimer: number = -1;
  private linkLive: boolean = false;
  private lastTick: number = 0;
  private watchTimer: number = -1;

  private layoutSpec: WhiteHudLayout = WhiteHudLayout.defaults();
  /** The layout before the editor opened, for its Cancel. */
  private editSnapshot: WhiteHudLayout = WhiteHudLayout.defaults();

  // ---- Geometry (vp), refreshed by `computeLayout` ----
  private playfieldRight: number = 0;
  private groupCenter: Pt = new Pt(0, 0);
  private groupR: number = 0;
  private cancelCenter: Pt = new Pt(0, 0);
  private cancelR: number = 0;
  private chipRect: Box = Box.zero();
  private barRect: Box = Box.zero();
  private trackRect: Box = Box.zero();
  private barKeys: KeyBox[] = [];
  private orderKeys: KeyBox[] = [];
  private confirmRect: Box | null = null;
  private filterRects: Box[] = [];
  private filterIds: string[] = [];
  private infoRect: Box | null = null;
  private panel: EditorPanel = new EditorPanel();

  // ---- Touch tracking (iOS's TouchTracker) ----
  /** Battlefield fingers by id and where they are, in the order they landed. */
  private battlefield: Map<number, Pt> = new Map();
  /** Fingers on the overlay's keys. */
  private overlayFingers: Set<number> = new Set();
  /** The overlay's one finger it follows (iOS's `isMultipleTouchEnabled = false`); -1 none. */
  private ownFinger: number = -1;
  /** The last hit test's answer, for the finger whose down follows it. */
  private pendingOverlay: boolean = false;
  /** Whether `pendingOverlay` is unused yet. */
  private pendingFresh: boolean = false;

  // ---- Interaction state ----
  private held: string = H_NONE;
  private heldTarget: string = "";
  private editDrag: string = E_NONE;
  private editRow: number = 0;
  private heldInside: boolean = false;
  private heldPoint: Pt = new Pt(0, 0);
  private editDragOffset: Pt = new Pt(0, 0);
  private editTarget: number = 0; // 0 Cancel, 1 Team
  private editing: boolean = false;
  private snapGuideX: number | null = null;

  private zoomOpen: boolean = false;
  private zoomTouchedAt: number = 0;
  private dragZoom: number | null = null;

  private fanItems: FanItem[] = [];
  private fanHover: number = -1;
  private fanHoverSince: number = 0;
  private fanDisband: boolean = false;
  private fanJoin: boolean = false;
  private fanFinger: Pt = new Pt(0, 0);
  private lastTeamSlot: number = -1;
  private lastTeamAt: number = 0;

  private wheelTouch: number = -1;
  private wheelBuilding: boolean = false;
  private wheelCenter: Pt = new Pt(0, 0);
  private wheelHold: Pt = new Pt(0, 0);
  private wheelFinger: Pt = new Pt(0, 0);
  private wheelSector: number = -1;

  /** A lone battlefield finger resting, while a long press would open the wheel; -1 none. */
  private restTouch: number = -1;
  private restStart: number = 0;
  private restPoint: Pt = new Pt(0, 0);
  /**
   * The last finger that rested and where: the engine's long press is read a
   * frame or more after it took hold, when the rest may have timed out.
   */
  private restedTouch: number = -1;
  private restedPoint: Pt = new Pt(0, 0);

  // Eased in and out, 0...1.
  private fanAnim: number = 0;
  private zoomAnim: number = 0;
  private wheelAnim: number = 0;
  private ordersAnim: number = 0;

  // ---- Life cycle ----

  private routeHandle: ((event: TouchEvent) => HitTestMode) | null = null;

  aboutToAppear(): void {
    this.layoutSpec = WhiteHudLayout.load(this.hostContext());
    this.routeHandle = (event: TouchEvent): HitTestMode => this.intercept(event);
    HudRoute.current = this.routeHandle;
    // HudHost attaches and detaches the engine's overlay: a fold swaps this
    // for TouchHud, whose appear may come before this one's disappear.
    // The phone zooms from its view distance strip only: a pinch would catch
    // the two-finger pan.
    HudNative.setPinchAllowed(false);
    HudNative.setLongPressReady(false);
    this.setForeground(this.pageShown);
  }

  aboutToDisappear(): void {
    if (HudRoute.current === this.routeHandle) {
      HudRoute.current = null;
    }
    this.setForeground(false);
    HudNative.setLongPressReady(false);
    HudNative.setPinchAllowed(true);
  }

  foregroundChanged(): void {
    this.setForeground(this.pageShown);
  }

  private hostContext(): common.Context | undefined {
    try {
      return this.getUIContext().getHostContext() as common.Context;
    } catch (error) {
      return undefined;
    }
  }

  private setForeground(resumed: boolean): void {
    this.foreground = resumed;
    clearTimeout(this.pollTimer);
    this.pollTimer = -1;
    if (resumed) {
      this.lastWire = "";
      this.lastSafeWire = "";
      this.poll();
    } else {
      this.resetGestures();
      if (this.editing) {
        this.closeEditor(false);
      }
      this.hidden = true;
      this.stopLink();
      this.stopFingerWatch();
      this.closeChat();
      this.setNeedsDisplay();
      this.updateLongPressReady();
    }
  }

  // ---- Polling ----

  private poll(): void {
    if (!this.foreground) {
      return;
    }
    this.checkEngine();
    const wireText = HudNative.state();
    if (wireText !== this.lastWire) {
      this.lastWire = wireText;
      try {
        this.state = wireText.length === 0 ? null : JSON.parse(wireText);
      } catch (error) {
        this.state = null;
      }
      this.zoomOverride = -1;
      const nowPlaying = int(this.state, "v") === 1 && bool(this.state, "inGame");
      if (this.playing && !nowPlaying) {
        this.resetMatch();
      }
      this.playing = nowPlaying;
      this.render();
    } else if (!this.hidden && this.waitingPictures.size > 0) {
      this.setNeedsDisplay();
    }
    const delay = this.playing && this.aiming() ? 33 : this.playing ? 100 : 250;
    this.pollTimer = setTimeout(() => this.poll(), delay);
  }

  /**
   * What the engine decided since the last look: a long press handed to the
   * overlay (iOS calls `claimLongPress` synchronously instead) and its
   * vibration.
   */
  private checkEngine(): void {
    if (HudNative.takeHaptic()) {
      Haptics.impact();
    }
    if (HudNative.takeLongPress()) {
      this.claimLongPress();
      this.updateLongPressReady();
    }
  }

  /** Looks every frame while a battlefield finger is down, for the long press. */
  private startFingerWatch(): void {
    if (this.watchTimer >= 0) {
      return;
    }
    this.watchTimer = setInterval(() => {
      this.checkEngine();
      if (this.battlefield.size === 0) {
        this.stopFingerWatch();
      }
    }, 16);
  }

  private stopFingerWatch(): void {
    if (this.watchTimer >= 0) {
      clearInterval(this.watchTimer);
      this.watchTimer = -1;
    }
  }

  // ---- Reading the state ----

  private visible(): boolean {
    return this.foreground && this.playing && !bool(this.state, "menu");
  }

  private replay(): boolean {
    return bool(this.state, "replay");
  }

  private watching(): boolean {
    return bool(this.state, "observer") || this.replay();
  }

  private aiming(): boolean {
    return !isNull(this.state, "aim");
  }

  private ownUnits(): ESObject[] {
    return arr(this.state, "selection").filter((item: ESObject) =>
      item !== null && typeof item === "object" && bool(item, "mine") && !bool(item, "building"));
  }

  private ownBuilding(): ESObject | null {
    return obj(this.state, "building");
  }

  private deployable(): boolean {
    return this.ownUnits().some((item: ESObject) => bool(item, "deploy"));
  }

  private teamSize(slot: number): number {
    return Math.trunc(numAt(arrOrNull(this.state, "groups"), slot - 1));
  }

  private teamCount(): number {
    return arr(this.state, "groups").length;
  }

  private zoomBase(): number {
    return Math.max(num(this.state, "zoomBase", 1), 0.1);
  }

  /** The camera's zoom as a share of the zoom a match starts at. */
  private zoomShare(): number {
    const zoom = this.zoomOverride >= 0 ? this.zoomOverride : num(this.state, "zoom", this.zoomBase());
    return zoom / this.zoomBase();
  }

  private render(): void {
    const show = this.visible();
    if (this.hidden === show) {
      this.hidden = !show;
    }
    if (!show) {
      this.resetGestures();
      if (this.editing) {
        this.closeEditor(false);
      }
      this.stopLink();
      this.setNeedsDisplay();
      this.updateLongPressReady();
      return;
    }
    if (this.watching()) {
      if (this.held === H_FAN) {
        this.held = H_NONE;
      }
      this.abortWheel();
    }
    this.reportSafeArea();
    // The animation's next tick eases toward what this state shows (the order
    // row, the ✓): lay it out now, not at the next draw.
    this.computeLayout();
    this.needAnimation();
    this.setNeedsDisplay();
    this.updateLongPressReady();
  }

  // ---- Layout ----

  /** The safe area: the cutout and any system bar the window avoids, in vp. */
  private readInsets(): void {
    const next = new Insets();
    try {
      const context = this.getUIContext();
      const win = window.findWindow(context.getWindowName());
      const rect = win.getWindowProperties().windowRect;
      const types: window.AvoidAreaType[] = [
        window.AvoidAreaType.TYPE_CUTOUT,
        window.AvoidAreaType.TYPE_SYSTEM,
        window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR,
      ];
      for (const type of types) {
        const area = win.getWindowAvoidArea(type);
        if (area.leftRect.width > 0) {
          next.left = Math.max(next.left, context.px2vp(area.leftRect.left + area.leftRect.width));
        }
        if (area.topRect.height > 0) {
          next.top = Math.max(next.top, context.px2vp(area.topRect.top + area.topRect.height));
        }
        if (area.rightRect.width > 0) {
          next.right = Math.max(next.right, context.px2vp(rect.width - area.rightRect.left));
        }
        if (area.bottomRect.height > 0) {
          next.bottom = Math.max(next.bottom, context.px2vp(rect.height - area.bottomRect.top));
        }
      }
    } catch (error) {
      // No avoid areas: the whole window is safe.
    }
    this.insets = next;
  }

  /** The original sidebar, in vp, while the engine draws it. */
  private columnRect(): Box | null {
    const column: ESObject[] | null = arrOrNull(this.state, "column");
    if (column === null || column.length < 4) {
      return null;
    }
    return new Box(numAt(column, 0) * this.w, numAt(column, 1) * this.h, numAt(column, 2) * this.w,
      numAt(column, 3) * this.h);
  }

  private computeLayout(): void {
    const w = this.w;
    const h = this.h;
    if (w <= 0 || h <= 0) {
      return;
    }
    const inset = this.insets;
    const column = this.columnRect();
    if (column !== null && column.minX > w * 0.45) {
      this.playfieldRight = column.minX;
    } else {
      this.playfieldRight = w - inset.right;
    }
    const pf = this.playfieldRight;
    const watching = this.watching();
    const aiming = this.aiming();
    const ownUnits: ESObject[] = this.ownUnits();

    // The view distance tag, and the strip it opens into.
    const x0 = inset.left + 10;
    this.chipRect = new Box(x0, inset.top + 8, 58, 24);
    const keys: string[] = [BAR_BASE, BAR_ALERT];
    if (!this.replay()) {
      keys.push(BAR_CHAT);
    }
    if (!watching) {
      keys.push(BAR_LAYOUT);
    }
    const keyW = WhiteText.chinese ? 44 : 54;
    const trackW = 132;
    const collapseW = 30;
    const barH = 32;
    const barY = inset.top + 6;
    const barW = Math.min(trackW + keyW * keys.length + collapseW, pf - x0 - 8);
    this.barRect = new Box(x0, barY, barW, barH);
    this.trackRect = new Box(x0, barY, trackW, barH);
    this.barKeys = [];
    let kx = this.trackRect.maxX;
    for (const key of keys) {
      this.barKeys.push(new KeyBox(key, new Box(kx, barY, keyW, barH)));
      kx += keyW;
    }
    this.barKeys.push(new KeyBox(BAR_COLLAPSE, new Box(kx, barY, Math.max(this.barRect.maxX - kx, collapseW), barH)));

    // The two round keys, inside the battlefield and the safe area.
    const spec = this.layoutSpec;
    this.groupR = spec.groupD / 2;
    this.groupCenter = new Pt(
      clamp(inset.left + spec.groupX, inset.left + this.groupR + 6, pf - this.groupR - 8),
      clamp(h * spec.groupY, inset.top + this.groupR + 40, h - inset.bottom - this.groupR - 6));
    this.cancelR = spec.cancelD / 2;
    this.cancelCenter = new Pt(
      clamp(inset.left + spec.cancelX, inset.left + this.cancelR + 6, pf - this.cancelR - 8),
      clamp(h * spec.cancelY, inset.top + this.cancelR + 40, h - inset.bottom - this.cancelR - 6));

    // The selection's orders, in a row right of Cancel.
    this.orderKeys = [];
    if (!watching && ownUnits.length > 0) {
      const list: string[] = [];
      if (this.deployable()) {
        list.push(ORDER_DEPLOY);
      }
      list.push(ORDER_STOP);
      list.push(ORDER_SCATTER);
      const orderW = WhiteText.chinese ? 54 : 66;
      const orderH = 30;
      const gap = 8;
      let x = this.cancelCenter.x + this.cancelR + 14;
      const y = clamp(this.cancelCenter.y - orderH / 2, inset.top + 48, h - inset.bottom - orderH - 8);
      for (const key of list) {
        if (x + orderW > pf - 8) {
          continue;
        }
        this.orderKeys.push(new KeyBox(key, new Box(x, y, orderW, orderH)));
        x += orderW + gap;
      }
    }

    // The aimed building's ✓, just under where it lands.
    this.confirmRect = null;
    if (aiming && !watching) {
      const sizeW = 68;
      const sizeH = 30;
      let anchor = new Pt(pf / 2, h * 0.72);
      const aimAt: ESObject | null = obj(this.state, "aimAt");
      if (aimAt !== null) {
        const target = aimTargetBox(num(aimAt, "x"), num(aimAt, "y"), num(aimAt, "w"), num(aimAt, "h"), w, h);
        anchor = new Pt(target.midX, target.maxY + 12);
      }
      this.confirmRect = new Box(
        clamp(anchor.x - sizeW / 2, inset.left + 12, pf - sizeW - 12),
        clamp(anchor.y, inset.top + 48, h - inset.bottom - sizeH - 10),
        sizeW, sizeH);
    }

    // The mixed selection's type chips, along the bottom.
    this.filterRects = [];
    this.filterIds = [];
    if (!watching && !aiming && ownUnits.length >= 2 && !this.editing) {
      const shown: ESObject[] = ownUnits.slice(0, 8);
      const itemW = 46;
      const itemH = 38;
      const gap = 4;
      const total = shown.length * itemW + (shown.length - 1) * gap;
      const floorX = Math.max(inset.left + 12, this.cancelCenter.x + this.cancelR + 10);
      const startX = clamp((pf - total) / 2, floorX, pf - total - 12);
      const top = h - inset.bottom - itemH - 6;
      for (let index = 0; index < shown.length; index++) {
        const x = startX + index * (itemW + gap);
        if (x + itemW > pf - 4) {
          break;
        }
        this.filterRects.push(new Box(x, top, itemW, itemH));
        this.filterIds.push(str(shown[index], "id"));
      }
    }

    // What a long press on someone else's object showed.
    this.infoRect = null;
    const info: ESObject | null = obj(this.state, "info");
    if (info !== null) {
      const lines = this.infoLines(info);
      const width = Math.max(Glass.textWidth(this.ctx, lines[0], 12, true), Glass.textWidth(this.ctx, lines[1], 11)) + 44;
      const y = (this.zoomOpen ? this.barRect.maxY : this.chipRect.maxY) + 10;
      this.infoRect = new Box(x0, y, Math.min(width, pf - x0 - 8), 42);
    }

    if (this.editing) {
      this.panel.layout(new Box(inset.left, inset.top, pf - inset.left, h));
    }
  }

  private infoLines(info: ESObject): string[] {
    return [str(info, "name", str(info, "type")), WhiteText.healthValues(int(info, "hp"), int(info, "max"))];
  }

  // ---- The order wheel (the engine's long press) ----

  /** iOS's `claimLongPress` precondition, kept current for the engine. */
  private longPressReady(): boolean {
    return this.visible() && !this.watching() && !this.editing && !this.aiming() && this.held === H_NONE &&
      this.wheelTouch < 0 && this.battlefield.size === 1 &&
      (this.ownUnits().length > 0 || this.ownBuilding() !== null);
  }

  private updateLongPressReady(): void {
    HudNative.setLongPressReady(this.longPressReady());
  }

  private firstBattlefield(): number {
    for (const id of this.battlefield.keys()) {
      return id;
    }
    return -1;
  }

  /**
   * Takes the battlefield's long press that rests off the player's own
   * objects while units or a building of theirs are selected.
   */
  private claimLongPress(): boolean {
    if (!this.visible() || this.watching() || this.editing || this.aiming() || this.held !== H_NONE ||
      this.wheelTouch >= 0 || this.battlefield.size !== 1) {
      return false;
    }
    const touch = this.firstBattlefield();
    const location = this.battlefield.get(touch);
    if (touch < 0 || location === undefined) {
      return false;
    }
    if (this.ownUnits().length > 0) {
      this.wheelBuilding = false;
    } else if (this.ownBuilding() !== null) {
      this.wheelBuilding = true;
    } else {
      return false;
    }
    this.computeLayout();
    this.wheelTouch = touch;
    this.wheelHold = this.restTouch === touch ? this.restPoint
      : this.restedTouch === touch ? this.restedPoint : location;
    this.wheelFinger = location;
    const margin = 82;
    const inset = this.insets;
    this.wheelCenter = new Pt(
      clamp(this.wheelHold.x, inset.left + margin, this.playfieldRight - margin),
      clamp(this.wheelHold.y, inset.top + margin, this.h - inset.bottom - margin));
    this.wheelSector = -1;
    this.wheelAnim = 0;
    this.restTouch = -1;
    this.needAnimation();
    return true;
  }

  private fingerBegan(touch: number, point: Pt): void {
    if (this.wheelTouch >= 0 && touch !== this.wheelTouch) {
      // A second finger: the hand pans or pinches instead.
      this.abortWheel();
    }
    if (this.battlefield.size === 1 && this.visible() && !this.watching() && !this.aiming() && !this.editing &&
      (this.ownUnits().length > 0 || this.ownBuilding() !== null)) {
      this.restTouch = touch;
      this.restStart = nowSeconds();
      this.restPoint = point;
      this.restedTouch = touch;
      this.restedPoint = point;
      this.needAnimation();
    } else if (this.restTouch >= 0) {
      this.restTouch = -1;
      this.setNeedsDisplay();
    }
  }

  private fingerMoved(touch: number, point: Pt): void {
    if (touch === this.wheelTouch) {
      this.wheelFinger = point;
      const dx = point.x - this.wheelCenter.x;
      const dy = point.y - this.wheelCenter.y;
      let next = -1;
      if (hypot(dx, dy) >= 24) {
        next = Math.abs(dy) >= Math.abs(dx) ? (dy < 0 ? 0 : 2) : (dx > 0 ? 1 : 3);
      }
      if (next !== this.wheelSector) {
        this.wheelSector = next;
        if (next >= 0) {
          Haptics.selection();
        }
      }
      this.setNeedsDisplay();
    } else if (touch === this.restTouch) {
      if (hypot(point.x - this.restPoint.x, point.y - this.restPoint.y) > 12) {
        this.restTouch = -1;
        this.restedTouch = -1;
        this.setNeedsDisplay();
      }
    }
  }

  private fingerEnded(touch: number, cancelled: boolean): void {
    if (touch === this.restTouch) {
      this.restTouch = -1;
      this.setNeedsDisplay();
    }
    if (touch === this.restedTouch) {
      this.restedTouch = -1;
    }
    if (touch !== this.wheelTouch) {
      return;
    }
    const sector = this.wheelSector;
    const building = this.wheelBuilding;
    const hold = this.wheelHold;
    this.wheelTouch = -1;
    this.wheelSector = -1;
    this.needAnimation();
    if (cancelled || sector < 0) {
      return;
    }
    if (!building) {
      const at: number[] = [hold.x / Math.max(this.w, 1), hold.y / Math.max(this.h, 1)];
      if (sector === 0) {
        this.command("order", { "order": "attackMove", "at": at });
      } else if (sector === 1) {
        this.command("order", { "order": "forceFire", "at": at });
      } else if (sector === 2) {
        this.command("order", { "order": "forceMove", "at": at });
      } else {
        this.command("order", { "order": "guard" });
      }
      Haptics.impact();
    } else {
      if (sector === 0) {
        this.command("building", { "action": "repair" });
      } else if (sector === 1) {
        const building: ESObject | null = this.ownBuilding();
        if (building !== null && bool(building, "factory")) {
          this.command("building", { "action": "primary" });
        }
      } else if (sector === 2) {
        this.command("building", { "action": "sell" });
      } else {
        this.command("deselect");
      }
      Haptics.impact();
    }
  }

  private abortWheel(): void {
    if (this.wheelTouch < 0) {
      return;
    }
    this.wheelTouch = -1;
    this.wheelSector = -1;
    this.needAnimation();
  }

  // ---- Touch routing ----

  /**
   * iOS's `hitTest`: only the overlay's own controls take a touch; the rest
   * fall through to the battlefield. A second finger joins the first one's
   * target.
   */
  private takesTouch(p: Pt): boolean {
    if (this.hidden) {
      return false;
    }
    if (this.editing) {
      return true;
    }
    if (this.battlefield.size > 0) {
      return false;
    }
    if (this.overlayFingers.size > 0) {
      return true;
    }
    this.computeLayout();
    return this.control(p) !== null;
  }

  private intercept(event: TouchEvent): HitTestMode {
    const list: TouchObject[] = event.changedTouches !== undefined && event.changedTouches.length > 0
      ? event.changedTouches : event.touches;
    if (list === undefined || list.length === 0) {
      this.pendingFresh = false;
      return HitTestMode.Transparent;
    }
    this.pendingOverlay = this.takesTouch(new Pt(list[0].x, list[0].y));
    this.pendingFresh = true;
    return this.pendingOverlay ? HitTestMode.Block : HitTestMode.Transparent;
  }

  private onTouchEvent(event: TouchEvent): void {
    const changed: TouchObject[] = event.changedTouches !== undefined && event.changedTouches.length > 0
      ? event.changedTouches : event.touches;
    if (event.type === TouchType.Down || event.type === TouchType.Move) {
      this.forgetLostFingers(event.touches);
    }
    if (event.type === TouchType.Down) {
      for (const t of changed) {
        this.touchDown(t.id, new Pt(t.x, t.y));
      }
    } else if (event.type === TouchType.Move) {
      for (const t of event.touches) {
        if (this.battlefield.has(t.id)) {
          this.battlefield.set(t.id, new Pt(t.x, t.y));
        }
      }
      for (const t of changed) {
        this.touchMoved(t.id, new Pt(t.x, t.y));
      }
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      for (const t of changed) {
        this.touchUp(t.id, new Pt(t.x, t.y), event.type === TouchType.Cancel);
      }
    }
    this.updateLongPressReady();
  }

  private touchDown(id: number, p: Pt): void {
    if (this.overlayFingers.has(id) || this.battlefield.has(id)) {
      return;
    }
    // Without a hit test of its own, a finger joins the first one's target.
    const mine = this.pendingFresh ? this.pendingOverlay
      : !this.hidden && (this.editing || (this.battlefield.size === 0 && this.overlayFingers.size > 0));
    this.pendingFresh = false;
    if (mine) {
      this.overlayFingers.add(id);
      if (this.ownFinger < 0) {
        this.ownFinger = id;
        this.touchesBegan(p);
      }
    } else {
      this.battlefield.set(id, p);
      this.startFingerWatch();
      this.fingerBegan(id, p);
    }
  }

  /**
   * Every finger down is on the overlay (it covers the window), so one the
   * event no longer lists lifted unseen: it ends as cancelled.
   */
  private forgetLostFingers(current: TouchObject[]): void {
    const live = new Set<number>();
    for (const t of current) {
      live.add(t.id);
    }
    const lost: number[] = [];
    this.battlefield.forEach((_point: Pt, id: number) => {
      if (!live.has(id)) {
        lost.push(id);
      }
    });
    this.overlayFingers.forEach((id: number) => {
      if (!live.has(id) && lost.indexOf(id) < 0) {
        lost.push(id);
      }
    });
    for (const id of lost) {
      const point = this.battlefield.get(id);
      this.touchUp(id, point !== undefined ? point : new Pt(0, 0), true);
    }
  }

  private touchMoved(id: number, p: Pt): void {
    if (id === this.ownFinger) {
      this.touchesMoved(p);
    } else if (this.battlefield.has(id)) {
      this.battlefield.set(id, p);
      this.fingerMoved(id, p);
    }
  }

  private touchUp(id: number, p: Pt, cancelled: boolean): void {
    if (id === this.ownFinger) {
      this.ownFinger = -1;
      if (cancelled) {
        this.touchesCancelled();
      } else {
        this.touchesEnded();
      }
    }
    if (this.battlefield.has(id)) {
      this.battlefield.set(id, p);
      this.fingerEnded(id, cancelled);
    }
    this.battlefield.delete(id);
    this.overlayFingers.delete(id);
  }

  /** The control under `p`: a tap target, or one of `C_GROUP`, `C_ZOOM_TAG`, `C_TRACK`. */
  private control(p: Pt): string | null {
    if (p.x >= this.playfieldRight) {
      return null;
    }
    if (this.zoomOpen || this.zoomAnim > 0.5) {
      if (this.barRect.inset(0, -6).contains(p)) {
        if (this.trackRect.inset(0, -6).contains(p)) {
          return this.replay() ? null : C_TRACK;
        }
        for (const key of this.barKeys) {
          if (key.rect.inset(0, -6).contains(p)) {
            if (key.key === BAR_ALERT && arrOrNull(this.state, "alert") === null) {
              return null;
            }
            return barTarget(key.key);
          }
        }
      }
    } else if (this.chipRect.inset(-6, -6).contains(p)) {
      return C_ZOOM_TAG;
    }
    if (!this.watching()) {
      if (hypot(p.x - this.groupCenter.x, p.y - this.groupCenter.y) <= this.groupR + 4) {
        return C_GROUP;
      }
      if (this.held !== H_FAN && this.fanAnim < 0.15 &&
        hypot(p.x - this.cancelCenter.x, p.y - this.cancelCenter.y) <= this.cancelR + 4) {
        return T_CANCEL;
      }
      if (this.confirmRect !== null && this.confirmRect.inset(-8, -8).contains(p)) {
        return T_CONFIRM;
      }
      if (this.ordersAnim > 0.2 && this.fanAnim < 0.15) {
        for (const key of this.orderKeys) {
          if (key.rect.inset(-3, -6).contains(p)) {
            return orderTarget(key.key);
          }
        }
      }
      for (let index = 0; index < this.filterRects.length; index++) {
        if (this.filterRects[index].inset(-2, -4).contains(p)) {
          return chipTarget(index);
        }
      }
    }
    if (this.infoRect !== null && this.infoRect.contains(p)) {
      return T_INFO;
    }
    return null;
  }

  private rectOf(target: string): Box | null {
    if (target === T_CANCEL) {
      return new Box(this.cancelCenter.x - this.cancelR, this.cancelCenter.y - this.cancelR, this.cancelR * 2,
        this.cancelR * 2);
    }
    if (target === T_CONFIRM) {
      return this.confirmRect;
    }
    if (target === T_INFO) {
      return this.infoRect;
    }
    for (const key of this.barKeys) {
      if (barTarget(key.key) === target) {
        return key.rect;
      }
    }
    for (const key of this.orderKeys) {
      if (orderTarget(key.key) === target) {
        return key.rect;
      }
    }
    for (let index = 0; index < this.filterRects.length; index++) {
      if (chipTarget(index) === target) {
        return this.filterRects[index];
      }
    }
    return null;
  }

  private touchesBegan(point: Pt): void {
    this.computeLayout();
    if (this.editing) {
      this.editBegan(point);
      return;
    }
    if (this.held !== H_NONE) {
      return;
    }
    const control = this.control(point);
    if (control === C_GROUP) {
      this.rebuildFan();
      this.held = H_FAN;
      this.fanHover = -1;
      this.fanDisband = false;
      this.fanJoin = false;
      this.fanFinger = point;
      Haptics.selection();
    } else if (control === C_ZOOM_TAG) {
      this.zoomOpen = true;
      this.zoomTouchedAt = nowSeconds();
      this.held = H_OPENED;
      Haptics.selection();
    } else if (control === C_TRACK) {
      this.held = H_ZOOM_TRACK;
      this.zoomTouchedAt = nowSeconds();
      this.dragZoomTo(point.x);
    } else if (control !== null) {
      this.held = H_TAP;
      this.heldTarget = control;
      this.heldInside = true;
      if (control.startsWith("bar:")) {
        this.zoomTouchedAt = nowSeconds();
      }
    }
    this.heldPoint = point;
    this.needAnimation();
    this.setNeedsDisplay();
  }

  private touchesMoved(point: Pt): void {
    if (this.editing) {
      this.editMoved(point);
      return;
    }
    if (this.held === H_FAN) {
      this.updateFan(point);
    } else if (this.held === H_ZOOM_TRACK) {
      this.dragZoomTo(point.x);
    } else if (this.held === H_TAP) {
      const rect = this.rectOf(this.heldTarget);
      if (rect !== null) {
        this.heldInside = this.heldTarget === T_CANCEL
          ? hypot(point.x - this.cancelCenter.x, point.y - this.cancelCenter.y) <= this.cancelR + TAP_SLOP
          : rect.inset(-TAP_SLOP, -TAP_SLOP).contains(point);
      }
    }
    this.setNeedsDisplay();
  }

  private touchesEnded(): void {
    if (this.editing) {
      this.editEnded();
      return;
    }
    if (this.held === H_FAN) {
      this.commitFan();
    } else if (this.held === H_ZOOM_TRACK) {
      this.dragZoom = null;
      this.zoomTouchedAt = nowSeconds();
    } else if (this.held === H_TAP && this.heldInside) {
      this.fire(this.heldTarget);
    }
    this.held = H_NONE;
    this.heldInside = false;
    this.needAnimation();
    this.setNeedsDisplay();
  }

  private touchesCancelled(): void {
    if (this.editing) {
      this.editEnded();
      return;
    }
    this.held = H_NONE;
    this.heldInside = false;
    this.dragZoom = null;
    this.needAnimation();
    this.setNeedsDisplay();
  }

  private fire(target: string): void {
    if (target === T_CANCEL) {
      this.command(this.aiming() ? "cancelAim" : "deselect");
      Haptics.selection();
    } else if (target === T_CONFIRM) {
      this.command("confirm");
      Haptics.notice();
    } else if (target === T_INFO) {
      this.command("closeInfo");
    } else if (target.startsWith("bar:")) {
      this.zoomTouchedAt = nowSeconds();
      const key = target.substring(4);
      if (key === BAR_BASE) {
        this.command("base");
      } else if (key === BAR_ALERT) {
        this.command("event");
      } else if (key === BAR_CHAT) {
        this.openChat();
      } else if (key === BAR_LAYOUT) {
        this.openEditor();
      } else if (key === BAR_COLLAPSE) {
        this.zoomOpen = false;
      }
      Haptics.selection();
    } else if (target.startsWith("order:")) {
      const key = target.substring(6);
      if (key === ORDER_DEPLOY) {
        this.command("order", { "order": "deploy" });
      } else if (key === ORDER_STOP) {
        this.command("order", { "order": "stop" });
      } else if (key === ORDER_SCATTER) {
        this.command("order", { "order": "scatter" });
      }
      Haptics.selection();
    } else if (target.startsWith("chip:")) {
      const index = Number(target.substring(5));
      if (index >= 0 && index < this.filterIds.length) {
        this.command("selectType", { "id": this.filterIds[index] });
      }
      Haptics.selection();
    }
  }

  private resetGestures(): void {
    this.held = H_NONE;
    this.heldInside = false;
    this.dragZoom = null;
    this.fanHover = -1;
    this.fanDisband = false;
    this.fanJoin = false;
    this.wheelTouch = -1;
    this.wheelSector = -1;
    this.restTouch = -1;
    this.restedTouch = -1;
  }

  // ---- View distance ----

  /** The track's x for a share of the start zoom, 0.75 at the left to 1.25 at the right. */
  private trackX(share: number): number {
    const left = this.trackRect.minX + 16;
    const right = this.trackRect.maxX - 16;
    return left + (right - left) * clamp((share - 0.75) / 0.5, 0, 1);
  }

  /**
   * A drag on the track: the knob follows, caught by the three marks, and the
   * zoom eases to the nearest one.
   */
  private dragZoomTo(x: number): void {
    const left = this.trackRect.minX + 16;
    const right = this.trackRect.maxX - 16;
    const t = clamp((x - left) / Math.max(right - left, 1), 0, 1);
    const nearest = t < 0.28 ? 0 : t > 0.72 ? 2 : 1;
    const mark = nearest * 0.5;
    this.dragZoom = 0.75 + 0.5 * (Math.abs(t - mark) < 0.19 ? mark : t);
    this.zoomTouchedAt = nowSeconds();
    const level = ZOOM_LEVELS[nearest];
    if (Math.abs(this.zoomShare() - level) > 0.01) {
      this.command("zoom", { "to": this.zoomBase() * level });
      // Shown at once; the next state confirms it.
      this.zoomOverride = this.zoomBase() * level;
      Haptics.selection();
    }
  }

  // ---- Team ring ----

  private fanInner(): number {
    return this.groupR + 7;
  }

  private fanOuter(): number {
    return this.fanInner() + this.layoutSpec.ring;
  }

  /**
   * Two teams or fewer: 01 at twelve, 02 at three, + at six (nine stays
   * empty). More: every team and + around the whole circle from twelve.
   */
  private rebuildFan(): void {
    this.fanItems = [];
    const slots: number[] = [];
    for (let slot = 1; slot <= Math.max(this.teamCount(), 1); slot++) {
      slots.push(slot);
    }
    const populated = slots.filter((slot: number) => this.teamSize(slot) > 0);
    const empty = slots.filter((slot: number) => this.teamSize(slot) === 0);
    if (populated.length <= 2) {
      let s0 = 1;
      let s1 = 2;
      if (!populated.every((slot: number) => slot <= 2)) {
        s0 = populated[0];
        s1 = populated.length >= 2 ? populated[1] : (s0 === 1 ? 2 : 1);
      }
      const free = empty.find((slot: number) => slot !== s0 && slot !== s1);
      const add = free !== undefined ? free : 3;
      this.fanItems = [
        new FanItem(s0, false, twoDigits(s0), -90, 90),
        new FanItem(s1, false, twoDigits(s1), 0, 90),
        new FanItem(add, true, "+", 90, 90),
      ];
      return;
    }
    const total = populated.length + (empty.length === 0 ? 0 : 1);
    const stepDeg = 360 / total;
    populated.forEach((slot: number, index: number) => {
      this.fanItems.push(new FanItem(slot, false, twoDigits(slot), -90 + index * stepDeg, stepDeg));
    });
    if (empty.length > 0) {
      this.fanItems.push(new FanItem(empty[0], true, "+", -90 + populated.length * stepDeg, stepDeg));
    }
  }

  private updateFan(point: Pt): void {
    this.fanFinger = point;
    const dx = point.x - this.groupCenter.x;
    const dy = point.y - this.groupCenter.y;
    const distance = hypot(dx, dy);
    if (distance < this.fanInner() - 6) {
      this.fanHover = -1;
      this.fanDisband = false;
      this.fanJoin = false;
      return;
    }
    const degrees = Math.atan2(dy, dx) * 180 / Math.PI;
    let best = -1;
    let bestDelta = Number.MAX_VALUE;
    for (let index = 0; index < this.fanItems.length; index++) {
      const delta = Math.abs(wrapDelta(degrees, this.fanItems[index].center));
      if (delta <= this.fanItems[index].step / 2 && delta < bestDelta) {
        best = index;
        bestDelta = delta;
      }
    }
    if (best < 0) {
      this.fanHover = -1;
      this.fanDisband = false;
      this.fanJoin = false;
      return;
    }
    const item = this.fanItems[best];
    const populated = !item.add && this.teamSize(item.slot) > 0;
    if (best !== this.fanHover) {
      this.fanHover = best;
      this.fanHoverSince = nowSeconds();
      this.fanDisband = false;
      this.fanJoin = false;
      Haptics.selection();
      this.needAnimation();
    }
    // Only a team that exists has the disband band.
    const disband = populated && distance > this.fanOuter() + 2;
    if (disband !== this.fanDisband) {
      this.fanDisband = disband;
      if (disband) {
        this.fanJoin = false;
        Haptics.impact();
      }
    }
  }

  private commitFan(): void {
    const hover = this.fanHover;
    const disband = this.fanDisband;
    const join = this.fanJoin;
    this.fanHover = -1;
    this.fanDisband = false;
    this.fanJoin = false;
    if (hover < 0 || hover >= this.fanItems.length) {
      return;
    }
    const item = this.fanItems[hover];
    const populated = !item.add && this.teamSize(item.slot) > 0;
    const units = this.ownUnits().length > 0;
    if (disband && populated) {
      this.command("group", { "n": item.slot, "clear": true });
      Haptics.notice();
    } else if (join && populated && units) {
      this.command("group", { "n": item.slot, "add": true });
      Haptics.notice();
    } else if (!populated) {
      if (!units) {
        return;
      }
      this.command("group", { "n": item.slot, "assign": true });
      Haptics.notice();
    } else {
      const now = nowSeconds();
      const center = this.lastTeamSlot === item.slot && now - this.lastTeamAt < 1.2;
      if (center) {
        this.command("group", { "n": item.slot, "center": true });
        this.lastTeamSlot = -1;
      } else {
        this.command("group", { "n": item.slot });
        this.lastTeamSlot = item.slot;
        this.lastTeamAt = now;
      }
      Haptics.selection();
    }
  }

  // ---- Layout editor ----

  private openEditor(): void {
    this.editSnapshot = this.layoutSpec.copy();
    this.editing = true;
    this.editTarget = 0;
    this.held = H_NONE;
    this.zoomOpen = false;
    this.abortWheel();
    this.restTouch = -1;
    Haptics.impact();
    this.setNeedsDisplay();
  }

  private closeEditor(save: boolean): void {
    if (save) {
      this.layoutSpec.save(this.hostContext());
      Haptics.notice();
    } else {
      this.layoutSpec = this.editSnapshot.copy();
    }
    this.editing = false;
    this.held = H_NONE;
    this.snapGuideX = null;
    this.setNeedsDisplay();
  }

  private editBegan(p: Pt): void {
    this.held = H_EDIT;
    this.editDrag = E_NONE;
    this.snapGuideX = null;
    const panel = this.panel;
    let row = -1;
    for (let index = 0; index < panel.rows.length; index++) {
      if (panel.rows[index].contains(p)) {
        row = index;
        break;
      }
    }
    if (hypot(p.x - this.cancelCenter.x, p.y - this.cancelCenter.y) <= this.cancelR + 8) {
      this.editTarget = 0;
      this.editDrag = E_CANCEL;
      this.editDragOffset = new Pt(p.x - this.cancelCenter.x, p.y - this.cancelCenter.y);
    } else if (hypot(p.x - this.groupCenter.x, p.y - this.groupCenter.y) <= this.groupR + 8) {
      this.editTarget = 1;
      this.editDrag = E_GROUP;
      this.editDragOffset = new Pt(p.x - this.groupCenter.x, p.y - this.groupCenter.y);
    } else if (panel.cancelTab.contains(p)) {
      this.editTarget = 0;
    } else if (panel.groupTab.contains(p)) {
      this.editTarget = 1;
    } else if (row >= 0) {
      this.editDrag = E_SLIDER;
      this.editRow = row;
      this.applySlider(row, p.x);
    } else if (panel.save.contains(p)) {
      this.closeEditor(true);
      return;
    } else if (panel.reset.contains(p)) {
      this.layoutSpec = WhiteHudLayout.defaults();
      Haptics.impact();
    } else if (panel.cancel.contains(p)) {
      this.closeEditor(false);
      return;
    } else {
      return;
    }
    Haptics.selection();
    this.setNeedsDisplay();
  }

  private editMoved(p: Pt): void {
    if (this.held !== H_EDIT) {
      return;
    }
    const inset = this.insets;
    const h = this.h;
    if (this.editDrag === E_CANCEL || this.editDrag === E_GROUP) {
      const moving = this.editDrag === E_CANCEL;
      const r = moving ? this.cancelR : this.groupR;
      const other = moving ? this.groupCenter : this.cancelCenter;
      let x = p.x - this.editDragOffset.x;
      const y = p.y - this.editDragOffset.y;
      if (Math.abs(x - other.x) <= SNAP) {
        if (this.snapGuideX === null) {
          Haptics.selection();
        }
        x = other.x;
        this.snapGuideX = other.x;
      } else {
        this.snapGuideX = null;
      }
      x = clamp(x, inset.left + r + 6, this.playfieldRight - r - 8);
      const cy = clamp(y, inset.top + r + 40, h - inset.bottom - r - 6);
      if (moving) {
        this.layoutSpec.cancelX = x - inset.left;
        this.layoutSpec.cancelY = cy / Math.max(h, 1);
      } else {
        this.layoutSpec.groupX = x - inset.left;
        this.layoutSpec.groupY = cy / Math.max(h, 1);
      }
    } else if (this.editDrag === E_SLIDER) {
      this.applySlider(this.editRow, p.x);
    }
    this.computeLayout();
    this.setNeedsDisplay();
  }

  private editEnded(): void {
    this.held = H_NONE;
    this.editDrag = E_NONE;
    this.snapGuideX = null;
    this.setNeedsDisplay();
  }

  private applySlider(row: number, x: number): void {
    const track = this.panel.tracks[row];
    const t = clamp((x - track.minX) / Math.max(track.w, 1), 0, 1);
    if (row === 0) {
      const value = Math.round(WhiteHudLayout.minD + t * (WhiteHudLayout.maxD - WhiteHudLayout.minD));
      if (this.editTarget === 0) {
        this.layoutSpec.cancelD = value;
      } else {
        this.layoutSpec.groupD = value;
      }
    } else if (row === 1) {
      this.layoutSpec.ring = Math.round(WhiteHudLayout.minRing + t * (WhiteHudLayout.maxRing - WhiteHudLayout.minRing));
    } else {
      const value = Math.round((WhiteHudLayout.minIdle + t * (WhiteHudLayout.maxIdle - WhiteHudLayout.minIdle)) * 100) / 100;
      if (this.editTarget === 0) {
        this.layoutSpec.cancelIdle = value;
      } else {
        this.layoutSpec.groupIdle = value;
      }
    }
  }

  // ---- Animation (iOS's display link) ----

  /** Runs the frame timer while anything eases, waits or charges. */
  private needAnimation(): void {
    if (this.hidden) {
      return;
    }
    if (!this.linkLive) {
      this.linkLive = true;
      this.lastTick = 0;
    }
    if (this.linkTimer < 0) {
      this.linkTimer = setInterval(() => this.tick(), 16);
    }
  }

  private pauseLink(): void {
    if (this.linkTimer >= 0) {
      clearInterval(this.linkTimer);
      this.linkTimer = -1;
    }
  }

  private stopLink(): void {
    this.pauseLink();
    this.linkLive = false;
  }

  private tick(): void {
    const now = nowSeconds();
    const dt = this.lastTick > 0 ? Math.min(0.05, now - this.lastTick) : 0.016;
    this.lastTick = now;
    let busy = false;
    let dirty = false;

    if (this.zoomOpen && this.held !== H_ZOOM_TRACK && !this.editing) {
      if (now - this.zoomTouchedAt >= ZOOM_COLLAPSE) {
        this.zoomOpen = false;
        dirty = true;
      } else {
        busy = true;
      }
    }
    // A team held long enough with units selected: they join it.
    if (this.held === H_FAN && this.fanHover >= 0 && this.fanHover < this.fanItems.length && !this.fanDisband &&
      !this.fanJoin && this.ownUnits().length > 0) {
      const item = this.fanItems[this.fanHover];
      if (!item.add && this.teamSize(item.slot) > 0) {
        if (now - this.fanHoverSince >= JOIN_HOLD) {
          this.fanJoin = true;
          Haptics.impact();
        } else {
          busy = true;
        }
        dirty = true;
      }
    }
    if (this.restTouch >= 0) {
      const rested = now - this.restStart;
      if (rested < LONG_PRESS + 0.05) {
        busy = true;
        if (rested >= HOLD_FEEDBACK) {
          dirty = true;
        }
      } else {
        this.restTouch = -1;
        dirty = true;
      }
    }

    const ease = (value: number, target: number, rate: number): number => {
      if (value === target) {
        return value;
      }
      dirty = true;
      busy = true;
      return step(value, target, dt * rate);
    };
    this.fanAnim = ease(this.fanAnim, !this.editing && this.held === H_FAN ? 1 : 0, 13);
    this.zoomAnim = ease(this.zoomAnim, !this.editing && this.zoomOpen ? 1 : 0, 11);
    this.wheelAnim = ease(this.wheelAnim, this.wheelTouch >= 0 ? 1 : 0, 13);
    this.ordersAnim = ease(this.ordersAnim,
      !this.editing && this.orderKeys.length > 0 && !this.aiming() && this.held !== H_FAN ? 1 : 0, 10);
    if (dirty) {
      this.draw();
    }
    if (!busy) {
      this.pauseLink();
    }
  }

  // ---- Drawing ----

  private setNeedsDisplay(): void {
    if (this.drawPending) {
      return;
    }
    this.drawPending = true;
    setTimeout(() => {
      this.drawPending = false;
      this.draw();
    }, 0);
  }

  private draw(): void {
    if (!this.canvasReady) {
      return;
    }
    const ctx = this.ctx;
    ctx.clearRect(0, 0, Math.max(this.w, 1), Math.max(this.h, 1));
    if (this.hidden || !this.visible()) {
      return;
    }
    this.computeLayout();
    ctx.save();
    ctx.beginPath();
    ctx.rect(0, 0, this.playfieldRight, this.h);
    ctx.clip();
    if (this.editing) {
      this.drawRoundKeys();
      this.drawEditor();
    } else {
      this.drawHoldRing();
      this.drawZoom();
      this.drawInfo();
      if (!this.watching()) {
        this.drawRoundKeys();
        this.drawOrders();
        this.drawConfirm();
        this.drawChips();
        this.drawFan();
        this.drawWheel();
      }
    }
    ctx.restore();
  }

  private pressed(target: string): boolean {
    return this.held === H_TAP && this.heldTarget === target && this.heldInside;
  }

  private drawHoldRing(): void {
    if (this.restTouch < 0 || this.wheelTouch >= 0) {
      return;
    }
    const rested = nowSeconds() - this.restStart;
    if (rested < HOLD_FEEDBACK) {
      return;
    }
    const p = Math.min(1, (rested - HOLD_FEEDBACK) / (LONG_PRESS - HOLD_FEEDBACK));
    Glass.progressArc(this.ctx, this.restPoint, 18, -90, 360 * p, 1.8, 0.9);
  }

  private drawZoom(): void {
    const ctx = this.ctx;
    const share = this.dragZoom !== null ? this.dragZoom : this.zoomShare();
    const chip = this.chipRect;
    if (this.zoomAnim <= 0.02) {
      Glass.frame(ctx, chip, 0.04, 0.34, 0.95);
      Glass.text(ctx, shareLabel(share) + " ›", new Pt(chip.midX, chip.midY), 10.5, 0.72, false, true);
      return;
    }
    const a = this.zoomAnim;
    const bar = this.barRect;
    const width = chip.w + (bar.w - chip.w) * a;
    const height = chip.h + (bar.h - chip.h) * a;
    Glass.frame(ctx, new Box(bar.minX, bar.minY, width, height), 0.10, 0.62, 1);
    if (a <= 0.55) {
      return;
    }
    const ca = (a - 0.55) / 0.45;
    const cy = this.trackRect.midY;
    const left = this.trackX(0.75);
    const right = this.trackX(1.25);
    const trackAlpha = this.replay() ? 0.4 : 1;
    Glass.line(ctx, new Pt(left, cy + 5), new Pt(right, cy + 5), 1.1, 0.38 * ca * trackAlpha, 0.3);
    let nearest = 0;
    ZOOM_LEVELS.forEach((level: number, index: number) => {
      if (Math.abs(level - share) < Math.abs(ZOOM_LEVELS[nearest] - share)) {
        nearest = index;
      }
    });
    ZOOM_LEVELS.forEach((level: number, index: number) => {
      const x = this.trackX(level);
      const active = index === nearest;
      Glass.line(ctx, new Pt(x, cy + 2), new Pt(x, cy + 8), active ? 1.5 : 1, (active ? 1 : 0.45) * ca * trackAlpha, 0.3);
      const label = shareLabel(level);
      Glass.text(ctx, label.substring(0, label.length - 1), new Pt(x, cy - 6), 9,
        (active ? 1 : 0.55) * ca * trackAlpha, active, true);
    });
    const knob = this.trackX(share);
    const k = this.dragZoom !== null ? 3.8 : 3;
    Glass.frame(ctx, new Box(knob - k, cy + 5 - k, k * 2, k * 2), 0.9, 1, 1, 0, ca * trackAlpha);
    const alertOff = arrOrNull(this.state, "alert") === null;
    for (const key of this.barKeys) {
      const rect = key.rect;
      Glass.line(ctx, new Pt(rect.minX, rect.minY + 5), new Pt(rect.minX, rect.maxY - 5), 0.8, 0.30 * ca, 0);
      const down = this.pressed(barTarget(key.key));
      if (down) {
        Glass.frame(ctx, rect, 0.28, 0.95, 1, 0, ca);
      }
      const off = key.key === BAR_ALERT && alertOff;
      Glass.text(ctx, this.barLabel(key.key), new Pt(rect.midX, rect.midY), 11, (down ? 1 : off ? 0.35 : 0.86) * ca, down);
    }
  }

  private barLabel(key: string): string {
    if (key === BAR_BASE) {
      return WhiteText.base;
    }
    if (key === BAR_ALERT) {
      return WhiteText.alert;
    }
    if (key === BAR_CHAT) {
      return WhiteText.chat;
    }
    if (key === BAR_LAYOUT) {
      return WhiteText.layout;
    }
    return "‹";
  }

  private drawInfo(): void {
    const info: ESObject | null = obj(this.state, "info");
    const rect = this.infoRect;
    if (rect === null || info === null) {
      return;
    }
    const ctx = this.ctx;
    const down = this.pressed(T_INFO);
    Glass.frame(ctx, rect, down ? 0.2 : 0.08, 0.7, 1);
    const lines = this.infoLines(info);
    const textX = rect.minX + (rect.w - 26) / 2;
    Glass.text(ctx, lines[0], new Pt(textX, rect.minY + 13), 12, 0.95, true);
    Glass.text(ctx, lines[1], new Pt(textX, rect.minY + 29), 11, 0.8);
    Glass.iconX(ctx, new Pt(rect.maxX - 14, rect.midY), 4.5, 1.3, 0.85);
  }

  private drawRoundKeys(): void {
    const ctx = this.ctx;
    const spec = this.layoutSpec;
    const defaults = WhiteHudLayout.defaults();
    // Cancel fades to 14% while the team ring is open.
    const cancelOverall = this.editing ? 1 : 1 - 0.86 * this.fanAnim;
    const cDown = (!this.editing && this.pressed(T_CANCEL)) || (this.editing && this.editTarget === 0);
    const cScale = spec.cancelIdle / defaults.cancelIdle;
    Glass.circleButton(ctx, this.cancelCenter, this.cancelR,
      cDown ? (this.editing ? 0.2 : 0.28) : clamp(0.03 * cScale, 0.01, 0.14),
      cDown ? 0.98 : spec.cancelIdle, cDown ? 1.5 : 1.2,
      cDown ? 0.36 : clamp(0.11 * cScale, 0.05, 0.3), 5,
      cDown ? 0.95 : clamp(0.45 * cScale, 0.18, 0.85), 2, 5, cancelOverall);
    Glass.iconX(ctx, this.cancelCenter, clamp(spec.cancelD * 0.135, 6.5, 14), cDown ? 2 : 1.55,
      (cDown ? 1 : clamp(0.62 * cScale, 0.28, 0.95)) * cancelOverall);

    const gDown = this.held === H_FAN || (this.editing && this.editTarget === 1);
    const gScale = spec.groupIdle / defaults.groupIdle;
    Glass.circleButton(ctx, this.groupCenter, this.groupR,
      gDown ? 0.24 : clamp(0.03 * gScale, 0.01, 0.14),
      gDown ? 0.96 : spec.groupIdle, gDown ? 1.5 : 1.2,
      gDown ? 0.34 : clamp(0.11 * gScale, 0.05, 0.3), 4.5,
      gDown ? 0.95 : clamp(0.45 * gScale, 0.18, 0.85), 2, 4.5, 1);
    const ratio = spec.groupD / defaults.groupD;
    const sub = WhiteText.squadSub;
    const mainY = this.groupCenter.y - (sub.length === 0 ? 0 : 4 * ratio);
    Glass.text(ctx, WhiteText.squad, new Pt(this.groupCenter.x, mainY), clamp(15 * ratio, 11, 22),
      gDown ? 1 : clamp(0.62 * gScale, 0.28, 0.95), gDown, sub.length === 0);
    if (sub.length > 0) {
      Glass.text(ctx, sub, new Pt(this.groupCenter.x, this.groupCenter.y + 10 * ratio), clamp(8 * ratio, 6.8, 11.5),
        gDown ? 0.82 : clamp(0.42 * gScale, 0.18, 0.78), false, true);
    }
    // A dot per team along the bottom inner arc.
    if (this.editing || this.held === H_FAN) {
      return;
    }
    let teams = 0;
    for (let slot = 1; slot <= Math.max(this.teamCount(), 1); slot++) {
      if (this.teamSize(slot) > 0) {
        teams++;
      }
    }
    if (teams <= 0) {
      return;
    }
    const dots = Math.min(5, teams);
    const start = 90 - (dots - 1) * 6;
    for (let index = 0; index < dots; index++) {
      const angle = Glass.rad(start + index * 12);
      Glass.dot(ctx, new Pt(this.groupCenter.x + Math.cos(angle) * (this.groupR - 7),
        this.groupCenter.y + Math.sin(angle) * (this.groupR - 7)), 1.3, 0.72);
    }
  }

  private orderLabel(key: string): string {
    if (key === ORDER_DEPLOY) {
      return WhiteText.deploy;
    }
    return key === ORDER_STOP ? WhiteText.stop : WhiteText.scatter;
  }

  private drawOrders(): void {
    if (this.ordersAnim <= 0.02) {
      return;
    }
    const ctx = this.ctx;
    for (const key of this.orderKeys) {
      const rect = key.rect;
      const down = this.pressed(orderTarget(key.key));
      Glass.frame(ctx, rect, down ? 0.14 : 0, down ? 1 : 0.9, 1.35, 4, this.ordersAnim);
      Glass.text(ctx, this.orderLabel(key.key), new Pt(rect.midX, rect.midY), 11.5,
        (down ? 1 : 0.94) * this.ordersAnim, down);
    }
  }

  private drawConfirm(): void {
    const rect = this.confirmRect;
    if (rect === null) {
      return;
    }
    const down = this.pressed(T_CONFIRM);
    Glass.frame(this.ctx, rect, down ? 0.14 : 0, 1, 1.4, 4);
    Glass.iconCheck(this.ctx, new Pt(rect.midX, rect.midY), 6.5, 1.8, 1);
  }

  private drawChips(): void {
    const ctx = this.ctx;
    const types: ESObject[] = this.ownUnits();
    for (let index = 0; index < this.filterRects.length; index++) {
      const rect = this.filterRects[index];
      const id = this.filterIds[index];
      const down = this.pressed(chipTarget(index));
      Glass.frame(ctx, rect, down ? 0.22 : 0.05, down ? 0.96 : 0.48, 1);
      const found: ESObject | undefined = types.find((item: ESObject) => str(item, "id") === id);
      const item: ESObject = found !== undefined ? found : null;
      const picture = this.picture(id);
      if (picture !== null) {
        const inner = rect.inset(3, 3);
        try {
          ctx.drawImage(picture, inner.x, inner.y, inner.w, inner.h);
        } catch (error) {
          // A released picture: drawn again once fetched.
        }
      } else {
        const name = str(item, "name", id);
        Glass.text(ctx, name.substring(0, 3), new Pt(rect.midX, rect.midY - 2), 9, 0.9);
      }
      Glass.text(ctx, `×${int(item, "count", 1)}`, new Pt(rect.maxX - 10, rect.maxY - 7), 8.5, 0.96, true, true);
    }
  }

  private drawFan(): void {
    if (this.fanAnim <= 0.02) {
      return;
    }
    if (this.fanItems.length === 0) {
      this.rebuildFan();
    }
    const ctx = this.ctx;
    const a = this.fanAnim;
    const scale = 0.76 + 0.24 * a;
    const rIn = this.fanInner() * scale;
    const rOut = this.fanOuter() * scale;
    const rMid = (rIn + rOut) / 2;
    const disIn = rOut + 5 * scale;
    const disOut = rOut + 28 * scale;
    const gap = 5;
    const units = this.ownUnits().length > 0;
    const c0 = this.groupCenter;
    let hovered = -1;
    for (let index = 0; index < this.fanItems.length; index++) {
      const item = this.fanItems[index];
      const populated = !item.add && this.teamSize(item.slot) > 0;
      const over = index === this.fanHover;
      const start = item.center - item.step / 2 + gap / 2;
      const sweep = Math.max(8, item.step - gap);
      if (over && populated) {
        hovered = index;
      }
      Glass.sector(ctx, c0, rIn, rOut, start, sweep, over, !populated && !units, a);
      if (over && populated && units && !this.fanDisband && !this.fanJoin) {
        const charge = nowSeconds() - this.fanHoverSince;
        if (charge > 0.07) {
          const p = Math.min(1, (charge - 0.07) / (JOIN_HOLD - 0.07));
          Glass.progressArc(ctx, c0, rOut - 2, start + 1.5, Math.max(1, (sweep - 3) * p), 2.2, a);
        }
      }
      const mid = Glass.rad(item.center);
      const c = new Pt(c0.x + Math.cos(mid) * rMid, c0.y + Math.sin(mid) * rMid);
      if (over && this.fanJoin) {
        Glass.text(ctx, WhiteText.join, new Pt(c.x, c.y - 5), 9.5, a, true);
        Glass.text(ctx, item.label, new Pt(c.x, c.y + 6.5), 9.5, a, true, true);
      } else if (populated) {
        Glass.text(ctx, item.label, new Pt(c.x, c.y - 5), 11.5, (over ? 1 : 0.86) * a, over, true);
        Glass.text(ctx, `×${this.teamSize(item.slot)}`, new Pt(c.x, c.y + 7), 8, (over ? 0.92 : 0.62) * a, false, true);
      } else if (item.add) {
        Glass.text(ctx, "+", c, 16, (units ? (over ? 1 : 0.88) : 0.48) * a, over, true);
      } else {
        Glass.text(ctx, item.label, c, 11.5, (units ? (over ? 1 : 0.72) : 0.46) * a, over, true);
      }
    }
    if (hovered >= 0) {
      const item = this.fanItems[hovered];
      const sweep = Math.max(item.step - gap, 44);
      Glass.disbandSector(ctx, c0, disIn, disOut, item.center - sweep / 2, sweep, this.fanDisband, a);
      const mid = Glass.rad(item.center);
      const r = (disIn + disOut) / 2;
      Glass.text(ctx, WhiteText.disband, new Pt(c0.x + Math.cos(mid) * r, c0.y + Math.sin(mid) * r), 10,
        (this.fanDisband ? 1 : 0.88) * a, this.fanDisband, false,
        this.fanDisband ? Glass.WHITE : new Rgb(0xFF, 0xE0, 0xE4));
    }
    // A thin line from the key towards the finger.
    const vx = this.fanFinger.x - c0.x;
    const vy = this.fanFinger.y - c0.y;
    const length = hypot(vx, vy);
    const reach = disOut + 4;
    const end = length > reach && length > 1 ? new Pt(c0.x + vx * reach / length, c0.y + vy * reach / length)
      : this.fanFinger;
    const path = new Path2D();
    path.moveTo(c0.x, c0.y);
    path.lineTo(end.x, end.y);
    Glass.plainStroke(ctx, path, 1, this.fanDisband ? new Rgb(0xFF, 0x9A, 0xA4).css(0.85 * a) : Glass.white(0.5 * a));
  }

  private drawWheel(): void {
    if (this.wheelAnim <= 0.02) {
      return;
    }
    const ctx = this.ctx;
    const a = this.wheelAnim;
    const scale = 0.78 + 0.22 * a;
    const rIn = 26 * scale;
    const rOut = 78 * scale;
    const hub = 18 * scale;
    const rMid = (rIn + rOut) / 2;
    const building = this.wheelBuilding;
    const labels: string[] = building
      ? [WhiteText.repairShort, WhiteText.primaryShort, WhiteText.sellShort, WhiteText.deselectShort]
      : [WhiteText.attackMove, WhiteText.forceFire, WhiteText.forceMove, WhiteText.guardOrder];
    const owned: ESObject | null = this.ownBuilding();
    const factory = owned !== null && bool(owned, "factory");
    const mids: number[] = [-90, 0, 90, 180];
    const wc = this.wheelCenter;
    for (let index = 0; index < 4; index++) {
      const active = this.wheelSector === index;
      const off = building && index === 1 && !factory;
      Glass.sector(ctx, wc, rIn, rOut, mids[index] - 42.5, 85, active && !off, off, a);
      const mid = Glass.rad(mids[index]);
      const c = new Pt(wc.x + Math.cos(mid) * rMid, wc.y + Math.sin(mid) * rMid);
      const alpha = (active ? 1 : 0.82) * a * (off ? 0.45 : 1);
      const iconAt = new Pt(c.x, c.y - 8);
      if (!building) {
        if (index === 0) {
          Glass.iconAttackMove(ctx, iconAt, 5.2, alpha);
        } else if (index === 1) {
          Glass.iconForceFire(ctx, iconAt, 5.2, alpha);
        } else if (index === 2) {
          Glass.iconForceMove(ctx, iconAt, 5.2, alpha);
        } else {
          Glass.iconGuard(ctx, iconAt, 5.2, alpha);
        }
      } else {
        if (index === 0) {
          Glass.iconRepair(ctx, iconAt, 5, alpha);
        } else if (index === 1) {
          Glass.iconPrimary(ctx, iconAt, 5.2, alpha);
        } else if (index === 2) {
          Glass.iconSell(ctx, iconAt, 5.2, alpha);
        } else {
          Glass.iconX(ctx, iconAt, 4.5, 1.35, alpha);
        }
      }
      Glass.text(ctx, labels[index], new Pt(c.x, c.y + 9), 10, alpha, active);
    }
    const cancelling = this.wheelSector < 0;
    Glass.circleButton(ctx, wc, hub, cancelling ? 0.22 : 0.04, cancelling ? 0.96 : 0.6, cancelling ? 1.3 : 1, 0, 0,
      0, 0, 0, a);
    Glass.iconX(ctx, wc, 4.8, 1.4, (cancelling ? 1 : 0.72) * a);
    const dx = this.wheelFinger.x - wc.x;
    const dy = this.wheelFinger.y - wc.y;
    const length = hypot(dx, dy);
    const reach = rOut + 4;
    const end = length > reach && length > 1 ? new Pt(wc.x + dx * reach / length, wc.y + dy * reach / length)
      : this.wheelFinger;
    const path = new Path2D();
    path.moveTo(wc.x, wc.y);
    path.lineTo(end.x, end.y);
    Glass.plainStroke(ctx, path, 1, Glass.white(0.55 * a));
  }

  private drawEditor(): void {
    const ctx = this.ctx;
    const spec = this.layoutSpec;
    const h = this.h;
    const inset = this.insets;
    const panel = this.panel;
    if (this.editTarget === 1 || (this.held === H_EDIT && this.editDrag === E_SLIDER && this.editRow === 1)) {
      const radii: number[] = [this.fanInner(), this.fanOuter()];
      for (const r of radii) {
        const ring = new Path2D();
        ring.arc(this.groupCenter.x, this.groupCenter.y, r, 0, Math.PI * 2);
        Glass.plainStroke(ctx, ring, 1, Glass.white(0.42));
      }
    }
    const center = this.editTarget === 0 ? this.cancelCenter : this.groupCenter;
    const radius = (this.editTarget === 0 ? this.cancelR : this.groupR) + 7;
    const halo = new Path2D();
    halo.arc(center.x, center.y, radius, 0, Math.PI * 2);
    Glass.plainStroke(ctx, halo, 1.4, Glass.white(0.9), [5, 4]);
    const guideX = this.snapGuideX;
    if (guideX !== null) {
      const guide = new Path2D();
      guide.moveTo(guideX, inset.top + 12);
      guide.lineTo(guideX, h - inset.bottom - 12);
      Glass.plainStroke(ctx, guide, 1.2, new Rgb(0xC8, 0xF6, 0xFF).css(0xE0 / 255), [6, 4]);
      const tagX = guideX + 98 > this.playfieldRight ? guideX - 56 : guideX + 56;
      const tagY = clamp((this.cancelCenter.y + this.groupCenter.y) / 2, panel.frame.maxY + 16, h - inset.bottom - 24);
      const tag = new Box(tagX - 38, tagY - 11, 76, 22);
      Glass.frame(ctx, tag, 0.18, 0.92, 1);
      Glass.text(ctx, WhiteText.aligned, new Pt(tag.midX, tag.midY), 9, 1, true, false, new Rgb(0xC8, 0xF6, 0xFF));
    }

    Glass.frame(ctx, panel.frame, 0.14, 0.78, 1.15, 5);
    const tabs: PanelKey[] = [
      new PanelKey(panel.cancelTab, WhiteText.editCancelKey, this.editTarget === 0),
      new PanelKey(panel.groupTab, WhiteText.editSquadKey, this.editTarget === 1),
    ];
    for (const tab of tabs) {
      Glass.frame(ctx, tab.rect, tab.on ? 0.28 : 0.04, tab.on ? 1 : 0.44, 1.1);
      Glass.text(ctx, tab.label, new Pt(tab.rect.midX, tab.rect.midY), 10.5, tab.on ? 1 : 0.72, tab.on);
    }
    const diameter = this.editTarget === 0 ? spec.cancelD : spec.groupD;
    const idle = this.editTarget === 0 ? spec.cancelIdle : spec.groupIdle;
    const rows: EditorRow[] = [
      new EditorRow(WhiteText.editSize, (diameter - WhiteHudLayout.minD) / (WhiteHudLayout.maxD - WhiteHudLayout.minD),
        `${Math.trunc(diameter)}pt`),
      new EditorRow(WhiteText.editRing,
        (spec.ring - WhiteHudLayout.minRing) / (WhiteHudLayout.maxRing - WhiteHudLayout.minRing),
        `${Math.trunc(spec.ring)}pt`),
      new EditorRow(WhiteText.editIdle,
        (idle - WhiteHudLayout.minIdle) / (WhiteHudLayout.maxIdle - WhiteHudLayout.minIdle),
        `${Math.round(idle * 100)}%`),
    ];
    rows.forEach((row: EditorRow, index: number) => {
      const track = panel.tracks[index];
      const cy = track.midY;
      const dragging = this.held === H_EDIT && this.editDrag === E_SLIDER && this.editRow === index;
      Glass.text(ctx, row.label, new Pt(panel.frame.minX + 40, cy), 10, 0.88);
      Glass.line(ctx, new Pt(track.minX, cy), new Pt(track.maxX, cy), 1.6, 0.32, 0.3);
      const kx = track.minX + track.w * clamp(row.share, 0, 1);
      Glass.line(ctx, new Pt(track.minX, cy), new Pt(kx, cy), 2, dragging ? 1 : 0.82, 0.3);
      const k = dragging ? 6 : 4.8;
      Glass.frame(ctx, new Box(kx - k, cy - k, k * 2, k * 2), dragging ? 0.95 : 0.8, 1, 1.1);
      Glass.text(ctx, row.value, new Pt(panel.frame.maxX - 26, cy), 9.5, 0.96, dragging, true);
    });
    const buttons: PanelKey[] = [
      new PanelKey(panel.save, WhiteText.save, true),
      new PanelKey(panel.reset, WhiteText.reset, false),
      new PanelKey(panel.cancel, WhiteText.cancel, false),
    ];
    for (const button of buttons) {
      const strong = button.on;
      Glass.frame(ctx, button.rect, strong ? 0.24 : 0.08, strong ? 0.96 : 0.68, strong ? 1.15 : 1);
      Glass.text(ctx, button.label, new Pt(button.rect.midX, button.rect.midY), 11, strong ? 1 : 0.9, strong);
    }
  }

  // ---- Reports to the engine ----

  /** The safe rect, so the superweapon timer lines end at its bottom right. */
  private reportSafeArea(): void {
    const width = this.w;
    const height = this.h;
    if (!this.visible() || width <= 0 || height <= 0) {
      return;
    }
    const left = this.insets.left;
    const top = this.insets.top;
    const right = width - this.insets.right;
    const floor = height - this.insets.bottom;
    if (right <= left || floor <= top) {
      return;
    }
    const key = `${left},${top},${right},${floor},${width},${height}`;
    if (key === this.lastSafeWire) {
      return;
    }
    this.lastSafeWire = key;
    this.command("safe", {
      "x": left / width,
      "y": top / height,
      "w": (right - left) / width,
      "h": (floor - top) / height,
    });
  }

  private command(name: string, params: Record<string, Object> = {}): void {
    if (!this.visible()) {
      return;
    }
    HudNative.command(wire(name, params));
  }

  // ---- Pictures ----

  private picture(id: string): image.PixelMap | null {
    if (this.bitmaps.has(id)) {
      return this.bitmaps.get(id) ?? null;
    }
    const map = HudNative.picture(id);
    if (map === undefined) {
      this.waitingPictures.add(id);
      return null;
    }
    this.waitingPictures.delete(id);
    this.bitmaps.set(id, map);
    return map;
  }

  // ---- Chat ----

  private openChat(): void {
    if (this.chatOpen) {
      return;
    }
    this.chatOpen = true;
    this.chatDialog.open();
  }

  private closeChat(): void {
    if (this.chatOpen) {
      this.chatOpen = false;
      this.chatDialog.close();
    }
  }

  private sendChat(text: string): void {
    const line = text.trim();
    if (line.length > 0) {
      this.command("chat", { "text": line });
    }
  }

  private resetMatch(): void {
    this.resetGestures();
    if (this.editing) {
      this.closeEditor(false);
    }
    this.zoomOpen = false;
    this.lastTeamSlot = -1;
    this.lastSafeWire = "";
    this.bitmaps.forEach((map: image.PixelMap | null) => {
      map?.release();
    });
    this.bitmaps.clear();
    this.waitingPictures.clear();
    this.closeChat();
  }

  build() {
    Stack() {
      Canvas(this.ctx)
        .width("100%")
        .height("100%")
        .hitTestBehavior(HitTestMode.None)
        .onReady(() => {
          this.canvasReady = true;
          this.draw();
        })
    }
    .width("100%")
    .height("100%")
    // Battlefield fingers reach the game below and are still seen here; a
    // finger on a key is the overlay's alone (`intercept`).
    .hitTestBehavior(HitTestMode.Transparent)
    .onTouchIntercept((event: TouchEvent) => this.intercept(event))
    .onTouch((event: TouchEvent) => this.onTouchEvent(event))
    .onAreaChange((_old: Area, area: Area) => {
      this.w = Number(area.width);
      this.h = Number(area.height);
      this.readInsets();
      this.reportSafeArea();
      this.setNeedsDisplay();
    })
  }
}
