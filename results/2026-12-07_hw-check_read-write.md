# 2026-12-07: HW tag check (read + write) on the board, plus SW baseline parity run

## Configuration

- Hardware: `tag_engine` between SmartConnect M01 and the MIG, now with the read and write checkers
  (`tag_engine.v`), the BRAM tag table (`tag_tbl.v`, 256K x 4 bit = 4 MB heap) and the AXI-Lite control port
  (`axilite.v`, SmartConnect M03 @0x5000_0000, tag window at 0x5010_0000).
  - Checked range: 0x8400_0000-0x843F_FFFF (first 4 MB of the heap), any pointer tag.
  - CTRL bit 0 = check enable, bit 1 = report-only. CTRL = 0 after reset (check off).
  - axilite's `tbl_*` outputs are registered (timing fix, Dec 7): a window read costs 3 cycles more than a
    register read (was 2).
- Simulation: `tb_axilite.v` 33/33, `tb_tag_engine.v` 163/163 (0 protocol violations).
- Implementation strategy: `Performance_ExplorePostRoutePhysOpt`.
- Timing (routed): **WNS -0.122 ns, TNS -0.304 ns, 9 failing endpoints**; WHS +0.050 ns.
  - 7 of the 9 are inside the MIG (`ddr_phy_init` calibration FSM, and the `axi_mc` AW channel).
  - 2 go through the engine: `aw_fwd` -> `w_pass` -> `m_axi_wvalid` -> MIG upsizer (-0.035), and the read
    `state` -> `a_addr` mux -> tag table address (-0.004).
  - The default strategy gave -0.203 ns (MIG calibration paths only). Before the axilite fix: -0.010 ns,
    on the AXI-Lite W valid -> tag table enable path.
  - The design runs correctly on the board (below). The report must say timing is not met at the slow corner.
- Utilization: 15,905 LUTs, 16,793 registers, 54 of 75 BRAM tiles, 6 DSPs.
  The setup-no-check build had 15,681 LUTs and 16,508 registers, so the read + write checkers cost about
  +224 LUTs and +285 registers, and no BRAM.
- XSA: `software/platform/hw/hw_rw_check.xsa` (copy in `hardware/xsa/`).
- Software: `sw_basline`, `-O2`. New: `taglib/tag_hw.h` (control-port registers and accessors) and
  `test_hw()` in `main.c`, run after the pass-through test. It leaves CTRL = 0 and the test granule's tag
  at 0, so the benchmarks below run with the check off.
- Common setup (clock, caches, heap, benchmark method): see [README.md](README.md).

## Functional result

44 tests, 0 failed: 25 taglib + 4 pass-through + 15 HW check.

The HW check test uses one granule with memory tag 5, accessed through pointer tag 5 (good), 6 (bad) and
0 (untagged).

| Mode | Access | Result |
|---|---|---|
| CTRL = 0 | registers, tag window (first and last granule), FAULT_COUNT clear | read back correctly |
| report-only (3) | right tag, load and store | no fault |
| report-only | wrong-tag load | counted, data returned, FAULT_ADDR = tagged address, FAULT_INFO 0x065 |
| report-only | wrong-tag store | counted, FAULT_INFO 0x165, store still done |
| report-only | untagged (tag 0) load | counted, FAULT_INFO 0x005: stripping the tag does not bypass the check |
| enforce (1) | right-tag load | no exception |
| enforce | wrong-tag load | data bus exception, EAR = tagged address |
| enforce | wrong-tag store | data bus exception, store dropped (memory unchanged) |
| enforce | both | FAULT_COUNT = 2 |

MicroBlaze raises the data bus exception for a SLVERR on a store as well as on a load, and the BSP handler
returns to the instruction after the faulting one.

## Parity: SW baseline with the check off

### Per 4-byte access (CPU cycles, average of 1024 accesses)

| Access | Cycles |
|---|---|
| cached load | 12 |
| uncached heap load | 54 |
| uncached load + check | 101 |
| cached store | 8 |
| uncached heap store | 37 |
| uncached store + check | 85 |

### Allocator and check cost (CPU cycles, average of 256 calls)

| Size (B) | alloc, new chunk | alloc, reused chunk | free | check (whole object) |
|---|---|---|---|---|
| 16 | 150 | 215 | 152 | 51 |
| 64 | 182 | 251 | 188 | 99 |
| 256 | 365 | 395 | 332 | 291 |
| 1024 | 1070 | 971 | 908 | 1059 |

Timer read overhead: 30 cycles.

### Comparison

Identical to the pass-through run (the reference baseline) except `free` at 16 B: 152 vs 151. The
pass-through run's own repeat also gave 152 there. Against the setup-no-check run, only `free` at 16, 64 and
256 B differ, each by 1 cycle. All of these are within the run-to-run noise. With the check
off, the checkers add nothing to the data path: an unchecked access goes straight through.

## Raw UART output

Two `[taglib]` lines were wrapped by the terminal; they are joined here.

```
--- taglib self-test ---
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
[taglib] heap overflow (hit a chunk header) at 0xF4000040
PASS  overflow into next header
[taglib] heap overflow (hit a chunk header) at 0xF400003C
PASS  access straddling into next header
[taglib] heap overflow (hit a chunk header) at 0xF400000F
PASS  underflow into own header
[taglib] tag mismatch (hit another chunk, or stale pointer after reuse) at 0xF4000050
PASS  p's tag used on q's memory
PASS  non-heap pointer is ignored
PASS  free retags user granules to 0
[taglib] use after free (hit freed/unallocated memory) at 0xF4000010
PASS  use after free
[taglib] double free at 0xF4000010
PASS  double free
PASS  freed chunk is reused
[taglib] tag mismatch (hit another chunk, or stale pointer after reuse) at 0xF4000010
PASS  stale pointer after reuse
[taglib] invalid free (stale pointer, chunk was reallocated) at 0xF4000010
PASS  free through stale pointer
[taglib] invalid free (pointer not at a chunk start) at 0xE4000020
PASS  free of interior pointer (aligned)
[taglib] invalid free (pointer not 16 B aligned) at 0xE4000014
PASS  free of interior pointer (unaligned)
[taglib] invalid free (pointer outside the heap) at 0x80005070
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

--- baseline timing (cycles @ 100 MHz) ---
timer read overhead: 30 cycles
avg of 256 calls:
  size    alloc(new) alloc(reuse)  free     check(whole obj)
    16        150        215        152         51
    64        182        251        188         99
   256        365        395        332        291
  1024       1070        971        908       1059
per 4 B access (avg of 1024):
  cached load                12
  uncached heap load         54
  uncached load + check     101
  cached store                8
  uncached heap store        37
  uncached store + check     85
--- end timing ---
```
