# 2026-12-07: HW check design point (`TAG_HW` mode), first measurement

## Configuration

- Hardware: same bitstream as [2026-12-07_hw-check_read-write.md](2026-12-07_hw-check_read-write.md)
  (read + write checkers, BRAM tag table, AXI-Lite control port). XSA `software/platform/hw/hw_rw_check.xsa`.
- Software: `sw_basline`, `-O2`, built with `TAG_HW` and `TAG_HW_CTRL` in `USER_COMPILE_DEFINITIONS`
  (`src/UserConfig.cmake`). `TAG_HW_CTRL` has no value there, so GCC defines it as 1 = enforce.
  - `HEAP_SIZE` = 4 MB (the range the engine checks).
  - `set_tags` / `mem_tag` go through the tag window (one AXI-Lite access per granule). No `tag_tbl_entries`.
  - No SW check, no strip: tagged pointers are dereferenced directly, and the engine checks them.
  - The allocator reaches chunk headers through pointers tagged 15 (`header_tag()`), the same tag as the
    header granule, so its own accesses pass the check. `free_list` holds only tag-15 pointers.
  - `mem_init` clears the whole window (256K writes), then sets CTRL = `TAG_HW_CTRL`.
  - `t_free` validation (double free, stale pointer, interior pointer, non-heap) stays in software and reads
    tags through the window.
- Test changes in `main.c` (same 44 tests as the SW build):
  - In `TAG_HW` mode the self-test runs with CTRL = 3 (report-only). `access_ok()` loads the first and last
    byte through the pointer; a new FAULT_COUNT means a violation, and the kind comes from the memory tag in
    `FAULT_INFO[3:0]` (15 overflow, 0 use after free, other mismatch).
  - The churn test (2000 rounds) does real accesses through `access_ok()`.
  - Pass-through and HW-check tests run with the check off. `test_hw` restores the window tags it changes.
  - Benchmarks: "uncached" rows with the check off, "+ check" rows with CTRL = `TAG_HW_CTRL` (enforce).
    No HW fault happened during timing (the FAULT_COUNT warning did not print).
- Common setup (clock, caches, benchmark method): see [README.md](README.md). The heap is 4 MB here, not 16 MB.

## Functional result

44 tests, 0 failed: 25 taglib (checks done by the engine) + 4 pass-through + 15 HW check.
Overflow, underflow, cross-chunk, use after free and stale pointer are all detected by the hardware, with
the right kind. No false positives in 2000 random alloc/access/free rounds.

## Timing (CPU cycles)

### Per 4-byte access (average of 1024 accesses)

| Access | SW baseline (reference) | HW check (`TAG_HW`) |
|---|---|---|
| cached load | 12 | 12 |
| uncached heap load (no check) | 54 | 54 |
| uncached load + check | 101 | **56** |
| cached store | 8 | 8 |
| uncached heap store (no check) | 37 | 37 |
| uncached store + check | 85 | **39** |

The check costs +2 cycles per access (was +47 load / +48 store in software). That matches the
simulation: +3 engine cycles at 166.67 MHz, about 1.8 CPU cycles at 100 MHz.

### Allocator (average of 256 calls)

| Size (B) | alloc new, SW | alloc new, HW | alloc reuse, SW | alloc reuse, HW | free, SW | free, HW |
|---|---|---|---|---|---|---|
| 16 | 150 | 222 | 215 | 291 | 151 | 299 |
| 64 | 182 | 362 | 251 | 432 | 188 | 440 |
| 256 | 365 | 926 | 395 | 996 | 332 | 1003 |
| 1024 | 1070 | 3176 | 971 | 3246 | 908 | 3253 |

"check (whole obj)" is 0 in `TAG_HW` mode: there is no software check to time.

The allocator is slower, and the cost grows with size: about **47 cycles per granule** in `TAG_HW` mode
((3176 - 926) / 48 granules, the same for free), against about 15 for the software table write. Each window
write is a full AXI-Lite round trip, because MicroBlaze waits for the B response. A 1 KB chunk needs 65 of
them (64 user granules + header). This is what the retag engine is meant to remove.

