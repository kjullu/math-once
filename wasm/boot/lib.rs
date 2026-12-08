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

#[inline]
fn grow_to(need_end: usize) {
    let cur = wasm32::memory_size(0) * 65536;
    if need_end > cur {
        let pages = (need_end - cur + 65535) / 65536;
        if wasm32::memory_grow(0, pages) == usize::MAX {
            wasm32::unreachable();
        }
    }
}

/// Safe printable-ASCII Base85 alphabet (`#`..`[` = 0..56, `]`..`x` = 57..84),
/// avoiding `"` (34) and `\` (92) so payloads embed cleanly in Typst string literals.
#[inline]
fn b85_val(c: u8) -> u32 {
    if c >= b']' {
        (c - b'#' - 1) as u32
    } else {
        (c - b'#') as u32
    }
}

/// Pure, stateless unpacker: decodes a Base85-encoded LZSS payload to raw bytes.
/// Used once per cold compile to unpack `engine.wasm` (and lazily `fallback.typ`).
#[unsafe(no_mangle)]
pub extern "C" fn unpack(in_len: usize) -> i32 {
    let in_base = 65536usize;
    let comp_base = (in_base + in_len + 15) & !15;
    let max_comp = (in_len / 5) * 4 + 4;
    grow_to(comp_base + max_comp + 16);

    let in_ptr = in_base as *mut u8;
    unsafe {
        wasm_minimal_protocol_write_args_to_buffer(in_ptr);
    }

    let comp_ptr = comp_base as *mut u8;
    let mut ci = 0usize;
    let mut i = 0usize;
    unsafe {
        while i + 5 <= in_len {
            let mut v = b85_val(*in_ptr.add(i));
            v = v * 85 + b85_val(*in_ptr.add(i + 1));
            v = v * 85 + b85_val(*in_ptr.add(i + 2));
            v = v * 85 + b85_val(*in_ptr.add(i + 3));
            v = v * 85 + b85_val(*in_ptr.add(i + 4));
            *comp_ptr.add(ci) = (v >> 24) as u8;
            *comp_ptr.add(ci + 1) = (v >> 16) as u8;
            *comp_ptr.add(ci + 2) = (v >> 8) as u8;
            *comp_ptr.add(ci + 3) = v as u8;
            ci += 4;
            i += 5;
        }
        let rem = in_len - i;
        if rem >= 2 {
            let mut v = 0u32;
            let mut k = 0;
            while k < rem {
                v = v * 85 + b85_val(*in_ptr.add(i + k));
                k += 1;
            }
            while k < 5 {
                v = v * 85 + 84;
                k += 1;
            }
            let out_rem = rem - 1;
            if out_rem >= 1 {
                *comp_ptr.add(ci) = (v >> 24) as u8;
                ci += 1;
            }
            if out_rem >= 2 {
                *comp_ptr.add(ci) = (v >> 16) as u8;
                ci += 1;
            }
            if out_rem >= 3 {
                *comp_ptr.add(ci) = (v >> 8) as u8;
                ci += 1;
            }
        }
    }

    if ci < 4 {
        return 1;
    }
    let out_len = unsafe {
        (*comp_ptr as usize)
            | ((*comp_ptr.add(1) as usize) << 8)
            | ((*comp_ptr.add(2) as usize) << 16)
            | ((*comp_ptr.add(3) as usize) << 24)
    };
    let out_base = (comp_base + ci + 15) & !15;
    grow_to(out_base + out_len + 16);
    let out_ptr = out_base as *mut u8;

    let mut sp = 4usize;
    let mut dp = 0usize;
    unsafe {
        while dp < out_len && sp < ci {
            let flags = *comp_ptr.add(sp);
            sp += 1;
            let mut bit = 0u8;
            while bit < 8 && dp < out_len && sp < ci {
                if (flags & (1 << bit)) == 0 {
                    *out_ptr.add(dp) = *comp_ptr.add(sp);
                    sp += 1;
                    dp += 1;
                } else {
                    let h =
                        (*comp_ptr.add(sp) as usize) | ((*comp_ptr.add(sp + 1) as usize) << 8);
                    sp += 2;
                    let (dist, mlen) = if h == 0xffff {
                        let d = ((*comp_ptr.add(sp) as usize)
                            | ((*comp_ptr.add(sp + 1) as usize) << 8))
                            + 1;
                        let l = (*comp_ptr.add(sp + 2) as usize) + 6;
                        sp += 3;
                        (d, l)
                    } else {
                        let nib = h & 0x0f;
                        let d = (h >> 4) + 1;
                        if nib < 15 {
                            (d, nib + 3)
                        } else {
                            let l = (*comp_ptr.add(sp) as usize) + 18;
                            sp += 1;
                            (d, l)
                        }
                    };
                    if dist >= mlen {
                        core::ptr::copy_nonoverlapping(
                            out_ptr.add(dp - dist),
                            out_ptr.add(dp),
                            mlen,
                        );
                    } else {
                        let mut k = 0usize;
                        while k < mlen {
                            *out_ptr.add(dp + k) = *out_ptr.add(dp - dist + k);
                            k += 1;
                        }
                    }
                    dp += mlen;
                }
                bit += 1;
            }
        }
        wasm_minimal_protocol_send_result_to_host(out_ptr, dp);
    }
    0
}
