//! Per-call bump allocator for the WebAssembly build.
//!
//! Every exported plugin function starts by calling [`reset`], so one call
//! allocates by moving a pointer forward and never frees. The whole arena is
//! reused by the next call. The engine keeps no allocations between calls (no
//! statics hold heap data), which is what makes the reset safe. Native builds
//! and tests keep the system allocator.

use core::alloc::{GlobalAlloc, Layout};
use core::arch::wasm32;
use core::ptr::null_mut;

const PAGE: usize = 65536;

// Arena bounds. START is 0 until the first allocation, which places the arena
// at the end of the module's initial memory, above the stack and static data.
static mut START: usize = 0;
static mut CUR: usize = 0;
static mut END: usize = 0;

pub struct Bump;

/// Forget every allocation of the previous call.
pub fn reset() {
    unsafe {
        if START != 0 {
            CUR = START;
        }
    }
}

#[inline(never)]
unsafe fn grow(need_end: usize) -> bool {
    unsafe {
        if START == 0 {
            let base = wasm32::memory_size(0) * PAGE;
            START = base;
            CUR = base;
            END = base;
        }
        if need_end > END {
            let pages = (need_end - END).div_ceil(PAGE);
            if wasm32::memory_grow(0, pages) == usize::MAX {
                return false;
            }
            END += pages * PAGE;
        }
        true
    }
}

unsafe impl GlobalAlloc for Bump {
    #[inline(never)]
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        unsafe {
            if START == 0 && !grow(0) {
                return null_mut();
            }
            let ptr = (CUR + layout.align() - 1) & !(layout.align() - 1);
            let end = ptr + layout.size();
            if end > END && !grow(end) {
                return null_mut();
            }
            CUR = end;
            ptr as *mut u8
        }
    }

    #[inline(never)]
    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        // Only the newest allocation can be given back.
        unsafe {
            if ptr as usize + layout.size() == CUR {
                CUR = ptr as usize;
            }
        }
    }

    #[inline(never)]
    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        unsafe {
            // The newest allocation grows or shrinks in place.
            if ptr as usize + layout.size() == CUR {
                let end = ptr as usize + new_size;
                if end > END && !grow(end) {
                    return null_mut();
                }
                CUR = end;
                return ptr;
            }
            let new = self.alloc(Layout::from_size_align_unchecked(new_size, layout.align()));
            if !new.is_null() {
                core::ptr::copy_nonoverlapping(ptr, new, layout.size().min(new_size));
            }
            new
        }
    }
}
