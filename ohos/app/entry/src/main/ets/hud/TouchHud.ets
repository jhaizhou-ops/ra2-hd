// The tablet window layer over the match: a port of the iOS app's
// ios/hud/TouchHud.swift (Android's TouchHud.kt plays the same way) to
// ArkUI, speaking the same `touch_hud` protocol (src/touch_hud.rs,
// src/app/mobile_hud.rs). The engine still owns selection, orders, the
// original sidebar, the radar and the camera. The battlefield keeps every
// touch the controls do not take: one finger taps and draws the select box,
// a long press adds to the selection or shows a card, two fingers pan, pinch
// and, with a tap, cancel; while a building or a superweapon is aimed, one
// finger dragged anywhere moves the target (the engine's own aim drag).
//
// The original sidebar floats down the right edge, translucent, drawn by the
// engine. Down the left edge, under Base, the team keys 1 to 5 stay. Along
// the bottom, only while something of the player's is selected, a bar holds
// what it can do: units' types and orders, a factory's cameos and prices, a
// building's repair and sell. Every key is small and translucent, without a
// frame.
import { image } from "@kit.ImageKit";
import { window } from "@kit.ArkUI";
import { HudNative } from "./HudNative";
import { HudRoute } from "./HudRoute";
import {
  AimAnchor,
  aimRect,
  arrayDouble,
  arrayInt,
  HudPalette,
  HudRect,
  HudText,
  hudBuzz,
  jsonArray,
  jsonBool,
  jsonDouble,
  jsonInt,
  jsonIsNull,
  jsonObject,
  jsonObjects,
  jsonString,
} from "./HudSupport";
import { HUD_PANEL_FILL, HUD_RADIUS, HudCameoCell, HudCameoData, HudGlyph, HudKey } from "./HudViews";

const GAP = 4;
const MARGIN = 6;
/** A second tap on a team key within this many ms moves the camera there. */
const TEAM_DOUBLE_TAP_MS = 350;

/** The team key tapped last and when. */
class TeamTap {
  team: number;
  at: number;

  constructor(team: number, at: number) {
    this.team = team;
    this.at = at;
  }
}

function wire(name: string, params: Record<string, Object>): string {
  const json: Record<string, Object> = { "c": name };
  Object.keys(params).forEach((key: string) => {
    json[key] = params[key];
  });
  return JSON.stringify(json);
}

function sameNumbers(a: number[], b: number[]): boolean {
  return a.length === b.length && a.every((value: number, i: number) => value === b[i]);
}

function sameStrings(a: string[], b: string[]): boolean {
  return a.length === b.length && a.every((value: string, i: number) => value === b[i]);
}

function sameFlags(a: boolean[], b: boolean[]): boolean {
  return a.length === b.length && a.every((value: boolean, i: number) => value === b[i]);
}

/** The touch point a hit test or a touch event is about. */
function pointOf(event: TouchEvent): TouchObject | null {
  if (event.changedTouches !== undefined && event.changedTouches.length > 0) {
    return event.changedTouches[0];
  }
  return event.touches.length > 0 ? event.touches[0] : null;
}

@Component
export struct TouchHud {
  /** The page is on screen (onPageShow / onPageHide): the app is in front. */
  @Prop @Watch("foregroundChanged") pageShown: boolean = true;

  // Layout (vp): the overlay's size and the safe area's insets.
  @State w: number = 0;
  @State h: number = 0;
  @State insetL: number = 0;
  @State insetT: number = 0;
  @State insetR: number = 0;
  @State insetB: number = 0;
  // Measured control sizes.
  @State mapW: number = 0;
  @State mapH: number = 44;
  @State teamW: number = 44;
  @State teamH: number = 236;
  @State popupW: number = 0;
  @State popupH: number = 44;
  @State barW: number = 0;
  @State aimW: number = 0;
  @State aimH: number = 44;
  @State infoW: number = 0;
  @State infoH: number = 0;
  @State infoKeysRect: number[] = [];

  // Published state.
  @State shown: boolean = false;
  @State side: string = "allied";
  @State ink: string = HudPalette.forSide("allied").text;
  @State accent: string = HudPalette.forSide("allied").accent;
  @State warning: string = HudPalette.forSide("allied").warning;
  @State replay: boolean = false;
  @State observer: boolean = false;
  @State aiming: boolean = false;
  @State alert: boolean = false;
  @State column: number[] = [];
  @State aimAt: number[] = [];
  // The bottom bar.
  @State barShown: boolean = false;
  @State units: boolean = false;
  @State deployShown: boolean = false;
  @State buildingShown: boolean = false;
  @State primaryShown: boolean = false;
  @State forceFireActive: boolean = false;
  @State forceFireBadge: string = "";
  @State forceMoveActive: boolean = false;
  @State forceMoveBadge: string = "";
  @State waypointActive: boolean = false;
  @State cells: HudCameoData[] = [];
  // The team keys.
  /** The empty team keys are lit, waiting for the selection: the bar's Team key. */
  @State teamHint: boolean = false;
  @State teamBadges: string[] = ["", "", "", "", ""];
  @State teamLit: boolean[] = [false, false, false, false, false];
  /** The team whose Join and Disband keys are open; 0 for none. */
  @State poppedTeam: number = 0;
  @State joinUsable: boolean = false;
  @State disbandUsable: boolean = false;
  // The info card.
  @State infoShown: boolean = false;
  @State infoText: string = "";
  @State infoMine: boolean = false;
  // The chat line.
  @State chatOpen: boolean = false;
  @State chatLine: string = "";

