// The mounted overlay's touch routing, for HudHost's node over the game's
// XComponent: that node must answer each hit test as the overlay does, or the
// game sees the controls' touches too (a Transparent node) or none of the
// battlefield's (a Default one). Each overlay registers its own on appear.
export class HudRoute {
  static current: ((event: TouchEvent) => HitTestMode) | null = null;

  static route(event: TouchEvent): HitTestMode {
    const current = HudRoute.current;
    if (current === null) {
      return HitTestMode.Transparent;
    }
    // The host node only splits the touch between the overlay and the game:
    // a Block here would also block the overlay beneath it, its child.
    const mode = current(event);
    return mode === HitTestMode.Block ? HitTestMode.Default : mode;
  }
}
