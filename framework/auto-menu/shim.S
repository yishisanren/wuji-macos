// SPDX-License-Identifier: BSD-2-Clause-Patent
// ARM64 dual-boot shim (T29 r2):
//   1. Validate FDT & initrd physical RAM range [RAM_LO, RAM_HI), FDT structure, and v4 #BOOTCONFIG\n checksum.
//   2. Strict bootconfig/bootargs mode check: require androidboot.force_normal_boot="0"; charger/recovery/non-normal/syntax error -> Android.
//   3. Optional Vol+ TLMM GPIO 101 read (ONLY when ENABLE_GPIO=1; default OFF): <=2 reads -> BootShim (MENU).
//   4. silent_boot.mode=forcednonsilent -> BootShim (MACOS).
//   5. Otherwise -> Android (+0x180000).
//   AUTO_MENU (fastboot boot only): replaces 3-5 with a 15 s menu; Vol+ toggles, 4-5 give the default. Unknown device -> Android.
//   AUTO_MENU + AUTO_DAILY (partition too): the same menu; when the 15 s are over it says which system starts, then jumps.
// Default Android path writes no RAM, preserves x0..x3, sp, SCTLR, DAIF, and does 0 MMIO reads unless ENABLE_GPIO=1.
.section .text
#if defined(AUTO_DAILY) && (!defined(AUTO_MENU) || defined(AUTO_DEFAULT_MACOS) || defined(ENABLE_GPIO) || defined(FORCE_MACOS) || defined(FORCE_MENU) || defined(PROBE_GPIO))
#error "AUTO_DAILY is AUTO_MENU without any test default or other mode"
#endif
.equ RAM_LO, 0xC4800000                     // TB324ZC PlatformSec mLow bank containing Kernel/FDT/initrd
.equ RAM_HI, 0xD7800000                     // ends before XBL_Ramdump & TZ_Merged
.macro rbe r, b, o
    ldr \r, [\b, #\o]; rev \r, \r
.endm
// Verify [base, base+len) lies strictly inside [RAM_LO, RAM_HI) with no 64-bit wrap; clobbers x14, x15.
.macro chk_ram base, len, miss
    movz x14, #(RAM_LO >> 16), lsl #16
    movz x15, #(RAM_HI >> 16), lsl #16
    cmp \base, x14; b.lo \miss
    adds x14, \base, \len; b.cs \miss
    cmp x14, x15; b.hi \miss
.endm
// Bounded exact match: [ptr, ptr+len) == asciz literal at \str; clobbers x14, x15, w16, w17.
.macro tok_eq ptr, len, str, miss
    adr x14, \str; mov x15, #0
.Lteq_l_\@:
    cmp x15, \len; b.hs .Lteq_d_\@
    ldrb w16, [\ptr, x15]; ldrb w17, [x14, x15]
    cbz w17, \miss
    cmp w16, w17; b.ne \miss
    add x15, x15, #1; b .Lteq_l_\@
.Lteq_d_\@:
    ldrb w17, [x14, x15]; cbnz w17, \miss
.endm
// Bounded prefix match: [ptr, ptr+len) starts with asciz literal at \str; on match x15 = prefix len.
.macro tok_pfx ptr, len, str, miss
    adr x14, \str; mov x15, #0
.Ltpfx_l_\@:
    ldrb w17, [x14, x15]; cbz w17, .Ltpfx_d_\@
    cmp x15, \len; b.hs \miss
    ldrb w16, [\ptr, x15]; cmp w16, w17; b.ne \miss
    add x15, x15, #1; b .Ltpfx_l_\@
.Ltpfx_d_\@:
.endm
// Bounded FDT string match: NUL-terminated string at [x7 + off] within [x7, x7+x8) == \str.
.macro fdt_streq off, str, miss
    adr x14, \str; mov x15, #0
.Lfstr_l_\@:
    add x16, \off, x15; cmp x16, x8; b.hs \miss
    ldrb w16, [x7, x16]; ldrb w17, [x14, x15]
    cmp w16, w17; b.ne \miss
    add x15, x15, #1; cbnz w17, .Lfstr_l_\@
.endm
#if defined(AUTO_MENU)
// 32bpp portrait panel; one screen fits in the splash region and the band fits in one screen.
.equ FB_PA, 0xFC800000
.equ FB_LEN, 0x02B00000
.equ FB_W, 1600
.equ FB_H, 2560
.equ FB_STRIDE, (FB_W * 4)
.equ AM_SCALE, 12                           // 3 stp per font pixel below
.equ AM_COLS, 20
.equ AM_ROWS, 4
.equ AM_CELL_BYTES, (6 * AM_SCALE * 4)
.equ AM_ROW_BYTES, (9 * AM_SCALE * FB_STRIDE)
.equ AM_X, 80
.equ AM_Y, 1064
.equ AM_BAND, (FB_PA + AM_Y * FB_STRIDE + AM_X * 4)
.if (AM_X + AM_COLS * 6 * AM_SCALE > FB_W) || (AM_Y + AM_ROWS * 9 * AM_SCALE > FB_H) || (FB_H * FB_STRIDE > FB_LEN) || (AM_BAND & 15)
.error "text band leaves the screen, the splash region or 16-byte alignment"
.endif
.equ AM_HZ, 19200000
.equ AM_SECONDS, 15
.equ AM_TICK, (AM_HZ / 1000)
.equ AM_DEBOUNCE, (AM_HZ / 20)
.equ AM_SPIN, 0x400000                       // counter reads per 1 ms tick before it counts as stopped: > 8 ms at 2 ns per read
.macro mov32 r, v
    movz \r, #((\v) & 0xffff); movk \r, #((\v) >> 16), lsl #16
.endm
// Identity bits in w22. Every one is required, and one contradicting value anywhere (ID_ODD) is enough to refuse.
.equ ID_SHIFT, 9
.equ ID_MODEL, 0x200
.equ ID_COMPAT, 0x400
.equ ID_BOARD, 0x800
.equ ID_MSM, 0x1000
.equ ID_AC, 0x2000                          // root; << 2 for /reserved-memory
.equ ID_SC, 0x4000                          // root; << 2 for /reserved-memory
.equ ID_SPLASH, 0x20000
.equ ID_ODD, 0x40000
// The property at x5, length x11, starts with the string \str and its NUL; on match x15 = length without the NUL.
.macro prop_str str, miss
    tok_pfx x5, x11, \str, \miss
    cmp x15, x11; b.hs \miss
    ldrb w16, [x5, x15]; cbnz w16, \miss
.endm
#endif
// Byte-by-byte LE u32 read (safe with MMU off regardless of alignment).
.macro rle32 dst, base, off
    ldrb w14, [\base, #\off]
    ldrb w15, [\base, #(\off + 1)]; orr w14, w14, w15, lsl #8
    ldrb w15, [\base, #(\off + 2)]; orr w14, w14, w15, lsl #16
    ldrb w15, [\base, #(\off + 3)]; orr \dst, w14, w15, lsl #24
.endm

_head:  nop; b _start                       // 0x00..0x07: no MZ, jump past hdr + desc
        .quad   0, 0, 0xa                   // 0x08..0x1f: text_offset, image_size, flags
#if defined(FORCE_MACOS)
        .ascii  "FRCMACOSTESTONLYNOFLASH!"
#elif defined(FORCE_MENU)
        .ascii  "FRCMENUTESTONLYNOFLASH!!"
#elif defined(PROBE_GPIO)
        .ascii  "PROBEGPIOTESTONLYNOFLASH"
#elif defined(AUTO_DAILY)
        .ascii  "WUJI_AUTO_DAILY\0\0\0\0\0\0\0\0\0"
#elif defined(AUTO_DEFAULT_MACOS)
        .ascii  "AUTODMACTESTONLYNOFLASH!"
#elif defined(AUTO_MENU)
        .ascii  "AUTOMENUTESTONLYNOFLASH!"
#else
        .quad   0, 0, 0
#endif
        .ascii  "ARM\x64"; .long 0          // 0x38..0x3f: ARM64 magic, res5
        .org    0x0e0
_probe: .space  16, 0                       // 0x0e0..0x0ef: GPIO probe output (PA 0xC78800E0)
        .org    0x100
_desc:  .space  64, 0                       // 0x100..0x13f: WUJIFAT1 descriptor (PA 0xC7880100)
        .org    0x140
_start:
#if defined(FORCE_MACOS)
        b       _go_macos
#elif defined(FORCE_MENU)
        b       _go_menu
#elif defined(PROBE_GPIO)
        movz    x11, #0x5000
        movk    x11, #0x0f16, lsl #16       // TLMM GPIO 101 PA 0x0F165000
        ldr     w6, [x11]
        mov     w7, #-1
        mov     w8, #0
        tst     w6, #0x3c; b.ne .Lp_store
        tbnz    w6, #9, .Lp_store
        ldr     w7, [x11, #4]
        mov     w8, #1
        tbnz    w7, #0, .Lp_store
        mov     w8, #3
.Lp_store:
        adr     x4, _probe
        movz    w5, #0x4f47; movk w5, #0x5049, lsl #16 // magic "GIOP"
        str     w5, [x4, #0x00]
        str     w6, [x4, #0x04]
        str     w7, [x4, #0x08]
        str     w8, [x4, #0x0c]
        dc      civac, x4
        b       _go_probe
#else
        // ---- Step 1: Validate FDT RAM bounds & header before any dereference ----
        cbz x0, _go_android; tst x0, #7; b.ne _go_android
        chk_ram x0, #40, _go_android
        rbe w4, x0, 0; movz w5, #0xfeed; movk w5, #0xd00d, lsl #16
        cmp w4, w5; b.ne _go_android
        rbe w4, x0, 4; cmp w4, #40; b.lo _go_android
        movz w5, #0x20, lsl #16; cmp w4, w5; b.hi _go_android
        chk_ram x0, x4, _go_android
        rbe w5, x0, 20; cmp w5, #17; b.lo _go_android
        rbe w5, x0, 24; cmp w5, #17; b.hi _go_android
        rbe w5, x0, 8; rbe w6, x0, 36
        orr w11, w5, w6; tst w11, #3; b.ne _go_android
        cmp w5, #40; b.lo _go_android; cbz w6, _go_android
        add x11, x5, x6; cmp x11, x4; b.hi _go_android
        add x5, x0, x5; add x6, x5, x6
        rbe w7, x0, 12; rbe w8, x0, 32
        cmp w7, #40; b.lo _go_android
        add x11, x7, x8; cmp x11, x4; b.hi _go_android
        add x7, x0, x7
        mov w9, #0; mov x20, #0; mov x21, #0; mov w22, #0

        // ---- Walk FDT structure completely to FDT_END ----
.Ltok:  cmp x5, x6; b.hs _go_android
        ldr w4, [x5], #4; rev w4, w4
        cmp w4, #4; b.eq .Ltok
        cmp w4, #9; b.eq .Lfdt_end
        cmp w4, #1; b.eq .Lbegin
        cmp w4, #2; b.eq .Lend
        cmp w4, #3; b.ne _go_android
        add x13, x5, #8; cmp x13, x6; b.hi _go_android
        rbe w11, x5, 0; rbe w12, x5, 4; add x5, x5, #8
        add x14, x11, #3; bic x14, x14, #3
        adds x13, x5, x14; b.cs _go_android; cmp x13, x6; b.hi _go_android
#if defined(AUTO_MENU)
        // Only note the device here, the mode check stays as it is.
        cmp w9, #1; b.eq .Lid_root
        cmp w9, #2; b.eq .Lid_resv
        cmp w9, #3; b.ne .Lid_done; tbz w22, #8, .Lid_done
        fdt_streq x12, _s_reg, .Lid_done
        cmp w11, #16; b.ne .Lid_odd
        rbe w14, x5, 0; cbnz w14, .Lid_odd; rbe w14, x5, 8; cbnz w14, .Lid_odd
        rbe w14, x5, 4; mov32 w16, FB_PA; cmp w14, w16; b.ne .Lid_odd
        rbe w14, x5, 12; mov32 w16, FB_LEN; cmp w14, w16; b.ne .Lid_odd
        orr w22, w22, #ID_SPLASH; b .Lid_done
.Lid_root:
        fdt_streq x12, _s_model, 1f
        prop_str _s_model_v, .Lid_odd
        add x15, x15, #1; cmp x15, x11; b.ne .Lid_odd
        orr w22, w22, #ID_MODEL; b .Lid_done
1:      fdt_streq x12, _s_compat, 1f
        prop_str _s_compat_v, .Lid_odd      // the first string; more may follow
        orr w22, w22, #ID_COMPAT; b .Lid_done
1:      fdt_streq x12, _s_boardid, 1f
        cmp w11, #8; b.ne .Lid_odd
        rbe w14, x5, 0; mov32 w16, 0x0002000b; cmp w14, w16; b.ne .Lid_odd
        rbe w14, x5, 4; cbnz w14, .Lid_odd
        orr w22, w22, #ID_BOARD; b .Lid_done
1:      fdt_streq x12, _s_msmid, .Lid_cells
        cmp w11, #96; b.ne .Lid_odd
        rbe w14, x5, 0; cmp w14, #0x2d3; b.ne .Lid_odd
        rbe w14, x5, 4; mov32 w16, 0x00030000; cmp w14, w16; b.ne .Lid_odd
        orr w22, w22, #ID_MSM; b .Lid_done
.Lid_resv:
        tbz w22, #7, .Lid_done
.Lid_cells:
        mov w25, #ID_AC
        fdt_streq x12, _s_acells, 1f
        b 2f
1:      mov w25, #ID_SC
        fdt_streq x12, _s_scells, .Lid_done
2:      cmp w11, #4; b.ne .Lid_odd
        rbe w14, x5, 0; cmp w14, #2; b.ne .Lid_odd
        cmp w9, #1; b.eq 1f; lsl w25, w25, #2
1:      orr w22, w22, w25; b .Lid_done
.Lid_odd:
        orr w22, w22, #ID_ODD
.Lid_done:
#endif
        tbz w22, #0, .Lnextp; cmp w9, #2; b.ne .Lnextp

        fdt_streq x12, _s_bootargs, .Lchk_is
        cbz x11, _go_android
        orr w22, w22, #2                    // have_bootargs
        add x23, x5, x11; mov x10, x5
.Lba_ws:
        cmp x10, x23; b.hs _go_android
        ldrb w16, [x10]; cbz w16, .Lnextp
        cmp w16, #' '; b.hi .Lba_word
        add x10, x10, #1; b .Lba_ws
.Lba_word:
        mov x24, x10
.Lba_we:
        cmp x10, x23; b.hs _go_android
        ldrb w16, [x10]; cmp w16, #' '; b.ls .Lba_got
        add x10, x10, #1; b .Lba_we
.Lba_got:
        sub x25, x10, x24
        tok_eq  x24, x25, _s_bootcfg, 1f
        orr w22, w22, #0x20; b .Lba_ws      // want_bootconfig
1:      tok_eq  x24, x25, _s_needle, 2f
        orr w22, w22, #0x10; b .Lba_ws      // saw_forcednonsilent
2:      tok_pfx x24, x25, _s_offchg, 3f
        add x26, x24, x15; sub x27, x25, x15
        tok_eq  x26, x27, _s_zero, _go_android // offmode.charge!=0 -> Android
        b       .Lba_ws
3:      tok_pfx x24, x25, _s_abmode, 4f
        add x26, x24, x15; sub x27, x25, x15
        tok_eq  x26, x27, _s_normal, _go_android
        b       .Lba_ws
4:      tok_pfx x24, x25, _s_ufsmode, 5f
        add x26, x24, x15; sub x27, x25, x15
        tok_eq  x26, x27, _s_normal, _go_android
        b       .Lba_ws
5:      tok_pfx x24, x25, _s_fnb, .Lba_ws
        add x26, x24, x15; sub x27, x25, x15
        tok_eq  x26, x27, _s_zero, _go_android
        b       .Lba_ws

.Lchk_is:
        fdt_streq x12, _s_initrd_s, .Lchk_ie
        cmp w11, #4; b.eq 1f; cmp w11, #8; b.ne _go_android
        rbe w14, x5, 0; rbe w15, x5, 4; orr x20, x15, x14, lsl #32; b 2f
1:      rbe w20, x5, 0
2:      orr w22, w22, #4; b .Lnextp

.Lchk_ie:
        fdt_streq x12, _s_initrd_e, .Lnextp
        cmp w11, #4; b.eq 1f; cmp w11, #8; b.ne _go_android
        rbe w14, x5, 0; rbe w15, x5, 4; orr x21, x15, x14, lsl #32; b 2f
1:      rbe w21, x5, 0
2:      orr w22, w22, #8

.Lnextp:mov x5, x13; b .Ltok

.Lbegin:mov x12, x5
1:      cmp x5, x6; b.hs _go_android
        ldrb w11, [x5], #1; cbnz w11, 1b
        sub x25, x5, x12; sub x25, x25, #1
        add x5, x5, #3; bic x5, x5, #3
        cmp w9, #1; b.ne 2f
        tok_eq  x12, x25, _s_chosen, 2f
        orr w22, w22, #1
#if defined(AUTO_MENU)
2:      cmp w9, #1; b.ne 1f
        tok_eq  x12, x25, _s_resv, 1f
        orr w22, w22, #0x80                 // in /reserved-memory
1:      tbz w22, #7, 2f; cmp w9, #2; b.ne 2f
        tok_pfx x12, x25, _s_splash, 2f
        cmp x15, x25; b.eq 1f
        ldrb w16, [x12, x15]; cmp w16, #'@'; b.ne 2f
        tok_eq  x12, x25, _s_splash_at, 3f
1:      orr w22, w22, #0x100; b 2f          // in its splash_region
3:      orr w22, w22, #ID_ODD               // at another address
#endif
2:      add w9, w9, #1; b .Ltok

.Lend:  cbz w9, _go_android
#if defined(AUTO_MENU)
        cmp w9, #3; b.ne 1f; bic w22, w22, #0x100
1:      cmp w9, #2; b.ne 1f; bic w22, w22, #0x80
1:
#endif
        cmp w9, #2; b.ne 1f
        bic w22, w22, #1
1:      sub w9, w9, #1; b .Ltok

.Lfdt_end:
        cbnz w9, _go_android
        // Require bootargs + bootconfig + both initrd bounds (v4 normal boot always carries them)
        mov w12, #0x2e; and w11, w22, w12
        cmp w11, w12; b.ne _go_android
        cmp x21, x20; b.ls _go_android
        sub x11, x21, x20                   // initrd_len
        chk_ram x20, x11, _go_android       // verify initrd inside [RAM_LO, RAM_HI) before read
        cmp x11, #20; b.lo _go_android
        sub x10, x21, #12; mov x12, #12
        tok_eq x10, x12, _s_bcmagic, _go_android
        sub x10, x21, #20
        rle32 w12, x10, 0                   // bc_size
        rle32 w13, x10, 4                   // bc_csum
        cbz w12, _go_android
        movz w14, #0x8000; cmp w12, w14; b.hi _go_android
        add x14, x12, #20; cmp x14, x11; b.hi _go_android
        sub x5, x10, x12; mov x6, x10       // [x5, x6) = bootconfig bytes
        mov x14, x5; mov w15, #0
.Lbc_sum:
        cmp x14, x6; b.hs .Lbc_sum_done
        ldrb w16, [x14], #1; add w15, w15, w16; b .Lbc_sum
.Lbc_sum_done:
        cmp w15, w13; b.ne _go_android

        // ---- Strict bootconfig parser: only flat key = val / "val"; any bad syntax -> Android ----
.Lbc_ws:
        cmp x5, x6; b.hs .Lmode_ok
        ldrb w16, [x5]
        cbz w16, .Lmode_ok; cmp w16, #' '; b.ls 1f
        cmp w16, #';'; b.eq 1f
        cmp w16, #'#'; b.ne .Lbc_key
.Lbc_cmt:
        cmp x5, x6; b.hs .Lmode_ok
        ldrb w16, [x5], #1; cmp w16, #10; b.ne .Lbc_cmt; b .Lbc_ws
1:      add x5, x5, #1; b .Lbc_ws

.Lbc_key:
        mov x24, x5
3:      cmp x5, x6; b.hs _go_android        // key without '=' -> Android
        ldrb w16, [x5]
        cmp w16, #'='; b.eq 4f
        cmp w16, #' '; b.eq 4f; cmp w16, #9; b.eq 4f
        cmp w16, #' '; b.lo _go_android     // newline/ctrl before '=' -> Android
        cmp w16, #'{'; b.eq _go_android; cmp w16, #'}'; b.eq _go_android
        cmp w16, #';'; b.eq _go_android; cmp w16, #'#'; b.eq _go_android
        cmp w16, #'"'; b.eq _go_android; cmp w16, #39; b.eq _go_android
        cmp w16, #'+'; b.eq _go_android; cmp w16, #':'; b.eq _go_android
        add x5, x5, #1; b 3b
4:      sub x25, x5, x24; cbz x25, _go_android
5:      cmp x5, x6; b.hs _go_android
        ldrb w16, [x5]
        cmp w16, #' '; b.eq 6f; cmp w16, #9; b.ne 7f
6:      add x5, x5, #1; b 5b
7:      cmp w16, #'='; b.ne _go_android     // missing '=' or group '{' -> Android
        add x5, x5, #1
8:      cmp x5, x6; b.hs _go_android
        ldrb w16, [x5]
        cmp w16, #' '; b.eq 9f; cmp w16, #9; b.ne .Lbc_val
9:      add x5, x5, #1; b 8b

.Lbc_val:
        cmp w16, #'"'; b.eq .Lbc_qval
        cmp w16, #39; b.eq .Lbc_qval
        mov x12, x5
1:      cmp x5, x6; b.hs 2f
        ldrb w16, [x5]
        cmp w16, #' '; b.ls 2f
        cmp w16, #';'; b.eq 2f; cmp w16, #'#'; b.eq 2f
        cmp w16, #'{'; b.eq _go_android; cmp w16, #'}'; b.eq _go_android
        cmp w16, #'"'; b.eq _go_android; cmp w16, #39; b.eq _go_android
        add x5, x5, #1; b 1b
2:      sub x13, x5, x12; cbz x13, _go_android; b .Lbc_trail

.Lbc_qval:
        mov w17, w16
        add x5, x5, #1; mov x12, x5
1:      cmp x5, x6; b.hs _go_android        // unclosed quote -> Android
        ldrb w16, [x5]
        cmp w16, w17; b.eq 2f
        cbz w16, _go_android; cmp w16, #10; b.eq _go_android; cmp w16, #13; b.eq _go_android
        add x5, x5, #1; b 1b
2:      sub x13, x5, x12; add x5, x5, #1    // consume closing quote

.Lbc_trail:
        cmp x5, x6; b.hs .Lbc_chk
        ldrb w16, [x5]
        cmp w16, #' '; b.eq 1f; cmp w16, #9; b.eq 1f
        cbz w16, .Lbc_chk; cmp w16, #10; b.eq .Lbc_chk; cmp w16, #13; b.eq .Lbc_chk
        cmp w16, #';'; b.eq .Lbc_chk; cmp w16, #'#'; b.eq .Lbc_chk
        b _go_android                       // unexpected trailing token on line
1:      add x5, x5, #1; b .Lbc_trail

.Lbc_chk:
        tok_eq x24, x25, _s_offchg_k, 1f
        tok_eq x12, x13, _s_zero, _go_android // offmode.charge != 0 -> Android
        b      .Lbc_ws
1:      tok_eq x24, x25, _s_abmode_k, 2f
        tok_eq x12, x13, _s_normal, _go_android
        b      .Lbc_ws
2:      tok_eq x24, x25, _s_ufsmode_k, 3f
        tok_eq x12, x13, _s_normal, _go_android
        b      .Lbc_ws
3:      tok_eq x24, x25, _s_fnb_k, .Lbc_ws
        tok_eq x12, x13, _s_zero, _go_android // force_normal_boot != "0" -> Android
        orr    w22, w22, #0x40              // saw_force_normal_boot_zero
        b      .Lbc_ws

.Lmode_ok:
        tbz     w22, #6, _go_android        // missing androidboot.force_normal_boot="0" -> Android
#if defined(AUTO_MENU)
        // ---- Auto menu: Vol+ toggles, after 15 s the highlighted system starts. State lives in registers. ----
        // w19 mark, w20 highlighted (0 Android, 1 macOS), x21 window start, x23 last tick, x24 last key edge,
        // w25 key level (1 released), w26 armed by a stable release, w27 rows to draw (row 0 = bit 31), w28 seconds left (0: handover),
        // w22 next cell of the row being drawn (its mode flags are used up by then)
        lsr     w12, w22, #ID_SHIFT; and w12, w12, #0x3ff
        cmp     w12, #0x1ff; b.ne _go_android // unknown device or display: whatever the mark or the test default says
        lsr     w19, w22, #4; and w19, w19, #1
        mov     w20, w19
        mrs     x12, cntfrq_el0; mov32 x13, AM_HZ
        cmp     x12, x13; b.ne .Lam_go
        movz    x11, #0x5000
        movk    x11, #0x0f16, lsl #16
        ldr     w12, [x11]
        tst     w12, #0x3c; b.ne .Lam_go
        tbnz    w12, #9, .Lam_go
        isb; mrs x21, cntvct_el0
        mov     x23, x21; mov x24, x21
        mov     w25, #2; mov w26, #0
        movz    w27, #0xf000, lsl #16; mov w28, #AM_SECONDS
        mov     w22, #0
#if defined(AUTO_DEFAULT_MACOS)
        mov     w20, #1                     // the test default needs every check; a bad counter still falls back to the mark
#endif
        b       .Lam_tick                   // draw nothing before the counter has moved

.Lam_draw:                                  // one character per tick: drawing must not hide a short press
        cbz     w27, .Lam_tick
        clz     w4, w27
        mov32   w13, 0xff0e182c
        cmp     w4, w20; b.ne 1f            // rows 0 and 1 are the two systems
        mov32   w13, 0xff1c69c3
1:      mov32   w14, 0xfff5f5f5
        orr     x13, x13, x13, lsl #32; orr x14, x14, x14, lsl #32
        mov32   x5, AM_BAND; mov32 x6, AM_ROW_BYTES; madd x5, x4, x6, x5
        mov     w7, #AM_CELL_BYTES; madd x5, x22, x7, x5
        adr     x6, _am_text; mov w7, #AM_COLS; madd x6, x4, x7, x6
#if defined(AUTO_DAILY)
        cbnz    w28, 1f; cmp w4, #2; b.lo 1f // handover: rows 2 and 3 are the next pair, or the one after for macOS
        add     x6, x6, #(2 * AM_COLS); cbz w20, 1f
        add     x6, x6, #(2 * AM_COLS)
1:
#endif
        ldrb    w8, [x6, x22]
        cmp     w8, #'>'; b.ne 1f
        cmp     w4, w20; b.eq 3f
        mov     w8, #' '; b 3f
1:      cmp     w8, #'#'; b.ne 2f           // tens
        mov     w8, #' '; cmp w28, #10; b.lo 3f
        mov     w8, #'1'; b 3f
2:      cmp     w8, #'$'; b.ne 3f           // units
        add     w8, w28, #'0'; cmp w28, #10; b.lo 3f
        sub     w8, w8, #10
3:      adr     x9, _am_map; mov w10, #(_am_map_end - _am_map - 1)
1:      ldrb    w12, [x9, x10]; cmp w12, w8; b.eq 2f
        subs    w10, w10, #1; b.ne 1b       // unknown -> 0, the space
2:      adr     x9, _am_font; lsl x12, x10, #3; sub x12, x12, x10; add x9, x9, x12
        mov     w10, #0
.Lam_fy:
        mov     w12, #0; cbz w10, 1f
        cmp     w10, #8; b.eq 1f
        ldrb    w12, [x9], #1
1:      mov     w16, #AM_SCALE
.Lam_sy:
        lsl     w29, w12, #1; mov w17, #6
.Lam_px:
        mov     x30, x13; tbz w29, #5, 1f
        mov     x30, x14
1:      lsl     w29, w29, #1
        stp     x30, x30, [x5], #16; stp x30, x30, [x5], #16; stp x30, x30, [x5], #16
        subs    w17, w17, #1; b.ne .Lam_px
        add     x5, x5, #4096; add x5, x5, #(FB_STRIDE - AM_CELL_BYTES - 4096)
        subs    w16, w16, #1; b.ne .Lam_sy
        add     w10, w10, #1; cmp w10, #9; b.ne .Lam_fy
        add     w22, w22, #1; cmp w22, #AM_COLS; b.ne .Lam_tick
        mov     w22, #0                     // row done
        movz    w5, #0x8000, lsl #16; lsr w5, w5, w4; bic w27, w27, w5

.Lam_tick:
#if defined(AUTO_DAILY)
        cbz     w28, .Lam_last
#endif
        mov     w5, #AM_TICK; mov32 x13, AM_HZ
        movz    w10, #(AM_SPIN >> 16), lsl #16 // gives up on a counter that stands still
1:      isb; mrs x9, cntvct_el0
        sub     x12, x9, x23; cmp x12, x5; b.hs 2f
        subs    w10, w10, #1; b.ne 1b
        b       .Lam_bad
2:      cmp     x12, x13; b.hi .Lam_bad     // ran backwards, or jumped by more than a second
        mov     x23, x9
        sub     x12, x9, x21; udiv x12, x12, x13
        cmp     x12, #AM_SECONDS; b.hs .Lam_end
        mov     w8, #AM_SECONDS; sub w12, w8, w12
        cmp     w12, w28; b.eq 3f
        mov     w28, w12; orr w27, w27, #0x20000000
        mov     w22, #0                     // the picture changed: start the row again
3:      ldr     w12, [x11, #4]; and w12, w12, #1
        cmp     w12, w25; b.eq 4f
        mov     w25, w12; mov x24, x9; b .Lam_draw
4:      mov32   x6, AM_DEBOUNCE
        sub     x12, x9, x24; cmp x12, x6; b.lo .Lam_draw
        cbz     w25, 5f
        mov     w26, #1; b .Lam_draw
5:      cbz     w26, .Lam_draw              // held since power-on, or already counted
        mov     w26, #0; eor w20, w20, #1; orr w27, w27, #0xc0000000
        mov     w22, #0; b .Lam_draw
#if defined(AUTO_DAILY)
.Lam_end:                                   // w20 is final: draw all four rows once more, without the clock or the key
        mov     w28, #0; mov w22, #0
        movz    w27, #0xf000, lsl #16
.Lam_last:
        cbnz    w27, .Lam_draw
        dsb     sy; b .Lam_go
#else
.equ .Lam_end, .Lam_go
#endif
.Lam_bad:
        mov     w20, w19
.Lam_go:
        cbnz    w20, _go_macos
#else
#if defined(ENABLE_GPIO) && (ENABLE_GPIO != 0)
        // ---- Step 3: Vol+ TLMM GPIO 101 (<=2 MMIO reads; FUNC=0, OE=0, IN=0) ----
        movz    x11, #0x5000
        movk    x11, #0x0f16, lsl #16
        ldr     w12, [x11]
        tst     w12, #0x3c; b.ne .Lno_volup
        tbnz    w12, #9, .Lno_volup
        ldr     w12, [x11, #4]
        tbz     w12, #0, _go_menu
.Lno_volup:
#endif
        tbnz    w22, #4, _go_macos
#endif
#endif

_go_android: b  _head + 0x180000
#if defined(PROBE_GPIO)
_go_probe:
        movz    w5, #0x5047; movk w5, #0x4f49, lsl #16 // 0x4F495047 ("GPIO")
        b       _go_uefi
#endif
#if defined(FORCE_MENU) || (defined(ENABLE_GPIO) && (ENABLE_GPIO != 0))
_go_menu:
        movz    w5, #0x454d; movk w5, #0x554e, lsl #16 // 0x554E454D ("MENU")
        b       _go_uefi
#endif
_go_macos:
        movz    w5, #0x584d; movk w5, #0x4f53, lsl #16 // 0x4F53584D ("MXSO")
_go_uefi:
        adr     x4, _desc
        str     w5, [x4, #0x0c]; str x0, [x4, #0x30]
        add     x5, x4, #0x30; dc civac, x4; dc civac, x5
        dsb     sy; isb; b _head + 0x2860000

_s_chosen:    .asciz "chosen"
_s_bootargs:  .asciz "bootargs"
_s_initrd_s:  .asciz "linux,initrd-start"
_s_initrd_e:  .asciz "linux,initrd-end"
_s_bootcfg:   .asciz "bootconfig"
_s_needle:    .asciz "silent_boot.mode=forcednonsilent"
_s_offchg:    .asciz "offmode.charge="
_s_offchg_k:  .asciz "offmode.charge"
_s_abmode:    .asciz "androidboot.mode="
_s_abmode_k:  .asciz "androidboot.mode"
_s_ufsmode:   .asciz "ufsffu.boot_mode="
_s_ufsmode_k: .asciz "ufsffu.boot_mode"
_s_fnb:       .asciz "androidboot.force_normal_boot="
_s_fnb_k:     .asciz "androidboot.force_normal_boot"
_s_normal:    .asciz "normal"
_s_zero:      .asciz "0"
_s_bcmagic:   .ascii "#BOOTCONFIG\n"
              .byte 0
#if defined(AUTO_MENU)
_s_model:     .asciz "model"
_s_model_v:   .asciz "Qualcomm Technologies, Inc. Canoe QRD + ST54L + Pandeiro"
_s_compat:    .asciz "compatible"
_s_compat_v:  .asciz "qcom,canoe-qrd"
_s_boardid:   .asciz "qcom,board-id"
_s_msmid:     .asciz "qcom,msm-id"
_s_acells:    .asciz "#address-cells"
_s_scells:    .asciz "#size-cells"
_s_resv:      .asciz "reserved-memory"
_s_splash:    .asciz "splash_region"
_s_splash_at: .asciz "splash_region@fc800000"
_s_reg:       .asciz "reg"
// AM_COLS characters per row. '>' shows on the highlighted row only; '#' and '$' are the seconds.
_am_text:
              .ascii " > Android          "
              .ascii " > macOS            "
              .ascii " Starting in #$ s   "
              .ascii " Volume + to switch "
#if defined(AUTO_DAILY)
              .ascii " Booting Android... "
              .ascii "                    "
              .ascii " Booting macOS...   "
              .ascii "                    "
#endif
_am_map:      .ascii " 0123456789+>AOSVacdeghilmnorstuw"
#if defined(AUTO_DAILY)
              .ascii "B."
#endif
_am_map_end:
// 5x7 glyphs of WujiBootMenu.h, in _am_map order
_am_font:
              .byte 0,0,0,0,0,0,0  // space
              .byte 14,17,19,21,25,17,14  // 0
              .byte 4,12,4,4,4,4,14  // 1
              .byte 14,17,1,6,8,16,31  // 2
              .byte 14,17,1,6,1,17,14  // 3
              .byte 2,6,10,18,31,2,2  // 4
              .byte 31,16,30,1,1,17,14  // 5
              .byte 6,8,16,30,17,17,14  // 6
              .byte 31,1,2,4,8,8,8  // 7
              .byte 14,17,17,14,17,17,14  // 8
              .byte 14,17,17,15,1,2,12  // 9
              .byte 0,4,4,31,4,4,0  // +
              .byte 0,16,8,4,8,16,0  // >
              .byte 14,17,17,31,17,17,17  // A
              .byte 14,17,17,17,17,17,14  // O
              .byte 15,16,16,14,1,1,30  // S
              .byte 17,17,17,17,17,10,4  // V
              .byte 0,0,14,1,15,17,15  // a
              .byte 0,0,14,16,16,16,14  // c
              .byte 1,1,15,17,17,17,15  // d
              .byte 0,0,14,17,31,16,14  // e
              .byte 0,15,17,17,15,1,14  // g
              .byte 16,16,30,17,17,17,17  // h
              .byte 4,0,12,4,4,4,14  // i
              .byte 12,4,4,4,4,4,14  // l
              .byte 0,0,26,21,21,21,17  // m
              .byte 0,0,30,17,17,17,17  // n
              .byte 0,0,14,17,17,17,14  // o
              .byte 0,0,22,24,16,16,16  // r
              .byte 0,0,15,16,14,1,30  // s
              .byte 8,8,28,8,8,9,6  // t
              .byte 0,0,17,17,17,19,13  // u
              .byte 0,0,17,17,21,21,10  // w
#if defined(AUTO_DAILY)
              .byte 30,17,17,30,17,17,30  // B
              .byte 0,0,0,0,0,4,4  // .
#endif
#endif