  private state: ESObject = null;
  private lastWire: string = "";
  private playing: boolean = false;
  private foreground: boolean = false;
  private timer: number = -1;
  private bitmaps: Map<string, image.PixelMap | null> = new Map();
  private waitingPictures: Set<string> = new Set();
  private lastSafeWire: string = "";
  /** The team key tapped last: a second tap soon after jumps there. */
  private lastTeamTap: TeamTap | null = null;
  private barScroller: Scroller = new Scroller();
  private win: window.Window | null = null;
  // Which fingers the battlefield and the overlay hold (iOS's TouchTracker).
  private battlefield: Set<number> = new Set();
  private overlayFingers: Set<number> = new Set();
  /** Where the touch being hit-tested now goes: the overlay (true) or the battlefield. */
  private routeOverlay: boolean = false;
  private avoidAreaChanged: (options: window.AvoidAreaOptions) => void = (options: window.AvoidAreaOptions): void => {
    this.readInsets();
  };

  // ---- Life cycle -----------------------------------------------------------

  private routeHandle: ((event: TouchEvent) => HitTestMode) | null = null;

  aboutToAppear(): void {
    this.routeHandle = (event: TouchEvent): HitTestMode => this.route(event);
    HudRoute.current = this.routeHandle;
    try {
      this.win = window.findWindow(this.getUIContext().getWindowName());
      this.win.on("avoidAreaChange", this.avoidAreaChanged);
    } catch (error) {
      this.win = null;
    }
    this.readInsets();
    // Two fingers may pinch the battlefield's zoom under the tablet overlay.
    HudNative.setPinchAllowed(true);
    this.setForeground(this.pageShown);
  }

  aboutToDisappear(): void {
    if (HudRoute.current === this.routeHandle) {
      HudRoute.current = null;
    }
    this.setForeground(false);
    try {
      this.win?.off("avoidAreaChange", this.avoidAreaChanged);
    } catch (error) {
      // The window is gone already.
    }
    this.releasePictures();
  }

  foregroundChanged(): void {
    this.setForeground(this.pageShown);
  }

  setForeground(resumed: boolean): void {
    this.foreground = resumed;
    clearTimeout(this.timer);
    this.timer = -1;
    this.battlefield.clear();
    this.overlayFingers.clear();
    if (resumed) {
      this.lastWire = "";
      this.lastSafeWire = "";
      this.timer = setTimeout(() => this.poll(), 0);
    } else {
      this.shown = false;
      this.chatOpen = false;
    }
  }

  // ---- Polling --------------------------------------------------------------

  private poll(): void {
    if (!this.foreground) {
      return;
    }
    // The battlefield's long press took hold (iOS's `vera_ios_haptic`).
    if (HudNative.takeHaptic()) {
      hudBuzz();
    }
    const wireText = HudNative.state();
    if (wireText !== this.lastWire) {
      this.lastWire = wireText;
      try {
        this.state = wireText.length === 0 ? null : JSON.parse(wireText);
      } catch (error) {
        this.state = null;
      }
      const nowPlaying = jsonInt(this.state, "v") === 1 && jsonBool(this.state, "inGame");
      if (this.playing && !nowPlaying) {
        this.resetMatch();
      }
      this.playing = nowPlaying;
      this.render();
    } else if (this.shown && this.waitingPictures.size > 0) {
      this.render();
    }
    const delay = this.playing && !jsonIsNull(this.state, "aim") ? 33 : this.playing ? 100 : 250;
    this.timer = setTimeout(() => this.poll(), delay);
  }

  // ---- Touch routing --------------------------------------------------------

  /**
   * Only a touch that lands on a control or the bar belongs to the overlay;
   * the rest fall through to the battlefield. A second finger joins the
   * first one's target: over the battlefield it stays the battlefield's, and
   * while a control is held it is swallowed.
   */
  private route(event: TouchEvent): HitTestMode {
    const point = pointOf(event);
    let overlay = false;
    if (this.chatOpen) {
      overlay = true;
    } else if (!this.shown || point === null || this.battlefield.size > 0) {
      overlay = false;
    } else {
      const onPopup = this.poppedTeam > 0 && this.popupRect().contains(point.x, point.y);
      const onControl = this.controlRects().some((rect: HudRect) => rect.contains(point.x, point.y));
      // A touch anywhere else closes the team's Join and Disband keys.
      if (this.poppedTeam > 0 && !onPopup && this.overlayFingers.size === 0) {
        this.closeTeamPopup();
      }
      overlay = onControl || this.overlayFingers.size > 0;
    }
    this.routeOverlay = overlay;
    // The overlay's own: its node takes the touch and keeps it from the game
    // below, and a control under the finger takes it first. The battlefield's:
    // the node only watches it (TouchTracker) and lets it through.
    return overlay ? HitTestMode.Default : HitTestMode.Transparent;
  }

