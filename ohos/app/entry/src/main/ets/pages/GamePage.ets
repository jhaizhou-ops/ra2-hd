// The game's one page: the engine's XComponent and, on phones and tablets,
// iOS's touch overlay above it (hud/HudHost.ets: WhiteHud on a phone,
// TouchHud on a tablet), as ios/hud lays its overlay over the game's view.
// A PC (2in1) plays with keyboard and mouse and the original sidebar, as the
// macOS game does.
import { DefaultXComponent, invokeNativeBackPressInterceptor } from "@ohos-rs/ability";
import { deviceInfo } from "@kit.BasicServicesKit";
import { HudHost } from "../hud/HudHost";
import { HudNative } from "../hud/HudNative";
import { ImportPicker } from "../platform/ImportPicker";
import { WindowPolicy } from "../platform/WindowPolicy";
import { common } from "@kit.AbilityKit";
import { hilog } from "@kit.PerformanceAnalysisKit";
import { window } from "@kit.ArkUI";

const MODULE = "vera20k_ohos";

@Entry({ storage: LocalStorage.getShared() })
@Component
struct GamePage {
  // NativeAbility publishes its bridge session before the surface may render.
  @StorageProp("bridgeSessionId") bridgeSessionId: string = "";
  @State pageShown: boolean = true;
  private touchOverlay: boolean = deviceInfo.deviceType !== "2in1";
  private importPicker: ImportPicker = new ImportPicker();
  private windowPolicy: WindowPolicy = new WindowPolicy();
  private window: window.Window | null = null;
  private onAvoidArea: Callback<window.AvoidAreaOptions> = () => this.reportInsets();

  aboutToAppear(): void {
    this.importPicker.start(this.getUIContext().getHostContext() as common.Context);
    try {
      this.window = window.findWindow(this.getUIContext().getWindowName());
      this.windowPolicy.start(this.window, this.touchOverlay);
      // Turning a phone half round moves its cutout to the other side at the
      // same size, which no area change reports.
      this.window.on("avoidAreaChange", this.onAvoidArea);
    } catch (error) {
      hilog.warn(0x5241, "VERA20k", "page window: %{public}s", String(error));
    }
  }

  /**
   * The cutout and rounded corner at the window's top-left, in screen pixels,
   * for the engine's message lane (util::display_insets), as Android reports
   * them.
   */
  private reportInsets(): void {
    try {
      const win = window.findWindow(this.getUIContext().getWindowName());
      const cutout = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      const rect = win.getWindowProperties().windowRect;
      // A cutout on the left or top edge hides the corner.
      const left = cutout.leftRect.width > 0 ? cutout.leftRect.left + cutout.leftRect.width : 0;
      const top = cutout.topRect.height > 0 && cutout.topRect.left < rect.width / 3
        ? cutout.topRect.top + cutout.topRect.height : 0;
      // The phone's rounded corners hide about as much as a 24 vp arc.
      const corner = this.touchOverlay ? this.getUIContext().vp2px(24) : 0;
      HudNative.displayInsets(Math.max(left, corner), Math.max(top, 0));
      if (rect.width > 0) {
        const right = cutout.rightRect.width > 0 ? rect.width - cutout.rightRect.left : 0;
        HudNative.safeSides(left / rect.width, Math.max(right, 0) / rect.width);
      }
    } catch (error) {
      // No insets: the message lane keeps its desktop place.
    }
  }

  aboutToDisappear(): void {
    this.importPicker.stop();
    this.windowPolicy.stop();
    try {
      this.window?.off("avoidAreaChange", this.onAvoidArea);
    } catch (error) {
      // The window is gone, and its callback with it.
    }
  }

  onPageShow(): void {
    this.pageShown = true;
  }

  onPageHide(): void {
    this.pageShown = false;
  }

  onBackPress(): boolean {
    return invokeNativeBackPressInterceptor(MODULE);
  }

  build() {
    Stack() {
      if (this.bridgeSessionId !== "") {
        // The game draws under the gesture areas too: without this the
        // surface stops short of the system's top gesture zone and bottom
        // indicator, leaving black bands on every screen shape.
        DefaultXComponent({ moduleName: MODULE, windowId: 0 })
          .width("100%")
          .height("100%")
        if (this.touchOverlay) {
          HudHost({ pageShown: this.pageShown })
        }
      }
    }
    .width("100%")
    .height("100%")
    .backgroundColor(Color.Black)
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM],
      [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM, LayoutSafeAreaEdge.START, LayoutSafeAreaEdge.END])
    .onAreaChange(() => this.reportInsets())
    .onMouse((event: MouseEvent) => {
      if (event.action === MouseAction.Move || event.action === MouseAction.Press) {
        HudNative.cursor(event.x, event.y);
      }
    })
  }
}
