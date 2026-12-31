//! System calls newer than the oldest HarmonyOS the app installs on.
//!
//! The loader refuses a library that names a call the system lacks, even one
//! it never makes. So such a call is defined here, and finds the system's own
//! when it is made.

use std::ffi::{c_int, c_void};

/// `OH_TextConfig_SetConsumeKeyEvents` of API 26: winit makes the call only
/// where the system has it (`configure_ime_key_consumption`).
///
/// # Safety
/// As the system's call: `config` is a live `InputMethod_TextConfig`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn OH_TextConfig_SetConsumeKeyEvents(
    config: *mut c_void,
    consume: bool,
) -> c_int {
    /// `IME_ERR_PARAMCHECK`: the caller's "not applied".
    const NOT_APPLIED: c_int = 401;
    type Call = unsafe extern "C" fn(*mut c_void, bool) -> c_int;
    // SAFETY: constant names with their terminators. The library is linked, so
    // this only counts one more use of it; the call's type is the header's.
    unsafe {
        let library = libc::dlopen(c"libohinputmethod.so".as_ptr(), libc::RTLD_NOW);
        if library.is_null() {
            return NOT_APPLIED;
        }
        let call = libc::dlsym(library, c"OH_TextConfig_SetConsumeKeyEvents".as_ptr());
        if call.is_null() {
            return NOT_APPLIED;
        }
        std::mem::transmute::<*mut c_void, Call>(call)(config, consume)
    }
}