  /**
   * Which touches the battlefield and the overlay hold, without taking any:
   * every finger reaches the overlay's node, the battlefield's too.
   */
  private track(event: TouchEvent): void {
    const point = pointOf(event);
    if (point === null) {
      return;
    }
    if (event.type === TouchType.Down) {
      // Forget fingers no longer down (a release this node never saw).
      const live: Set<number> = new Set();
      event.touches.forEach((touch: TouchObject) => {
        live.add(touch.id);
      });
      Array.from(this.battlefield).forEach((id: number) => {
        if (!live.has(id) && id !== point.id) {
          this.battlefield.delete(id);
        }
      });
      Array.from(this.overlayFingers).forEach((id: number) => {
        if (!live.has(id) && id !== point.id) {
          this.overlayFingers.delete(id);
        }
      });
      // `route` just decided where this finger goes.
      if (this.routeOverlay) {
        this.overlayFingers.add(point.id);
      } else {
        this.battlefield.add(point.id);
      }
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.battlefield.delete(point.id);
      this.overlayFingers.delete(point.id);
    }
  }

  /** The controls' rectangles: a touch inside one is the overlay's. */
  private controlRects(): HudRect[] {
    const rects: HudRect[] = [new HudRect(this.start(), this.upper(), this.mapW, this.mapH)];
    if (!this.observer) {
      rects.push(this.teamRect());
    }
    if (this.poppedTeam > 0) {
      rects.push(this.popupRect());
    }
    if (this.barShown) {
      rects.push(new HudRect(this.barStart(), this.barTop(), this.barWidth(), this.barHeight()));
    }
    if (this.aiming && !this.observer) {
      const at = this.aimPosition();
      rects.push(new HudRect(at.x, at.y, this.aimW, this.aimH));
    }
    if (this.infoShown && this.infoKeysRect.length === 4) {
      rects.push(new HudRect(this.infoStart() + this.infoKeysRect[0], this.infoTop() + this.infoKeysRect[1],
        this.infoKeysRect[2], this.infoKeysRect[3]));
    }
    return rects;
  }

  // ---- Layout ---------------------------------------------------------------

  /** The safe area: the cutout, the rounded corners and the navigation indicator. */
  private readInsets(): void {
    let left = 0;
    let top = 0;
    let right = 0;
    let bottom = 0;
    try {
      const context = this.getUIContext();
      const win = this.win ?? window.findWindow(context.getWindowName());
      const types: window.AvoidAreaType[] = [
        window.AvoidAreaType.TYPE_SYSTEM,
        window.AvoidAreaType.TYPE_CUTOUT,
        window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR,
      ];
      types.forEach((type: window.AvoidAreaType) => {
        const area = win.getWindowAvoidArea(type);
        left = Math.max(left, context.px2vp(area.leftRect.width));
        top = Math.max(top, context.px2vp(area.topRect.height));
        right = Math.max(right, context.px2vp(area.rightRect.width));
        bottom = Math.max(bottom, context.px2vp(area.bottomRect.height));
      });
    } catch (error) {
      // No window yet: no insets.
    }
    this.insetL = left;
    this.insetT = top;
    this.insetR = right;
    this.insetB = bottom;
    this.reportSafeArea();
  }

  /** A tablet, not a phone: larger cameos. */
  private wideScreen(): boolean {
    return Math.min(this.w, this.h) >= 600;
  }

  private cameoW(): number {
    return this.wideScreen() ? 66 : 55;
  }

  private cameoH(): number {
    return this.wideScreen() ? 53 : 44;
  }

  private start(): number {
    return this.insetL + GAP;
  }

  private upper(): number {
    return this.insetT + GAP;
  }

  private floor(): number {
    return this.h - Math.max(this.insetB, GAP);
  }

  /** The original sidebar, in vp, while the engine draws it. */
  private columnRect(): HudRect | null {
    if (this.column.length < 4) {
      return null;
    }
    return new HudRect(this.column[0] * this.w, this.column[1] * this.h, this.column[2] * this.w,
      this.column[3] * this.h);
  }

  private right(): number {
    const column = this.columnRect();
    return (column !== null ? column.minX() : this.w - this.insetR) - GAP;
  }

  private teamRect(): HudRect {
    return new HudRect(this.start(), this.upper() + this.mapH + GAP, this.teamW, this.teamH);
  }

  private popupRect(): HudRect {
    const column = this.teamRect();
    const keyH = Math.max((this.teamH - 4 * GAP) / 5, 0);
    const keyMid = column.minY() + (this.poppedTeam - 1) * (keyH + GAP) + keyH / 2;
    return new HudRect(column.maxX() + GAP, keyMid - this.popupH / 2, this.popupW, this.popupH);
  }

  /** The bar's height: its cameos', or its keys' without them. */
  private barHeight(): number {
    return this.cells.length > 0 ? Math.max(this.cameoH(), 44) : 44;
  }

  /** The bar lies against the bottom, right of the team keys unless it lies below them. */
  private barTop(): number {
    return this.floor() - this.barHeight();
  }

  private barStart(): number {
    const team = this.teamRect();
    return this.barTop() < team.maxY() + GAP ? team.maxX() + GAP : this.start();
  }

