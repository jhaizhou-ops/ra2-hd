// Keeps the overlay iOS's HudChoice names (ios/hud/Entry.swift) over the
// game: the phone's white gesture HUD (WhiteHud.ets) below a tablet's size,
// the tablet's (TouchHud.ets) from it, swapping when the window changes size
// class (a Pura X or Mate X opened or folded).
import { HudNative } from "./HudNative";
import { HudRoute } from "./HudRoute";
import { TouchHud } from "./TouchHud";
import { WhiteHud } from "./WhiteHud";

/** iOS's `HudChoice.phoneOverlay`: a short side under 600 points (vp here). */
export function phoneOverlay(widthVp: number, heightVp: number): boolean {
  return Math.min(widthVp, heightVp) < 600;
}

@Component
export struct HudHost {
  @Prop pageShown: boolean = true;
  @State phone: boolean | null = null;

  aboutToAppear(): void {
    HudNative.ready();
  }

  aboutToDisappear(): void {
    HudNative.setLongPressReady(false);
    HudNative.setPinchAllowed(true);
    HudNative.detach();
  }

  build() {
    Stack() {
      if (this.phone === true) {
        WhiteHud({ pageShown: this.pageShown })
      } else if (this.phone === false) {
        TouchHud({ pageShown: this.pageShown })
      }
    }
    .width("100%")
    .height("100%")
    .onTouchIntercept((event: TouchEvent) => HudRoute.route(event))
    .onAreaChange((_old: Area, area: Area) => {
      const width = Number(area.width);
      const height = Number(area.height);
      if (width > 0 && height > 0) {
        const phone = phoneOverlay(width, height);
        if (phone !== this.phone) {
          this.phone = phone;
        }
      }
    })
  }
}
