// The phone overlay's drawing, a port of iOS's ios/hud/WhiteHudArt.swift
// (Android's GlassStyle.java) to an ArkUI Canvas: clear white frost, crisp
// white lines and four-way ticks, each line laid over a wider faint dark one
// so it reads on snow and in black fog alike. Angles are degrees, 0 at three
// o'clock and growing clockwise, as on Android's canvas. Lengths are vp.
import { Box, Pt } from "./WhiteSupport";

/** A colour without its alpha. */
export class Rgb {
  r: number;
  g: number;
  b: number;

  constructor(r: number, g: number, b: number) {
    this.r = r;
    this.g = g;
    this.b = b;
  }

  css(alpha: number): string {
    return `rgba(${this.r},${this.g},${this.b},${Math.max(0, Math.min(1, alpha))})`;
  }
}

export const WHITE: Rgb = new Rgb(255, 255, 255);

export function white(alpha: number): string {
  return WHITE.css(alpha);
}

export function shade(alpha: number): string {
  return `rgba(0,0,0,${Math.max(0, Math.min(1, alpha))})`;
}

export function rad(degrees: number): number {
  return degrees * Math.PI / 180;
}

function circle(c: Pt, r: number): Path2D {
  const path = new Path2D();
  path.arc(c.x, c.y, r, 0, Math.PI * 2);
  return path;
}

/** `path` stroked white over a wider dark line. */
export function stroke(ctx: CanvasRenderingContext2D, path: Path2D, width: number, alpha: number,
  shadow: number = 0.42, halo: number = 1.2): void {
  if (alpha <= 0.005) {
    return;
  }
  ctx.setLineDash([]);
  ctx.lineCap = "square";
  ctx.lineJoin = "miter";
  ctx.strokeStyle = shade(alpha * shadow);
  ctx.lineWidth = width + halo;
  ctx.stroke(path);
  ctx.strokeStyle = white(alpha);
  ctx.lineWidth = width;
  ctx.stroke(path);
}

export function line(ctx: CanvasRenderingContext2D, a: Pt, b: Pt, width: number, alpha: number,
  shadow: number = 0.42): void {
  const path = new Path2D();
  path.moveTo(a.x, a.y);
  path.lineTo(b.x, b.y);
  stroke(ctx, path, width, alpha, shadow);
}

/** A plain stroke (UIBezierPath's defaults: butt caps, no halo). */
export function plainStroke(ctx: CanvasRenderingContext2D, path: Path2D, width: number, color: string,
  dash: number[] = []): void {
  ctx.setLineDash(dash);
  ctx.lineCap = "butt";
  ctx.lineJoin = "miter";
  ctx.strokeStyle = color;
  ctx.lineWidth = width;
  ctx.stroke(path);
  ctx.setLineDash([]);
}

/** A round key: frost, a white ring, a hairline inner ring and four ticks. */
export function circleButton(ctx: CanvasRenderingContext2D, c: Pt, r: number, fill: number, border: number,
  borderWidth: number, inner: number, innerInset: number, tick: number, tickIn: number, tickOut: number,
  overall: number): void {
  if (overall <= 0.01 || r <= 2) {
    return;
  }
  const ring = circle(c, r);
  if (fill > 0.002) {
    ctx.fillStyle = white(fill * overall);
    ctx.fill(ring);
  }
  stroke(ctx, ring, borderWidth, border * overall);
  const innerR = r - innerInset;
  if (inner > 0.005 && innerR > 6) {
    plainStroke(ctx, circle(c, innerR), 0.8, white(inner * overall));
  }
  if (tick > 0.005) {
    const ticks = new Path2D();
    const dirs: number[][] = [[0, -1], [1, 0], [0, 1], [-1, 0]];
    for (const d of dirs) {
      ticks.moveTo(c.x + d[0] * (r - tickIn), c.y + d[1] * (r - tickIn));
      ticks.lineTo(c.x + d[0] * (r + tickOut), c.y + d[1] * (r + tickOut));
    }
    stroke(ctx, ticks, 1.1, tick * overall, 0.40, 1.0);
  }
}