  private barWidth(): number {
    return Math.min(this.barW, Math.max(this.right() - this.barStart(), 0));
  }

  private infoFloor(): number {
    return this.barShown ? this.barTop() - GAP : this.floor();
  }

  private infoTop(): number {
    return this.infoFloor() - this.infoH;
  }

  private infoStart(): number {
    const team = this.teamRect();
    return this.infoTop() < team.maxY() + GAP ? team.maxX() + GAP : this.start();
  }

  /**
   * The confirm/cancel row above the aimed target: the building's SHP or the
   * superweapon icon, moved aside from the controls and the sidebar; the
   * bottom centre only when the engine publishes no target rectangle.
   */
  private aimPosition(): HudRect {
    if (this.aimAt.length === 8) {
      const anchor = new AimAnchor(this.aimAt[0], this.aimAt[1], this.aimAt[2], this.aimAt[3], this.aimAt[4],
        this.aimAt[5], this.aimAt[6], this.aimAt[7]);
      return aimRect(anchor, this.w, this.h, this.aimW, this.aimH, this.insetL, this.insetR, this.upper(), MARGIN,
        this.aimObstacles());
    }
    const lower = this.h - this.floor();
    return new HudRect(Math.round((this.w - this.aimW) / 2), this.h - lower - 49 - this.aimH, this.aimW,
      this.aimH);
  }

  /** The controls the aim row must not cover, the sidebar included. */
  private aimObstacles(): HudRect[] {
    const obstacles: HudRect[] = [];
    const column = this.columnRect();
    if (column !== null) {
      obstacles.push(column);
    }
    const bounds = new HudRect(0, 0, this.w, this.h);
    const views: HudRect[] = [new HudRect(this.start(), this.upper(), this.mapW, this.mapH)];
    if (!this.observer) {
      views.push(this.teamRect());
    }
    views.forEach((view: HudRect) => {
      const rect = view.intersection(bounds);
      if (!rect.isEmpty()) {
        obstacles.push(rect);
      }
    });
    return obstacles;
  }

  // ---- Rendering ------------------------------------------------------------

  private render(): void {
    const state: ESObject = this.state;
    this.applyPalette(jsonString(state, "side", "allied"));
    const visible = this.foreground && this.playing && !jsonBool(state, "menu");
    this.shown = visible;
    if (!visible) {
      return;
    }
    const replay = jsonBool(state, "replay");
    const observer = jsonBool(state, "observer") || replay;
    const aiming = !jsonIsNull(state, "aim");
    this.replay = replay;
    this.observer = observer;
    this.aiming = aiming;
    this.alert = jsonArray(state, "alert") !== null;
    if (observer) {
      this.closeTeamPopup();
    }
    const column: ESObject[] | null = jsonArray(state, "column");
    const columnRect: number[] = column !== null && column.length >= 4
      ? [arrayDouble(column, 0), arrayDouble(column, 1), arrayDouble(column, 2), arrayDouble(column, 3)]
      : [];
    if (!sameNumbers(columnRect, this.column)) {
      this.column = columnRect;
    }
    const at: ESObject | null = aiming ? jsonObject(state, "aimAt") : null;
    const aimAt: number[] = at === null ? [] : [
      jsonDouble(at, "x"), jsonDouble(at, "y"), jsonDouble(at, "w"), jsonDouble(at, "h"),
      jsonDouble(at, "fieldX"), jsonDouble(at, "fieldY"), jsonDouble(at, "fieldW"), jsonDouble(at, "fieldH"),
    ];
    if (!sameNumbers(aimAt, this.aimAt)) {
      this.aimAt = aimAt;
    }
    this.renderBar(observer || aiming);
    this.renderTeams();
    this.renderInfo(aiming ? null : jsonObject(state, "info"));
    this.reportSafeArea();
  }

  /** The player's own selected units, by type. */
  private ownedUnits(): ESObject[] {
    return jsonObjects(this.state, "selection")
      .filter((selected: ESObject) => !jsonBool(selected, "building") && jsonBool(selected, "mine"));
  }

