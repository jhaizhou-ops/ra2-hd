//! The priority of the threads a match waits on.
//!
//! HarmonyOS schedules a thread by its QoS level, and a new thread has none.
//! winit raises the UI thread's while it draws; the simulation thread and the
//! workers it waits for need the same, or the system runs them late and on
//! slow cores. In an eight-player battle of about 580 units on a tablet the
//! match ran 37 to 44 frames a second without it and 51 to 52 with it.
//! Elsewhere the system's default stays.

/// Run the calling thread at the level of what the player is looking at.
pub fn raise_calling_thread() {
    #[cfg(target_env = "ohos")]
    {
        /// `QOS_USER_INTERACTIVE` of the NDK's `qos/qos.h`.
        const USER_INTERACTIVE: i32 = 5;
        #[link(name = "qos")]
        unsafe extern "C" {
            fn OH_QoS_SetThreadQoS(level: i32) -> i32;
        }
        // SAFETY: takes a level by value and changes the calling thread only.
        let result = unsafe { OH_QoS_SetThreadQoS(USER_INTERACTIVE) };
        if result != 0 {
            log::warn!("The system kept this thread's priority ({result})");
        }
    }
}