/** A right-angled frame, hollow when `fill` is 0, with optional corner marks outside it. */
export function frame(ctx: CanvasRenderingContext2D, rect: Box, fill: number, border: number, width: number,
  brackets: number = 0, overall: number = 1): void {
  if (overall <= 0.01 || rect.w <= 1 || rect.h <= 1) {
    return;
  }
  if (fill > 0.002) {
    ctx.fillStyle = white(fill * overall);
    ctx.fillRect(rect.x, rect.y, rect.w, rect.h);
  }
  const outline = new Path2D();
  outline.rect(rect.x, rect.y, rect.w, rect.h);
  stroke(ctx, outline, width, border * overall, 0.44, 1.3);
  if (brackets <= 0.5) {
    return;
  }
  const outer = rect.inset(-3, -3);
  const corners: number[][] = [
    [outer.minX, outer.minY, 1, 1],
    [outer.maxX, outer.minY, -1, 1],
    [outer.minX, outer.maxY, 1, -1],
    [outer.maxX, outer.maxY, -1, -1],
  ];
  const marks = new Path2D();
  for (const k of corners) {
    marks.moveTo(k[0] + k[2] * brackets, k[1]);
    marks.lineTo(k[0], k[1]);
    marks.lineTo(k[0], k[1] + k[3] * brackets);
  }
  stroke(ctx, marks, 1.2, border * overall, 0.42, 1.1);
}

function sectorPath(c: Pt, rIn: number, rOut: number, start: number, sweep: number): Path2D {
  const path = new Path2D();
  path.arc(c.x, c.y, rOut, rad(start), rad(start + sweep), false);
  path.arc(c.x, c.y, rIn, rad(start + sweep), rad(start), true);
  path.closePath();
  return path;
}

/** A ring sector: 10% frost idle, 32% and a bright inner bar when chosen. */
export function sector(ctx: CanvasRenderingContext2D, c: Pt, rIn: number, rOut: number, start: number,
  sweep: number, active: boolean, dim: boolean, overall: number): void {
  if (overall <= 0.01 || rOut <= rIn + 1 || sweep <= 0.5) {
    return;
  }
  const path = sectorPath(c, rIn, rOut, start, sweep);
  const scale = dim ? 0.55 : 1;
  ctx.fillStyle = white((active ? 0.32 : 0.10) * overall * scale);
  ctx.fill(path);
  stroke(ctx, path, active ? 1.5 : 1.0, (active ? 1.0 : 0.64) * overall * scale);
  const mid = rad(start + sweep / 2);
  line(ctx, new Pt(c.x + Math.cos(mid) * (rOut - 3.8), c.y + Math.sin(mid) * (rOut - 3.8)),
    new Pt(c.x + Math.cos(mid) * rOut, c.y + Math.sin(mid) * rOut),
    1.0, (active ? 1.0 : 0.68) * overall * scale, 0);
  if (!active) {
    return;
  }
  const inset = Math.min(2.0, sweep * 0.12);
  const bar = new Path2D();
  bar.arc(c.x, c.y, rIn + 2.5, rad(start + inset), rad(start + sweep - inset), false);
  plainStroke(ctx, bar, 2.3, white(overall));
}

/** The pale red dashed band past a team's sector: release there to disband it. */
export function disbandSector(ctx: CanvasRenderingContext2D, c: Pt, rIn: number, rOut: number, start: number,
  sweep: number, armed: boolean, overall: number): void {
  if (overall <= 0.01 || rOut <= rIn + 1 || sweep <= 0.5) {
    return;
  }
  const path = sectorPath(c, rIn, rOut, start, sweep);
  ctx.fillStyle = new Rgb(255, 0x5C, 0x6C).css((armed ? 0.46 : 0.22) * overall);
  ctx.fill(path);
  plainStroke(ctx, path, armed ? 1.5 : 1.15,
    new Rgb(255, armed ? 0xE6 : 0xC4, armed ? 0xEA : 0xCC).css((armed ? 0.96 : 0.78) * overall), [5, 3.5]);
}