  /**
   * The bottom bar: the selection's types and orders, or a selected
   * building's cameos and keys, while something of the player's is selected.
   */
  private renderBar(hidden: boolean): void {
    const state: ESObject = this.state;
    const owned: ESObject[] = this.ownedUnits();
    const units = owned.length > 0;
    const building: ESObject | null = units ? null : jsonObject(state, "building");
    this.barShown = !hidden && (units || building !== null);
    if (!units) {
      this.teamHint = false;
    }
    if (!this.barShown) {
      return;
    }
    this.units = units;
    this.deployShown = owned.some((selected: ESObject) => jsonBool(selected, "deploy"));
    this.buildingShown = building !== null;
    this.primaryShown = building !== null && jsonBool(building, "factory");
    const lock = jsonString(state, "orderLock");
    this.forceFireActive = jsonBool(state, "forceFire");
    this.forceFireBadge = lock === "forceFire" ? "🔒" : "";
    this.forceMoveActive = jsonBool(state, "forceMove");
    this.forceMoveBadge = lock === "forceMove" ? "🔒" : "";
    this.waypointActive = jsonBool(state, "planning");

    let data: HudCameoData[] = [];
    if (units) {
      data = owned.map((selected: ESObject) => {
        const id = jsonString(selected, "id");
        const cameo = new HudCameoData("unit:" + id);
        cameo.title = jsonString(selected, "name", id);
        cameo.picture = id;
        cameo.pixels = this.picture(id);
        cameo.count = jsonInt(selected, "count");
        cameo.tap = wire("selectType", { "id": id });
        cameo.hold = wire("selectAllType", { "id": id });
        return cameo;
      });
    } else if (building !== null) {
      const makes: string[] = [];
      const list: ESObject[] | null = jsonArray(building, "makes");
      if (list !== null) {
        list.forEach((kind: ESObject) => {
          if (typeof kind === "string") {
            makes.push(kind as string);
          }
        });
      }
      data = jsonObjects(state, "items")
        .filter((item: ESObject) => makes.indexOf(jsonString(item, "kind")) >= 0)
        .map((item: ESObject) => this.buildCameo(item));
    }
    const same = data.length === this.cells.length &&
      data.every((cameo: HudCameoData, i: number) => cameo.key === this.cells[i].key);
    if (same) {
      data.forEach((cameo: HudCameoData, i: number) => this.cells[i].assign(cameo));
    } else {
      this.cells = data;
      if (!units) {
        this.barScroller.scrollTo({ xOffset: 0, yOffset: 0 });
      }
    }
  }

  /** A factory's cameo: its clock wipe, and its price until it is ready. */
  private buildCameo(item: ESObject): HudCameoData {
    const id = jsonString(item, "id");
    const count = jsonInt(item, "queued");
    const busy = jsonBool(item, "building");
    const hold = jsonBool(item, "hold");
    const ready = jsonBool(item, "ready");
    const cameo = new HudCameoData("item:" + id);
    cameo.title = jsonString(item, "name", id);
    cameo.picture = id;
    cameo.pixels = this.picture(id);
    cameo.enabled = jsonBool(item, "enabled") || ready || busy || hold || count > 0;
    cameo.progress = busy || hold ? jsonDouble(item, "progress") : -1;
    cameo.status = ready ? HudText.ready : hold ? HudText.held : HudText.price(jsonInt(item, "cost"));
    cameo.count = count;
    cameo.lit = ready;
    cameo.tap = wire("cameo", { "id": id });
    cameo.hold = wire("cameo", { "id": id, "right": true });
    return cameo;
  }

  /**
   * The team keys' counts; while the bar's Team key is on, the empty ones
   * are lit, waiting for the selection.
   */
  private renderTeams(): void {
    const badges: string[] = [];
    const lit: boolean[] = [];
    for (let team = 1; team <= 5; team++) {
      const size = this.teamSize(team);
      badges.push(size > 0 ? String(size) : "");
      lit.push(this.teamHint && size === 0);
    }
    if (!sameStrings(badges, this.teamBadges)) {
      this.teamBadges = badges;
    }
    if (!sameFlags(lit, this.teamLit)) {
      this.teamLit = lit;
    }
    this.joinUsable = this.hasSelection();
    this.disbandUsable = this.poppedTeam > 0 && this.teamSize(this.poppedTeam) > 0;
  }

  private teamSize(team: number): number {
    const groups: ESObject[] | null = jsonArray(this.state, "groups");
    return groups === null ? 0 : arrayInt(groups, team - 1);
  }

  private hasSelection(): boolean {
    return this.ownedUnits().length > 0;
  }

  /**
   * A tap selects the team, or makes the selection the team when it is
   * empty; a second tap soon after selects it and moves the camera there.
   */
  private tapTeam(team: number): void {
    const now = Date.now();
    const last = this.lastTeamTap;
    if (last !== null && last.team === team && now - last.at < TEAM_DOUBLE_TAP_MS) {
      this.lastTeamTap = null;
      this.command("group", { "n": team, "center": true });
      this.render();
      return;
    }
    this.lastTeamTap = new TeamTap(team, now);
    if (this.teamSize(team) === 0) {
      if (this.hasSelection()) {
        this.command("group", { "n": team, "assign": true });
        this.teamHint = false;
      }
    } else {
      this.command("group", { "n": team });
    }
    this.render();
  }

  /** A long press on a team key opens its Join and Disband keys beside it. */
  private popTeam(team: number): void {
    this.lastTeamTap = null;
    this.poppedTeam = team;
    this.render();
  }

  private closeTeamPopup(): void {
    this.poppedTeam = 0;
  }

  private renderInfo(info: ESObject | null): void {
    this.infoShown = info !== null;
    if (info === null) {
      return;
    }
    const name = jsonString(info, "name", jsonString(info, "type"));
    const cost = jsonIsNull(info, "cost") ? "" : " · " + HudText.money(jsonInt(info, "cost"));
    this.infoText = name + "\n" + HudText.healthValues(jsonInt(info, "hp"), jsonInt(info, "max")) + cost;
    this.infoMine = jsonBool(info, "mine");
  }

  private applyPalette(side: string): void {
    const next = HudPalette.forSide(side);
    if (next.side === this.side) {
      return;
    }
    this.side = next.side;
    this.ink = next.text;
    this.accent = next.accent;
    this.warning = next.warning;
  }

