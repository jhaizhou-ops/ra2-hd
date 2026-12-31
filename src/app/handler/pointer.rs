//! Touch and pointer helpers of the window event handler: where a finger
//! rests on the sidebar, and Android's queued pointing-device events.

#[cfg(native_hud)]
use super::AppState;
#[cfg(any(target_os = "android", target_env = "ohos"))]
use super::{ActiveEventLoop, App, GameScreen};
#[cfg(target_os = "android")]
use winit::application::ApplicationHandler;

/// Whether the touch cursor rests on the sidebar column (the radar, and a
/// tablet's whole original sidebar), and whether on its radar.
#[cfg(native_hud)]
pub(super) fn touch_on_sidebar_column(state: &AppState) -> (bool, bool) {
    let rules_source = crate::app::shell_rules::RulesSource::of(
        state.frontend.chrome.shell_route(),
        state.frontend.chrome.screen(),
    );
    let on_column = state.match_state.cursor_over_minimap_or_sidebar(
        &state.platform,
        &state.renderer,
        &state.frontend,
        rules_source,
        &state.shell_rules,
        &state.settings,
    );
    let on_radar = crate::app::presentation::sidebar_render::is_cursor_over_minimap(
        &state.platform,
        &state.renderer,
        state.frontend.chrome.screen(),
        &state.match_state.sim_runtime,
        &state.match_state.input,
        &state.match_state.match_presentation,
        crate::app::shell_rules::active_rules(
            rules_source,
            &state.shell_rules,
            state.match_state.sim_runtime.rules(),
        ),
        &state.settings,
    );
    (on_column, on_radar)
}

/// HarmonyOS: routes the system back gesture / BACK key, which the Ability's
/// interceptor queued (ohos/lib_main), exactly as Android's activity does:
/// Escape in a match, the page's own Back in the shell.
#[cfg(target_env = "ohos")]
pub(super) fn pump_ohos_back(app: &mut App, event_loop: &ActiveEventLoop) {
    crate::app::input::android_back::set_in_match(
        app.state
            .as_ref()
            .is_some_and(|state| *state.frontend.chrome.screen() == GameScreen::InGame),
    );
    // The page lets the screen turn off on the main menu, not in a match, a
    // film, an online room or an import.
    crate::ohos_hud::set_keep_awake(app.state.as_ref().is_none_or(|state| {
        *state.frontend.chrome.screen() != GameScreen::MainMenu
            || state.movie_player.is_playing()
            || state.frontend.wol.is_some()
            || state.frontend.lan.is_some()
            || state.frontend.main_menu.shell_error().is_some()
    }));
    if crate::app::input::android_back::take()
        && let Some(state) = app.state.as_mut()
    {
        App::android_back(state, event_loop);
        state.platform.window.request_redraw();
    }
}

/// Android: turns the activity's queued pointing-device events into window events.
#[cfg(target_os = "android")]
pub(super) fn pump_android_pointer(app: &mut App, event_loop: &ActiveEventLoop) {
    let window_id = app
        .state
        .as_ref()
        .map(|state| state.platform.window.id())
        .or_else(|| {
            app.pending_initialization
                .as_ref()
                .map(|job| job.window_id())
        });
    let Some(window_id) = window_id else { return };
    // The activity hands every BACK press here (`VeraActivity.nativeBackPressed`)
    // and this pump routes it (`App::android_back`). The in-match flag tells the
    // activity when to keep the edge gestures and a pointer's BACK off the
    // match; a press left over when the match ends is dropped.
    crate::app::input::android_back::set_in_match(
        app.state
            .as_ref()
            .is_some_and(|state| *state.frontend.chrome.screen() == GameScreen::InGame),
    );
    if crate::app::input::android_back::take()
        && let Some(state) = app.state.as_mut()
    {
        App::android_back(state, event_loop);
        state.platform.window.request_redraw();
    }
    let mut translated = Vec::new();
    for event in crate::app::input::android_mouse::take() {
        let in_game = app.state.as_ref().is_some_and(|state| {
            *state.frontend.chrome.screen() == GameScreen::InGame && !state.match_state.paused()
        });
        app.android_pointer
            .translate(event, in_game, &mut translated);
        for event in translated.drain(..) {
            app.window_event(event_loop, window_id, event);
        }
    }
}
