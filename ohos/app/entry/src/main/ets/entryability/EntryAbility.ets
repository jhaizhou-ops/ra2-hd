// VERA20k on HarmonyOS NEXT: phones, tablets and 2-in-1 / PC.
//
// NativeAbility (@ohos-rs/ability) loads libvera20k_ohos.so and drives the
// Rust side's winit event loop from this Ability's lifecycle. The page
// (pages/GamePage) is the full-window XComponent the engine renders into
// with Vulkan, with the touch overlay above it on phones and tablets.
// The bridge plugins below are the ones the winit OpenHarmony backend calls
// (window state, files, clipboard, URLs, permissions, process exit).
import { LazyPlugin, NativeAbility } from "@ohos-rs/ability";
import { AppControlPlugin } from "@ohos-rs/ability-plugin-app-control";
import { ClipboardPlugin } from "@ohos-rs/ability-plugin-clipboard";
import { FilesPlugin } from "@ohos-rs/ability-plugin-files";
import { PermissionPlugin } from "@ohos-rs/ability-plugin-permission";
import { UrlPlugin } from "@ohos-rs/ability-plugin-url";
import { WindowPlugin } from "@ohos-rs/ability-plugin-window";
import { AbilityConstant, Want } from "@kit.AbilityKit";
import { deviceInfo } from "@kit.BasicServicesKit";
import { i18n } from "@kit.LocalizationKit";
import { hilog } from "@kit.PerformanceAnalysisKit";
import window from "@ohos.window";

const DOMAIN = 0x5241;
const TAG = "VERA20k";

/**
 * The system language as a POSIX locale for the engine (`zh_CN`, `zh_TW`,
 * `en_US`): it picks the interface language from it when the player has not
 * chosen one, as it follows the system on every other platform.
 */
function systemLocale(): string {
  try {
    const language = i18n.System.getSystemLanguage();
    const region = i18n.System.getSystemRegion();
    const base = language.split("-")[0];
    if (base === "zh") {
      const traditional = language.indexOf("Hant") >= 0 || region === "TW" || region === "HK" || region === "MO";
      return traditional ? "zh_TW" : "zh_CN";
    }
    return region.length > 0 ? `${base}_${region}` : base;
  } catch (error) {
    return "";
  }
}

export default class EntryAbility extends NativeAbility {
  public moduleName: string = "vera20k_ohos";
  public defaultPage: boolean = false;
  public bridgePlugins = [
    new LazyPlugin(() => new AppControlPlugin()),
    new LazyPlugin(() => new WindowPlugin()),
    new LazyPlugin(() => new FilesPlugin()),
    new LazyPlugin(() => new ClipboardPlugin()),
    new LazyPlugin(() => new UrlPlugin()),
    new LazyPlugin(() => new PermissionPlugin()),
  ];

  // The engine starts inside NativeAbility.onCreate, so what it reads at
  // start goes in first: the system language and the device type.
  override onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    try {
      const engine: ESObject = loadNativeModule("libvera20k_ohos.so");
      const bridge: ESObject = typeof engine?.setSystemLanguage === "function" ? engine : engine?.default;
      bridge?.setSystemLanguage(systemLocale());
      // A 2-in-1 / PC plays as the macOS app (import card, restart, full screen).
      bridge?.setDeviceType(deviceInfo.deviceType);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, "system language: %{public}s", String(error));
    }
    super.onCreate(want, launchParam);
  }

  protected override async loadWindowStageContent(windowStage: window.WindowStage): Promise<void> {
    const win = windowStage.getMainWindowSync();
    const type = deviceInfo.deviceType;
    hilog.info(DOMAIN, TAG, "device type %{public}s", type);
    // Each step on its own: one the system refuses does not skip the rest.
    const step = async (name: string, run: () => Promise<void> | void): Promise<void> => {
      try {
        await run();
      } catch (error) {
        hilog.warn(DOMAIN, TAG, "window %{public}s: %{public}s", name, String(error));
      }
    };
    await step("keep screen on", () => win.setWindowKeepScreenOn(true));
    if (type === "2in1") {
      // PC / 2-in-1: a free window, maximized and immersive at start; the
      // engine re-lays out on every resize.
      await step("maximize", () => win.maximize(window.MaximizePresentation.ENTER_IMMERSIVE));
    } else {
      // Phone / tablet: full screen without status, navigation or gesture bars.
      await step("layout full screen", () => win.setWindowLayoutFullScreen(true));
      await step("system bars", () => win.setWindowSystemBarEnable([]));
      await step("gesture bar", () => win.setSpecificSystemBarEnabled("navigationIndicator", false));
      // Games: the bars stay hidden and a swipe from the edge shows them
      // for a moment, as iOS's home indicator auto-hides.
      await step("immersive mode", () => win.setImmersiveModeEnabledState(true));
    }
    await windowStage.loadContent("pages/GamePage", LocalStorage.getShared());
    // The background colour needs the page: black behind the game's first frame.
    await step("background", () => win.setWindowBackgroundColor("#000000"));
    if (type !== "2in1") {
      // Again once the page exists: some phones bring the gesture bar back
      // when the first page attaches.
      await step("gesture bar", () => win.setSpecificSystemBarEnabled("navigationIndicator", false));
    }
  }
}
