# 2026-12-06: SW baseline on the Tag Engine with control port + tag table, no check yet

## Configuration

- Hardware: same `tag_engine` between SmartConnect M01 and the MIG as the pass-through run, plus:
  - `axilite.v`: AXI-Lite control port on SmartConnect M03 at 0x5000_0000 (2 MB, 21-bit address).
    Registers CTRL (0x00), FAULT_COUNT (0x04), FAULT_ADDR (0x08), FAULT_INFO (0x0C); tag window at
    0x5010_0000 + 4*i = granule i.
  - `tag_tbl.v`: 256K x 4-bit true dual-port BRAM (4 MB heap / 16 B granules). Port B serves the tag
    window; port A (checker) has its address tied to 0 and is unused.
- The s_axi -> m_axi data path is still the week-1 pass-through (clears addr[30:27]). `check_en` and
  `fault_mode` are not used by anything yet; the fault_* inputs to the control port are undriven in
  this build.
- Simulation: `hardware/project/project.srcs/sim_1/new/tb_axilite.v`, 33/33 checks pass (register read
  latency 1 cycle, window read latency 3 cycles).
- Utilization: 15,681 LUTs, 16,508 registers, 54 of 75 BRAM tiles (22 baseline + 32 tag table), 6 DSPs.
- Timing: routed WNS +0.028 ns, WHS +0.008 ns.
- XSA: `software/platform/hw/hw_with_setup_no_check.xsa`.
- Software: `sw_basline`, unchanged from the pass-through run (the same 29 tests: 25 taglib + 4 pass-through), `-O2`.
  The new control port was not exercised by this run.
- Common setup (clock, caches, heap, benchmark method): see [README.md](README.md).

## Functional result

Self-test: 29 tests, 0 failed.

## Per 4-byte access (CPU cycles, average of 1024 accesses)

| Access | Cycles |
|---|---|
| cached load | 12 |
| uncached heap load | 54 |
| uncached load + check | 101 |
| cached store | 8 |
| uncached heap store | 37 |
| uncached store + check | 85 |

## Allocator and check cost (CPU cycles, average of 256 calls)

| Size (B) | alloc, new chunk | alloc, reused chunk | free | check (whole object) |
|---|---|---|---|---|
| 16 | 150 | 215 | 151 | 51 |
| 64 | 182 | 251 | 187 | 99 |
| 256 | 365 | 395 | 331 | 291 |
| 1024 | 1070 | 971 | 908 | 1059 |

Timer read overhead: 30 cycles.

## Comparison with the pass-through run

Identical except `free` at 64 B (187 vs 188) and 256 B (331 vs 332), both 1 cycle, which is within the
run-to-run noise. Adding the control port and the BRAM tag table did not change the data path cost.

## Raw UART output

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
[taglib] invalid free (pointer outside the heap) at 0x80004890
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
--- 29 tests, 0 failed ---

--- baseline timing (cycles @ 100 MHz) ---
timer read overhead: 30 cycles
avg of 256 calls:
  size    alloc(new) alloc(reuse)  free     check(whole obj)
    16        150        215        151         51
    64        182        251        187         99
   256        365        395        331        291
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