export function progressArc(ctx: CanvasRenderingContext2D, c: Pt, radius: number, start: number, sweep: number,
  width: number, alpha: number): void {
  if (alpha <= 0.01 || radius <= 1 || sweep <= 0.5) {
    return;
  }
  const path = new Path2D();
  path.arc(c.x, c.y, radius, rad(start), rad(start + sweep), false);
  plainStroke(ctx, path, width + 1.2, shade(alpha * 0.45));
  plainStroke(ctx, path, width, white(alpha));
}

export function dot(ctx: CanvasRenderingContext2D, c: Pt, radius: number, alpha: number): void {
  if (alpha <= 0.01) {
    return;
  }
  ctx.fillStyle = shade(alpha * 0.45);
  ctx.fill(circle(c, radius + 0.6));
  ctx.fillStyle = white(alpha);
  ctx.fill(circle(c, radius));
}

// ---- Lettering ------------------------------------------------------------

/** The system font at `size` vp: medium / bold monospaced, semibold / bold proportional. */
export function fontOf(size: number, bold: boolean, mono: boolean): string {
  const weight = bold ? "bold" : mono ? "500" : "600";
  return `normal ${weight} ${size}vp ${mono ? "monospace" : "sans-serif"}`;
}

/** `text` centred on `c`, with a soft dark shadow. `mono` digits for numbers. */
export function text(ctx: CanvasRenderingContext2D, value: string, c: Pt, size: number, alpha: number,
  bold: boolean = false, mono: boolean = false, color: Rgb = WHITE): void {
  if (value.length === 0 || alpha <= 0.01) {
    return;
  }
  ctx.save();
  ctx.font = fontOf(size, bold, mono);
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.shadowColor = "rgba(0,0,0,0.6)";
  ctx.shadowOffsetX = 0;
  ctx.shadowOffsetY = 0.75;
  ctx.shadowBlur = 2;
  ctx.fillStyle = color.css(alpha);
  ctx.fillText(value, c.x, c.y);
  ctx.restore();
}

export function textWidth(ctx: CanvasRenderingContext2D, value: string, size: number, bold: boolean = false): number {
  if (value.length === 0) {
    return 0;
  }
  try {
    ctx.save();
    ctx.font = fontOf(size, bold, false);
    const width = Math.ceil(ctx.measureText(value).width);
    ctx.restore();
    return width;
  } catch (error) {
    return Math.ceil(value.length * size * 0.6);
  }
}

// ---- Icons, drawn in a box `r` from the centre -----------------------------

function icon(ctx: CanvasRenderingContext2D, path: Path2D, alpha: number, width: number = 1.35): void {
  stroke(ctx, path, width, alpha, 0.48, 1.3);
}

export function iconX(ctx: CanvasRenderingContext2D, c: Pt, r: number, width: number, alpha: number): void {
  const path = new Path2D();
  path.moveTo(c.x - r, c.y - r);
  path.lineTo(c.x + r, c.y + r);
  path.moveTo(c.x + r, c.y - r);
  path.lineTo(c.x - r, c.y + r);
  icon(ctx, path, alpha, width);
}

export function iconCheck(ctx: CanvasRenderingContext2D, c: Pt, r: number, width: number, alpha: number): void {
  const path = new Path2D();
  path.moveTo(c.x - r * 0.92, c.y + r * 0.06);
  path.lineTo(c.x - r * 0.22, c.y + r * 0.72);
  path.lineTo(c.x + r * 0.98, c.y - r * 0.68);
  icon(ctx, path, alpha, width);
}