  // ---- Reports to the engine ------------------------------------------------

  /**
   * The safe rect, so the superweapon timer lines end at its bottom right.
   * Sent only when it changes.
   */
  private reportSafeArea(): void {
    const width = this.w;
    const height = this.h;
    if (!this.foreground || !this.playing || jsonBool(this.state, "menu") || width <= 0 || height <= 0) {
      return;
    }
    const left = this.insetL;
    const topEdge = this.insetT;
    const right = width - this.insetR;
    const floor = height - this.insetB;
    if (right <= left || floor <= topEdge) {
      return;
    }
    const key = `${left},${topEdge},${right},${floor},${width},${height}`;
    if (key === this.lastSafeWire) {
      return;
    }
    this.lastSafeWire = key;
    this.command("safe", {
      "x": left / width,
      "y": topEdge / height,
      "w": (right - left) / width,
      "h": (floor - topEdge) / height,
    });
  }

  // ---- Pictures -------------------------------------------------------------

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

  private releasePictures(): void {
    this.bitmaps.forEach((map: image.PixelMap | null) => {
      map?.release();
    });
    this.bitmaps.clear();
    this.waitingPictures.clear();
  }

  // ---- Commands -------------------------------------------------------------

  private command(name: string, params: Record<string, Object> = {}): void {
    if (!this.foreground || !this.playing || jsonBool(this.state, "menu")) {
      return;
    }
    HudNative.command(wire(name, params));
  }

  /** A cameo's own command, already JSON. */
  private send(json: string): void {
    if (!this.foreground || !this.playing || jsonBool(this.state, "menu")) {
      return;
    }
    HudNative.command(json);
  }

  private order(id: string): void {
    this.command("order", { "order": id });
  }

  /** A long press locks the order, or unlocks it. */
  private lockOrder(id: string): void {
    this.command("order", { "order": id, "lock": jsonString(this.state, "orderLock") !== id });
  }

  private openChat(): void {
    if (this.chatOpen) {
      return;
    }
    this.chatLine = "";
    this.chatOpen = true;
  }

  private sendChat(text: string): void {
    const line = text.trim();
    if (line.length > 0) {
      this.command("chat", { "text": line });
    }
  }

  private resetMatch(): void {
    this.cells = [];
    this.teamHint = false;
    this.lastTeamTap = null;
    this.closeTeamPopup();
    this.lastSafeWire = "";
    this.releasePictures();
    this.chatOpen = false;
  }

  // ---- Building blocks ------------------------------------------------------

  @Builder
  teamKey(team: number) {
    HudKey({
      title: String(team),
      showTitle: true,
      badge: this.teamBadges[team - 1],
      active: this.teamLit[team - 1],
      ink: this.ink,
      accent: this.accent,
      warning: this.warning,
      spoken: HudText.teamNumber(team),
      action: () => this.tapTeam(team),
      hold: () => this.popTeam(team),
    })
  }

