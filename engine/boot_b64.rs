#![no_std]
#![no_main]

use core::arch::wasm32;
use core::panic::PanicInfo;

#[panic_handler]
fn panic(_: &PanicInfo) -> ! {
    wasm32::unreachable()
}

#[link(wasm_import_module = "typst_env")]
unsafe extern "C" {
    fn wasm_minimal_protocol_write_args_to_buffer(ptr: *mut u8);
    fn wasm_minimal_protocol_send_result_to_host(ptr: *const u8, len: usize);
}

// ASCII base64 lookup table (128 bytes) for branchless Wasmi decoding.
static LUT: [u8; 128] = {
    let mut t = [0u8; 128];
    let mut i = 0u8;
    while i < 26 {
        t[(b'A' + i) as usize] = i;
        t[(b'a' + i) as usize] = i + 26;
        i += 1;
    }
    let mut d = 0u8;
    while d < 10 {
        t[(b'0' + d) as usize] = d + 52;
        d += 1;
    }
    t[b'+' as usize] = 62;
    t[b'/' as usize] = 63;
    t
};

#[unsafe(no_mangle)]
pub extern "C" fn b64(len: usize) -> i32 {
    if (len & 3) != 0 {
        const ERR: &[u8] = b"math-once boot: base64 input length must be a multiple of 4";
        unsafe {
            wasm_minimal_protocol_send_result_to_host(ERR.as_ptr(), ERR.len());
        }
        return 1;
    }
    let pages = (len + 65535) >> 16;
    let base_page = wasm32::memory_grow(0, pages.max(1));
    if base_page == usize::MAX {
        const ERR: &[u8] = b"math-once boot: failed to grow WebAssembly memory";
        unsafe {
            wasm_minimal_protocol_send_result_to_host(ERR.as_ptr(), ERR.len());
        }
        return 1;
    }
    let ptr = (base_page << 16) as *mut u8;
    let lut = LUT.as_ptr();
    unsafe {
        wasm_minimal_protocol_write_args_to_buffer(ptr);
        if len == 0 {
            wasm_minimal_protocol_send_result_to_host(ptr, 0);
            return 0;
        }
        let body_end = (len & !3) - 4;
        let mut r = ptr as *const u8;
        let end = ptr.add(body_end) as *const u8;
        let mut w = ptr;
        // Hot loop: 2x unrolled (8 chars -> 6 bytes), branchless LUT, no padding checks.
        let end8 = ptr.add(body_end & !7) as *const u8;
        while r < end8 {
            let v0 = ((*lut.add((*r & 127) as usize) as u32) << 18)
                | ((*lut.add((*r.add(1) & 127) as usize) as u32) << 12)
                | ((*lut.add((*r.add(2) & 127) as usize) as u32) << 6)
                | (*lut.add((*r.add(3) & 127) as usize) as u32);
            let v1 = ((*lut.add((*r.add(4) & 127) as usize) as u32) << 18)
                | ((*lut.add((*r.add(5) & 127) as usize) as u32) << 12)
                | ((*lut.add((*r.add(6) & 127) as usize) as u32) << 6)
                | (*lut.add((*r.add(7) & 127) as usize) as u32);
            *w = (v0 >> 16) as u8;
            *w.add(1) = (v0 >> 8) as u8;
            *w.add(2) = v0 as u8;
            *w.add(3) = (v1 >> 16) as u8;
            *w.add(4) = (v1 >> 8) as u8;
            *w.add(5) = v1 as u8;
            r = r.add(8);
            w = w.add(6);
        }
        while r < end {
            let v = ((*lut.add((*r & 127) as usize) as u32) << 18)
                | ((*lut.add((*r.add(1) & 127) as usize) as u32) << 12)
                | ((*lut.add((*r.add(2) & 127) as usize) as u32) << 6)
                | (*lut.add((*r.add(3) & 127) as usize) as u32);
            *w = (v >> 16) as u8;
            *w.add(1) = (v >> 8) as u8;
            *w.add(2) = v as u8;
            r = r.add(4);
            w = w.add(3);
        }
        // Final 4-byte group (handles optional '=' padding).
        let c = *r.add(2);
        let d = *r.add(3);
        let v = ((*lut.add((*r & 127) as usize) as u32) << 18)
            | ((*lut.add((*r.add(1) & 127) as usize) as u32) << 12)
            | ((*lut.add((c & 127) as usize) as u32) << 6)
            | (*lut.add((d & 127) as usize) as u32);
        *w = (v >> 16) as u8;
        w = w.add(1);
        if c != b'=' {
            *w = (v >> 8) as u8;
            w = w.add(1);
        }
        if d != b'=' {
            *w = v as u8;
            w = w.add(1);
        }
        wasm_minimal_protocol_send_result_to_host(ptr, w.offset_from(ptr) as usize);
    }
    0
}
