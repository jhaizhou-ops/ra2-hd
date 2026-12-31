//! The PC's restart after an import, as the macOS app restarts itself
//! (`ui::asset_import::mac_app`): `ApplicationContext.restartApp` through the
//! app-control bridge plugin, which winit registers.

use std::future::Future;
use std::pin::pin;
use std::sync::{Arc, OnceLock};
use std::task::{Context, Poll, Wake, Waker};

use openharmony_ability::OpenHarmonyApp;
use openharmony_ability_plugin_app_control::{
    AppControlBridgePlugin, RestartRequest, RestartResponse,
};

static APP: OnceLock<OpenHarmonyApp> = OnceLock::new();

pub(crate) fn install(app: OpenHarmonyApp) {
    let _ = APP.set(app);
    vera20k::ohos_hud::set_restart(restart);
}

/// Ask ArkTS to restart the app. The call runs on a worker, as the bridge
/// requires: ArkTS answers it on the UI thread once this callback returns.
fn restart() {
    let Some(bridge) = APP.get().and_then(|app| app.bridge().ok()) else {
        log::warn!("No app bridge to restart VERA20k");
        return;
    };
    let spawned = std::thread::Builder::new()
        .name("restart".into())
        .spawn(move || {
            let answer = block_on(bridge.call_sync_from_worker::<
                AppControlBridgePlugin,
                RestartRequest,
                RestartResponse,
            >("restart", RestartRequest {}));
            match answer {
                Ok(answer) if answer.accepted => {}
                Ok(_) => log::warn!("HarmonyOS refused to restart VERA20k"),
                Err(error) => log::warn!("Could not restart VERA20k: {error}"),
            }
        });
    if let Err(error) = spawned {
        log::warn!("Could not start the restart thread: {error}");
    }
}

struct ThreadWaker(std::thread::Thread);

impl Wake for ThreadWaker {
    fn wake(self: Arc<Self>) {
        self.0.unpark();
    }
}

/// Run `future` on this thread, parked between polls.
fn block_on<F: Future>(future: F) -> F::Output {
    let waker = Waker::from(Arc::new(ThreadWaker(std::thread::current())));
    let mut context = Context::from_waker(&waker);
    let mut future = pin!(future);
    loop {
        if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
            return output;
        }
        std::thread::park();
    }
}