  @Builder
  chatDialog() {
    // UIAlertController's dark alert: a title, the line and Cancel / Send.
    Column() {
      Column() {
        Text(HudText.chat)
          .fontSize(17)
          .fontWeight(600)
          .fontColor("#FFFFFFFF")
          .margin({ top: 20, bottom: 14 })
        TextInput({ text: this.chatLine })
          .height(32)
          .margin({ left: 16, right: 16, bottom: 20 })
          .fontSize(15)
          .fontColor("#FFFFFFFF")
          .caretColor("#FF0A84FF")
          .backgroundColor("#FF1C1C1E")
          .borderRadius(7)
          .enterKeyType(EnterKeyType.Send)
          .id("hudChatLine")
          .defaultFocus(true)
          .onAppear(() => {
            try {
              this.getUIContext().getFocusController().requestFocus("hudChatLine");
            } catch (error) {
              // The keyboard opens on the first tap instead.
            }
          })
          .onChange((value: string) => {
            this.chatLine = value;
          })
          .onSubmit(() => {
            this.sendChat(this.chatLine);
            this.chatOpen = false;
          })
        Divider().color("#40FFFFFF")
        Row() {
          Text(HudText.cancel)
            .layoutWeight(1)
            .height(44)
            .textAlign(TextAlign.Center)
            .fontSize(17)
            .fontWeight(600)
            .fontColor("#FF0A84FF")
            .onClick(() => {
              this.chatOpen = false;
            })
          Divider().vertical(true).height(44).color("#40FFFFFF")
          Text(HudText.send)
            .layoutWeight(1)
            .height(44)
            .textAlign(TextAlign.Center)
            .fontSize(17)
            .fontColor("#FF0A84FF")
            .onClick(() => {
              this.sendChat(this.chatLine);
              this.chatOpen = false;
            })
        }
        .width("100%")
      }
      .width(270)
      .backgroundColor("#F02C2C2E")
      .borderRadius(14)
      .clip(true)
    }
    .width("100%")
    .height("100%")
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor("#66000000")
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.shown) {
        Stack({ alignContent: Alignment.TopStart }) {
          // Top left: Base, the latest alert while there is one, and Chat.
          Row({ space: GAP }) {
            HudKey({
              title: HudText.base,
              glyph: HudGlyph.Base,
              ink: this.ink,
              accent: this.accent,
              warning: this.warning,
              action: () => this.command("base"),
            })
            if (this.alert) {
              HudKey({
                title: HudText.alert,
                glyph: HudGlyph.Alert,
                ink: this.ink,
                accent: this.accent,
                warning: this.warning,
                action: () => this.command("event"),
              })
            }
            if (!this.replay) {
              HudKey({
                title: HudText.chat,
                glyph: HudGlyph.Chat,
                ink: this.ink,
                accent: this.accent,
                warning: this.warning,
                action: () => this.openChat(),
              })
            }
          }
          .position({ x: this.start(), y: this.upper() })
          .onAreaChange((_old: Area, area: Area) => {
            this.mapW = Number(area.width);
            this.mapH = Number(area.height);
          })

          // Under them, the team keys 1 to 5.
          Column({ space: GAP }) {
            this.teamKey(1)
            this.teamKey(2)
            this.teamKey(3)
            this.teamKey(4)
            this.teamKey(5)
          }
          .alignItems(HorizontalAlign.Center)
          .visibility(this.observer ? Visibility.Hidden : Visibility.Visible)
          .position({ x: this.teamRect().x, y: this.teamRect().y })
          .onAreaChange((_old: Area, area: Area) => {
            this.teamW = Number(area.width);
            this.teamH = Number(area.height);
          })

          // The bottom bar.
          if (this.barShown) {
            Scroll(this.barScroller) {
              Row({ space: GAP }) {
                ForEach(this.cells, (cell: HudCameoData) => {
                  HudCameoCell({
                    data: cell,
                    cellW: this.cameoW(),
                    cellH: this.cameoH(),
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    send: (json: string) => this.send(json),
                  })
                }, (cell: HudCameoData) => `${cell.key}|${this.side}|${this.cameoW()}`)
                if (this.units) {
                  if (this.deployShown) {
                    HudKey({
                      title: HudText.deploy,
                      glyph: HudGlyph.Deploy,
                      scrolls: true,
                      ink: this.ink,
                      accent: this.accent,
                      warning: this.warning,
                      action: () => this.order("deploy"),
                    })
                  }
                  HudKey({
                    title: HudText.guardOrder,
                    glyph: HudGlyph.Guard,
                    scrolls: true,
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    action: () => this.order("guard"),
                  })
                  HudKey({
                    title: HudText.stop,
                    glyph: HudGlyph.Stop,
                    scrolls: true,
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    action: () => this.order("stop"),
                  })
                  HudKey({
                    title: HudText.scatter,
                    glyph: HudGlyph.Scatter,
                    scrolls: true,
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    action: () => this.order("scatter"),
                  })
                  HudKey({
                    title: HudText.forceFire,
                    glyph: HudGlyph.ForceFire,
                    scrolls: true,
                    active: this.forceFireActive,
                    badge: this.forceFireBadge,
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    action: () => this.order("forceFire"),
                    hold: () => this.lockOrder("forceFire"),
                  })
                  HudKey({
                    title: HudText.forceMove,
                    glyph: HudGlyph.ForceMove,
                    scrolls: true,
                    active: this.forceMoveActive,
                    badge: this.forceMoveBadge,
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    action: () => this.order("forceMove"),
                    hold: () => this.lockOrder("forceMove"),
                  })
                  HudKey({
                    title: HudText.waypoint,
                    glyph: HudGlyph.Waypoint,
                    scrolls: true,
                    active: this.waypointActive,
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    action: () => this.order("waypoint"),
                  })
                  HudKey({
                    title: HudText.team,
                    glyph: HudGlyph.Team,
                    scrolls: true,
                    active: this.teamHint,
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    action: () => {
                      this.teamHint = !this.teamHint;
                      this.render();
                    },
                  })
                }
                if (this.buildingShown) {
                  HudKey({
                    title: HudText.repairSelected,
                    glyph: HudGlyph.Repair,
                    scrolls: true,
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    action: () => this.command("building", { "action": "repair" }),
                  })
                  HudKey({
                    title: HudText.sellSelected,
                    glyph: HudGlyph.Sell,
                    scrolls: true,
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    action: () => this.command("building", { "action": "sell" }),
                  })
                  if (this.primaryShown) {
                    HudKey({
                      title: HudText.primary,
                      glyph: HudGlyph.Primary,
                      scrolls: true,
                      ink: this.ink,
                      accent: this.accent,
                      warning: this.warning,
                      action: () => this.command("building", { "action": "primary" }),
                    })
                  }
                }
                HudKey({
                  title: HudText.deselect,
                  glyph: HudGlyph.Cross,
                  scrolls: true,
                  ink: this.ink,
                  accent: this.accent,
                  warning: this.warning,
                  action: () => this.command("deselect"),
                })
              }
              .height(this.barHeight())
              .alignItems(VerticalAlign.Center)
              .onAreaChange((_old: Area, area: Area) => {
                this.barW = Number(area.width);
              })
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
            .width(this.barW > 0 ? this.barWidth() : Math.max(this.right() - this.barStart(), 0))
            .height(this.barHeight())
            .position({ x: this.barStart(), y: this.barTop() })
          }

          // The long-pressed object's card, above the bar.
          if (this.infoShown) {
            Column({ space: GAP }) {
              Text(this.infoText)
                .fontSize(13)
                .fontWeight(600)
                .fontColor(this.ink)
                .textShadow({ radius: 1.5, color: "#99000000", offsetX: 0, offsetY: 1 })
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .constraintSize({ minHeight: 44 })
              Row({ space: GAP }) {
                if (this.infoMine) {
                  HudKey({
                    title: HudText.select,
                    glyph: HudGlyph.Select,
                    showTitle: true,
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    action: () => {
                      const info: ESObject | null = jsonObject(this.state, "info");
                      if (info !== null) {
                        this.command("selectObject", { "id": jsonDouble(info, "id") });
                      }
                    },
                  })
                  HudKey({
                    title: HudText.selectAllType,
                    glyph: HudGlyph.SameType,
                    showTitle: true,
                    ink: this.ink,
                    accent: this.accent,
                    warning: this.warning,
                    action: () => {
                      const info: ESObject | null = jsonObject(this.state, "info");
                      if (info !== null) {
                        this.command("selectAllType", { "id": jsonString(info, "type") });
                      }
                    },
                  })
                }
                HudKey({
                  title: HudText.close,
                  glyph: HudGlyph.Cross,
                  ink: this.ink,
                  accent: this.accent,
                  warning: this.warning,
                  action: () => this.command("closeInfo"),
                })
              }
              .onAreaChange((_old: Area, area: Area) => {
                const rect = [Number(area.position.x ?? 0), Number(area.position.y ?? 0), Number(area.width),
                  Number(area.height)];
                if (!sameNumbers(rect, this.infoKeysRect)) {
                  this.infoKeysRect = rect;
                }
              })
            }
            .alignItems(HorizontalAlign.Start)
            .padding(4)
            .backgroundColor(HUD_PANEL_FILL)
            .borderRadius(HUD_RADIUS)
            .position({ x: this.infoStart(), y: this.infoTop() })
            .onAreaChange((_old: Area, area: Area) => {
              this.infoW = Number(area.width);
              this.infoH = Number(area.height);
            })
          }

          // Confirm / Cancel while a building or a superweapon is aimed.
          if (this.aiming && !this.observer) {
            Row({ space: GAP }) {
              HudKey({
                title: HudText.confirm,
                glyph: HudGlyph.Check,
                showTitle: true,
                ink: this.ink,
                accent: this.accent,
                warning: this.warning,
                action: () => this.command("confirm"),
              })
              HudKey({
                title: HudText.cancel,
                glyph: HudGlyph.Cross,
                showTitle: true,
                ink: this.ink,
                accent: this.accent,
                warning: this.warning,
                action: () => this.command("cancelAim"),
              })
            }
            .position({ x: this.aimPosition().x, y: this.aimPosition().y })
            .onAreaChange((_old: Area, area: Area) => {
              this.aimW = Number(area.width);
              this.aimH = Number(area.height);
            })
          }

          // A team's Join and Disband keys, beside its key.
          if (this.poppedTeam > 0) {
            Row({ space: GAP }) {
              HudKey({
                title: HudText.join,
                glyph: HudGlyph.Plus,
                showTitle: true,
                usable: this.joinUsable,
                ink: this.ink,
                accent: this.accent,
                warning: this.warning,
                action: () => {
                  if (this.poppedTeam > 0) {
                    this.command("group", { "n": this.poppedTeam, "add": true });
                  }
                  this.closeTeamPopup();
                },
              })
              HudKey({
                title: HudText.disband,
                glyph: HudGlyph.Cross,
                showTitle: true,
                usable: this.disbandUsable,
                ink: this.ink,
                accent: this.accent,
                warning: this.warning,
                action: () => {
                  if (this.poppedTeam > 0) {
                    this.command("group", { "n": this.poppedTeam, "clear": true });
                  }
                  this.closeTeamPopup();
                },
              })
            }
            .position({ x: this.popupRect().x, y: this.popupRect().y })
            .onAreaChange((_old: Area, area: Area) => {
              this.popupW = Number(area.width);
              this.popupH = Number(area.height);
            })
          }
        }
        .width("100%")
        .height("100%")
        .hitTestBehavior(HitTestMode.None)
        // A touch routed to the battlefield passes every control by.
        .onTouchIntercept((_event: TouchEvent) =>
          this.routeOverlay ? HitTestMode.None : HitTestMode.BLOCK_DESCENDANTS)
      }

      // The chat line, modal over the match like iOS's alert.
      if (this.chatOpen) {
        this.chatDialog()
      }
    }
    .width("100%")
    .height("100%")
    // The overlay's empty space belongs to the battlefield below it; `route`
    // decides per touch.
    .hitTestBehavior(HitTestMode.Transparent)
    .onTouchIntercept((event: TouchEvent) => this.route(event))
    .onTouch((event: TouchEvent) => this.track(event))
    .onAreaChange((_old: Area, area: Area) => {
      this.w = Number(area.width);
      this.h = Number(area.height);
      this.readInsets();
    })
  }
}
