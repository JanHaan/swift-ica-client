//! Test-only C ABI for the synthetic launch fixture format.
#[path = "../tests/support/mod.rs"]
mod support;

fn compare(input: &[u8]) -> Option<String> {
    let (file, env) = std::str::from_utf8(input).ok()?.split_once('|')?;
    if env.contains('|') {
        return None;
    }
    Some(support::summary(&support::fields(file)?, &support::fields(env)?))
}

/// Returns the number of UTF-8 bytes written (no terminator), or -1 for
/// malformed input, -2 for insufficient space, -3 for a Rust panic.
/// Planner failures are valid fixture summaries. Errors leave output intact.
///
/// # Safety
/// Caller retains both buffers for this call. Non-null pointers must name
/// disjoint allocations readable or writable respectively for the given sizes.
#[no_mangle]
pub unsafe extern "C" fn ica_test_plan(
    input: *const u8,
    len: usize,
    output: *mut u8,
    capacity: usize,
) -> isize {
    if input.is_null() || output.is_null() || len > isize::MAX as usize {
        return -1;
    }
    match std::panic::catch_unwind(|| compare(std::slice::from_raw_parts(input, len))) {
        Ok(Some(text)) if text.len() <= capacity => {
            std::ptr::copy_nonoverlapping(text.as_ptr(), output, text.len());
            text.len() as isize
        }
        Ok(Some(_)) => -2,
        Ok(None) => -1,
        Err(_) => -3,
    }
}
