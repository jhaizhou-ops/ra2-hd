//! Android process memory at atlas build time (docs/en/android.md, "Memory at
//! match start"): the resident size read from `/proc/self/status`, and the
//! allocator's free pages handed back to the kernel.
//!
//! Bionic's allocator (scudo) keeps freed pages in its caches, so a stage
//! that built and freed hundreds of MiB leaves them resident until the
//! process is under pressure. The low-memory killer counts them, so the
//! picture atlas build purges between stages instead of letting the next
//! stage's allocations stack on the last one's freed memory.

// Everything but the status parser is used only on Android; the module
// builds everywhere so the parser's test runs on the host.
#![cfg_attr(
    not(any(target_os = "android", target_os = "ios", target_env = "ohos")),
    allow(dead_code, reason = "only the status parser runs off Android and iOS")
)]

/// `mallopt` options of bionic's `malloc.h`: `M_PURGE` (API 28) releases
/// the allocator's free pages; `M_PURGE_ALL` (API 34) also empties the
/// thread caches. An option a release does not know makes `mallopt` return
/// 0 and change nothing.
#[cfg(target_os = "android")]
const M_PURGE: i32 = -101;
#[cfg(target_os = "android")]
const M_PURGE_ALL: i32 = -102;

#[cfg(target_os = "android")]
unsafe extern "C" {
    fn mallopt(param: i32, value: i32) -> i32;
}

/// Give the allocator's free pages back to the kernel.
#[cfg(target_os = "android")]
pub fn release_free_memory() {
    // SAFETY: `mallopt` takes two integers and keeps no pointer; the options
    // are bionic's documented purge requests.
    unsafe {
        mallopt(M_PURGE_ALL, 0);
        mallopt(M_PURGE, 0);
    }
}

/// HarmonyOS: its musl allocator offers no purge request to make.
#[cfg(target_env = "ohos")]
pub fn release_free_memory() {}

#[cfg(target_os = "ios")]
unsafe extern "C" {
    fn malloc_zone_pressure_relief(zone: *mut std::ffi::c_void, goal: usize) -> usize;
}

/// Give the allocator's free pages back to the kernel: iOS ends an app past
/// its memory limit, and counts the pages the allocator keeps free.
#[cfg(target_os = "ios")]
pub fn release_free_memory() {
    // SAFETY: a null zone asks every malloc zone, and a goal of 0 as much as
    // each can give back; the call keeps no pointer.
    unsafe {
        malloc_zone_pressure_relief(std::ptr::null_mut(), 0);
    }
}

/// `(VmHWM, VmRSS)` in KiB: the process's peak and current resident size.
pub fn resident_kib() -> Option<(u64, u64)> {
    let status = std::fs::read_to_string("/proc/self/status").ok()?;
    parse_status(&status)
}

fn parse_status(status: &str) -> Option<(u64, u64)> {
    let field = |name: &str| -> Option<u64> {
        status
            .lines()
            .find_map(|line| line.strip_prefix(name)?.strip_prefix(':'))?
            .split_whitespace()
            .next()?
            .parse()
            .ok()
    };
    Some((field("VmHWM")?, field("VmRSS")?))
}

/// iOS: log the app's footprint whenever it moves by 64 MiB, from a thread
/// of its own, so the log shows which stage took the memory, and the last
/// reading before the system ends the app past its limit.
#[cfg(target_os = "ios")]
pub fn watch() {
    const STEP: u64 = 64 << 20;
    let _ = std::thread::Builder::new()
        .name("memory watch".into())
        .spawn(|| {
            let mut logged = 0u64;
            loop {
                let (footprint, available) = ios_memory();
                if footprint.abs_diff(logged) >= STEP {
                    log::info!(
                        "Memory: footprint {} MiB (GPU {} MiB, malloc {} MiB), {} MiB more before iOS ends the app",
                        footprint >> 20,
                        gpu_bytes() >> 20,
                        malloc_bytes() >> 20,
                        available >> 20
                    );
                    logged = footprint;
                }
                std::thread::sleep(std::time::Duration::from_millis(250));
            }
        });
}

