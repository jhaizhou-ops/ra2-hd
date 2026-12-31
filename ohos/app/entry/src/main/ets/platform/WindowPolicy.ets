// What the window does for the screen the game shows: the system's edge swipe
// for Back stays off in a match, where it would take a select box or a pan
// drawn from the edge and open the menu (Android's activity does the same),
// and the screen may turn off on the main menu.
import { hilog } from "@kit.PerformanceAnalysisKit";
import { window } from "@kit.ArkUI";
import { HudNative } from "../hud/HudNative";

const DOMAIN = 0x5241;
const TAG = "VERA20k";

export class WindowPolicy {
  private timer: number = -1;
  // As EntryAbility leaves the window.
  private inMatch: boolean = false;
  private awake: boolean = true;

  start(win: window.Window, touch: boolean): void {
    this.stop();
    this.timer = setInterval(() => {
      const inMatch = HudNative.matchShows();
      if (touch && inMatch !== this.inMatch) {
        this.inMatch = inMatch;
        this.apply("back gesture", () => win.setGestureBackEnabled(!inMatch));
      }
      const awake = HudNative.keepAwake();
      if (awake !== this.awake) {
        this.awake = awake;
        this.apply("keep screen on", () => win.setWindowKeepScreenOn(awake));
      }
    }, 500);
  }

  stop(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private apply(name: string, run: () => Promise<void>): void {
    try {
      run().catch((error: Error) => {
        hilog.warn(DOMAIN, TAG, "%{public}s: %{public}s", name, String(error));
      });
    } catch (error) {
      hilog.warn(DOMAIN, TAG, "%{public}s: %{public}s", name, String(error));
    }
  }
}
