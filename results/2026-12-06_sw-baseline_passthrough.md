# 2026-12-06: SW baseline on the pass-through Tag Engine

## Configuration

- Hardware: `tag_engine` (RTL module reference, `hardware/project/project.srcs/sources_1/new/tag_engine.v`)
  between SmartConnect M01 and the MIG. Pure combinational pass-through: forwards all five AXI4
  channels and clears address bits [30:27] on AR and AW. Clock `ui_clk` (166.67 MHz), reset
  `rst_mig_7series_0_166M/peripheral_aresetn`.
- Address map: engine at 0x8000_0000 (2 GB) in the MicroBlaze Data and Instruction spaces; MIG at
  0x8000_0000 (128 MB) in the engine's own m_axi space. LMB 0x0 (16 KB), UART 0x4060_0000, timer 0x41C0_0000.
- Engine AXI interfaces as inferred by Vivado: 64-bit data, ID width 4, 32-bit address,
  NUM_READ_OUTSTANDING = NUM_WRITE_OUTSTANDING = 2 (MIG declares 8).
- Timing: routed WNS +0.021 ns, WHS +0.023 ns (worst path inside MIG calibration logic, not the engine).
- XSA: `software/platform/hw/passthrough.xsa`.
- Software: `sw_basline`, unchanged from the 2026-11-19 run (all heap accesses still go through `strip()`,
  so the engine only sees untagged addresses in this run), `-O2`.
- Common setup (clock, caches, heap, benchmark method): see [README.md](README.md).

## Functional result

Self-test: 25 tests, 0 failed.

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
| 64 | 182 | 251 | 188 | 99 |
| 256 | 365 | 395 | 332 | 291 |
| 1024 | 1070 | 971 | 908 | 1059 |

Timer read overhead: 30 cycles (spread over each batch, so negligible per call).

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
[taglib] invalid free (pointer outside the heap) at 0x80004430
PASS  free of non-heap pointer
PASS  free(NULL) and valid frees report nothing
PASS  2000 random alloc/check/free rounds: no false positives
--- 25 tests, 0 failed ---

--- baseline timing (cycles @ 100 MHz) ---
timer read overhead: 30 cycles
avg of 256 calls:
  size    alloc(new) alloc(reuse)  free     check(whole obj)
    16        150        215        151         51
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