export function iconAttackMove(ctx: CanvasRenderingContext2D, c: Pt, r: number, alpha: number): void {
  const path = new Path2D();
  path.moveTo(c.x - r, c.y + r * 0.7);
  path.lineTo(c.x + r * 0.8, c.y - r * 0.8);
  path.moveTo(c.x + r * 0.1, c.y - r * 0.8);
  path.lineTo(c.x + r * 0.8, c.y - r * 0.8);
  path.lineTo(c.x + r * 0.8, c.y - r * 0.1);
  icon(ctx, path, alpha);
}

export function iconForceFire(ctx: CanvasRenderingContext2D, c: Pt, r: number, alpha: number): void {
  const path = new Path2D();
  path.arc(c.x, c.y, r * 0.66, 0, Math.PI * 2);
  const dirs: number[][] = [[-1, 0], [1, 0], [0, -1], [0, 1]];
  for (const d of dirs) {
    path.moveTo(c.x + d[0] * r, c.y + d[1] * r);
    path.lineTo(c.x + d[0] * r * 0.35, c.y + d[1] * r * 0.35);
  }
  icon(ctx, path, alpha, 1.3);
}

export function iconForceMove(ctx: CanvasRenderingContext2D, c: Pt, r: number, alpha: number): void {
  const path = new Path2D();
  const tops: number[] = [-0.5, 0.1];
  for (const top of tops) {
    path.moveTo(c.x - r * 0.65, c.y + r * top);
    path.lineTo(c.x, c.y + r * (top + 0.65));
    path.lineTo(c.x + r * 0.65, c.y + r * top);
  }
  icon(ctx, path, alpha);
}

export function iconGuard(ctx: CanvasRenderingContext2D, c: Pt, r: number, alpha: number): void {
  const path = new Path2D();
  path.moveTo(c.x, c.y - r);
  path.lineTo(c.x + r * 0.8, c.y - r * 0.45);
  path.lineTo(c.x + r * 0.65, c.y + r * 0.38);
  path.lineTo(c.x, c.y + r);
  path.lineTo(c.x - r * 0.65, c.y + r * 0.38);
  path.lineTo(c.x - r * 0.8, c.y - r * 0.45);
  path.closePath();
  icon(ctx, path, alpha, 1.3);
}

export function iconRepair(ctx: CanvasRenderingContext2D, c: Pt, r: number, alpha: number): void {
  const path = new Path2D();
  path.moveTo(c.x - r * 0.72, c.y);
  path.lineTo(c.x + r * 0.72, c.y);
  path.moveTo(c.x, c.y - r * 0.72);
  path.lineTo(c.x, c.y + r * 0.72);
  icon(ctx, path, alpha, 1.5);
}

export function iconSell(ctx: CanvasRenderingContext2D, c: Pt, r: number, alpha: number): void {
  const path = new Path2D();
  path.moveTo(c.x, c.y - r);
  path.lineTo(c.x, c.y + r);
  path.moveTo(c.x + r * 0.55, c.y - r * 0.55);
  path.lineTo(c.x - r * 0.45, c.y - r * 0.55);
  path.lineTo(c.x - r * 0.45, c.y);
  path.lineTo(c.x + r * 0.45, c.y);
  path.lineTo(c.x + r * 0.45, c.y + r * 0.55);
  path.lineTo(c.x - r * 0.55, c.y + r * 0.55);
  icon(ctx, path, alpha);
}

export function iconPrimary(ctx: CanvasRenderingContext2D, c: Pt, r: number, alpha: number): void {
  const path = new Path2D();
  path.moveTo(c.x, c.y - r);
  path.lineTo(c.x, c.y + r);
  path.moveTo(c.x - r, c.y);
  path.lineTo(c.x + r, c.y);
  path.moveTo(c.x - r * 0.6, c.y - r * 0.6);
  path.lineTo(c.x + r * 0.6, c.y + r * 0.6);
  path.moveTo(c.x + r * 0.6, c.y - r * 0.6);
  path.lineTo(c.x - r * 0.6, c.y + r * 0.6);
  icon(ctx, path, alpha);
}