/// The app's footprint and what iOS lets it take beyond it, in bytes.
#[cfg(target_os = "ios")]
fn ios_memory() -> (u64, u64) {
    unsafe extern "C" {
        fn os_proc_available_memory() -> usize;
        fn mach_task_self() -> u32;
        fn task_info(task: u32, flavor: i32, info: *mut i32, count: *mut u32) -> i32;
    }
    // `TASK_VM_INFO` (22): `task_vm_info_data_t`, whose `phys_footprint` is
    // the 64-bit field at words 36 and 37: nine 64-bit sizes and two ints,
    // then nine more sizes, come before it (`mach/task_info.h`).
    const TASK_VM_INFO: i32 = 22;
    let mut info = [0i32; 128];
    let mut count = info.len() as u32;
    // SAFETY: `info` holds `count` words for the kernel to fill, and the
    // other calls take no arguments.
    let (status, available) = unsafe {
        (
            task_info(mach_task_self(), TASK_VM_INFO, info.as_mut_ptr(), &mut count),
            os_proc_available_memory(),
        )
    };
    let footprint = if status == 0 {
        u64::from(info[36] as u32) | (u64::from(info[37] as u32) << 32)
    } else {
        0
    };
    (footprint, available as u64)
}

/// The bytes of every Metal resource on the system GPU: the renderer's
/// textures and buffers, which the footprint counts.
#[cfg(target_os = "ios")]
fn gpu_bytes() -> u64 {
    use std::ffi::{c_char, c_void};
    #[link(name = "Metal", kind = "framework")]
    unsafe extern "C" {
        fn MTLCreateSystemDefaultDevice() -> *mut c_void;
    }
    unsafe extern "C" {
        fn sel_registerName(name: *const c_char) -> *const c_void;
        fn objc_msgSend();
    }
    // SAFETY: the system device is one object for the process's life, and
    // `currentAllocatedSize` takes no argument and returns an NSUInteger.
    unsafe {
        let device = MTLCreateSystemDefaultDevice();
        if device.is_null() {
            return 0;
        }
        let send: unsafe extern "C" fn(*mut c_void, *const c_void) -> usize =
            std::mem::transmute(objc_msgSend as *const ());
        send(device, sel_registerName(c"currentAllocatedSize".as_ptr())) as u64
    }
}

/// The bytes the allocator has handed out and not had back.
#[cfg(target_os = "ios")]
fn malloc_bytes() -> u64 {
    #[repr(C)]
    #[derive(Default)]
    struct Statistics {
        blocks_in_use: u32,
        size_in_use: usize,
        max_size_in_use: usize,
        size_allocated: usize,
    }
    unsafe extern "C" {
        fn malloc_zone_statistics(zone: *mut std::ffi::c_void, stats: *mut Statistics);
    }
    let mut stats = Statistics::default();
    // SAFETY: a null zone sums every zone into `stats`, which the call fills.
    unsafe { malloc_zone_statistics(std::ptr::null_mut(), &mut stats) };
    stats.size_in_use as u64
}

/// Log the memory iOS counts against the app after `stage`: its footprint,
/// and what it may still take before the system ends it.
#[cfg(target_os = "ios")]
pub fn log_resident(stage: &str) {
    let (footprint, available) = ios_memory();
    log::info!(
        "Memory after {stage}: footprint {} MiB (GPU {} MiB, malloc {} MiB), {} MiB more before iOS ends the app",
        footprint >> 20,
        gpu_bytes() >> 20,
        malloc_bytes() >> 20,
        available >> 20
    );
}

/// Log the peak and current resident size after `stage`.
#[cfg(not(target_os = "ios"))]
pub fn log_resident(stage: &str) {
    match resident_kib() {
        Some((peak, now)) => log::info!(
            "Memory after {stage}: peak (VmHWM) {} MiB, resident (VmRSS) {} MiB",
            peak / 1024,
            now / 1024
        ),
        None => log::info!("Memory after {stage}: /proc/self/status unreadable"),
    }
}

#[cfg(all(test, tests_util))]
mod tests {
    use super::parse_status;

    #[test]
    fn reads_the_peak_and_current_resident_size() {
        let status = "Name:\tvera\nVmPeak:\t 4000000 kB\nVmHWM:\t 3440000 kB\nVmRSS:\t  990000 kB\nThreads:\t12\n";
        assert_eq!(parse_status(status), Some((3_440_000, 990_000)));
        assert_eq!(parse_status("Name:\tvera\n"), None);
    }
}