Other overheads seen in these numbers, fixed in taglib **after** this run (not yet re-measured):
- The reuse path in `t_alloc` re-tagged the header granule with 15, though `t_free` never clears it
  (about 70 cycles: reuse vs new). Removed.
- `t_free` read `mem_tag(addr)` twice (one AXI-Lite read each in `TAG_HW` mode). Now read once.
Both changes also touch the SW build, so a fair comparison needs a re-run of both modes.

Timer read overhead: 31 cycles.

## Raw UART output

```
--- taglib self-test (TAG_HW: checks done by the engine) ---
PASS  alloc returns non-NULL
      p = 0xF4000010 (tag 14), q = 0xA4000050 (tag 4)
PASS  pointer tag in 1..14
PASS  user pointer is 16 B aligned
PASS  header granule tagged 15
PASS  q placed right after p
PASS  uncached heap read/write
PASS  in bounds: whole object
PASS  in bounds: last byte
PASS  slack in last granule NOT detected (16 B granularity)
PASS  overflow into next header
PASS  access straddling into next header
PASS  underflow into own header
PASS  p's tag used on q's memory
PASS  non-heap pointer is ignored
PASS  free retags user granules to 0
PASS  use after free
[taglib] double free at 0xF4000010
PASS  double free
PASS  freed chunk is reused
PASS  stale pointer after reuse
[taglib] invalid free (stale pointer, chunk was reallocated) at 0xF4000010
PASS  free through stale pointer
[taglib] invalid free (pointer not at a chunk start) at 0xE4000020
PASS  free of interior pointer (aligned)
[taglib] invalid free (pointer not 16 B aligned) at 0xE4000014
PASS  free of interior pointer (unaligned)
[taglib] invalid free (pointer outside the heap) at 0x80005210
PASS  free of non-heap pointer
PASS  free(NULL) and valid frees report nothing
PASS  2000 random alloc/check/free rounds: no false positives
--- pass-through engine ---
      tagged = 0x94003450 (tag 2), raw = 0x84003450
      step 1: store untagged, load tagged
PASS  pass-through: store untagged, load tagged
      step 2: store tagged, load untagged
PASS  pass-through: store tagged, load untagged
      step 3: all 16 tags on one word
PASS  pass-through: all 16 tags reach the same word
      step 4: byte stores through a tagged pointer
PASS  pass-through: byte store changes only its byte lane
--- HW tag check ---
PASS  hw: CTRL is 0 after reset (check off)
PASS  hw: CTRL write/read back
PASS  hw: window write/read back (first and last granule)
PASS  hw: FAULT_COUNT clears
PASS  hw report: right tag, no fault
PASS  hw report: wrong-tag load counted, data returned
PASS  hw report: load FAULT_ADDR / FAULT_INFO (0x065)
PASS  hw report: wrong-tag store counted, FAULT_INFO 0x165
PASS  hw report: wrong-tag store still done
PASS  hw report: untagged pointer is checked too (0x005)
      FAULT_COUNT 3, FAULT_ADDR 0x84003450, FAULT_INFO 0x005
PASS  hw enforce: right tag, no exception
PASS  hw enforce: wrong-tag load traps
PASS  hw enforce: wrong-tag store traps
PASS  hw enforce: wrong-tag store was dropped
PASS  hw enforce: both counted in FAULT_COUNT
--- 44 tests, 0 failed ---

--- TAG_HW timing, CTRL = 1 (cycles @ 100 MHz) ---
timer read overhead: 31 cycles
avg of 256 calls:
  size    alloc(new) alloc(reuse)  free     check(whole obj)
    16        222        291        299          0
    64        362        432        440          0
   256        926        996       1003          0
  1024       3176       3246       3253          0
per 4 B access (avg of 1024):
  cached load                12
  uncached heap load         54
  uncached load + check      56
  cached store                8
  uncached heap store        37
  uncached store + check     39
--- end timing ---
```
