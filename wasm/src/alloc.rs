use core::alloc::{GlobalAlloc, Layout};
use core::arch::wasm32;
use core::ptr;

const PAGE_SIZE: usize = 65536;

struct BumpState {
    start: usize,
    cur: usize,
    end: usize,
}

static mut STATE: BumpState = BumpState {
    start: 0,
    cur: 0,
    end: 0,
};

pub struct BumpAlloc;

#[inline]
pub fn arena_reset() {
    unsafe {
        let st = &raw mut STATE;
        (*st).cur = (*st).start;
    }
}

unsafe impl GlobalAlloc for BumpAlloc {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        unsafe {
            let st = &raw mut STATE;
            let align = layout.align().max(1);
            let size = layout.size();
            let mut aligned = ((*st).cur + align - 1) & !(align - 1);
            let mut next = aligned.saturating_add(size);
            if next > (*st).end || (*st).end == 0 {
                let min_bytes = size.saturating_add(align).max(4 * PAGE_SIZE);
                let pages = (min_bytes + PAGE_SIZE - 1) / PAGE_SIZE;
                let prev_pages = wasm32::memory_grow(0, pages);
                if prev_pages == usize::MAX {
                    return ptr::null_mut();
                }
                let base = prev_pages * PAGE_SIZE;
                let new_end = (prev_pages + pages) * PAGE_SIZE;
                if (*st).start == 0 {
                    (*st).start = base;
                    (*st).cur = base;
                    (*st).end = new_end;
                } else if base == (*st).end {
                    (*st).end = new_end;
                } else {
                    (*st).cur = base;
                    (*st).end = new_end;
                }
                aligned = ((*st).cur + align - 1) & !(align - 1);
                next = aligned.saturating_add(size);
                if next > (*st).end {
                    return ptr::null_mut();
                }
            }
            (*st).cur = next;
            aligned as *mut u8
        }
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        unsafe {
            let st = &raw mut STATE;
            let p = ptr as usize;
            let old_size = layout.size();
            if p + old_size == (*st).cur && p.saturating_add(new_size) <= (*st).end {
                (*st).cur = p + new_size;
                return ptr;
            }
            if new_size <= old_size {
                return ptr;
            }
            let new_layout = Layout::from_size_align_unchecked(new_size, layout.align());
            let new_ptr = self.alloc(new_layout);
            if !new_ptr.is_null() {
                ptr::copy_nonoverlapping(ptr, new_ptr, old_size);
            }
            new_ptr
        }
    }
}

#[global_allocator]
static ALLOCATOR: BumpAlloc = BumpAlloc;
