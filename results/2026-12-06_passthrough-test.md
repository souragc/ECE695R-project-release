# 2026-12-06 (run 2): pass-through test on the pass-through Tag Engine

Week-1 milestone: tagged pointers are dereferenced directly (no `strip()`), and the engine forwards
them to the right DDR bytes.

## Configuration

- Hardware: identical to [2026-12-06_sw-baseline_passthrough.md](2026-12-06_sw-baseline_passthrough.md)
  (same bitstream, XSA `software/platform/hw/passthrough.xsa`).
- Software: `sw_basline` plus `test_passthrough()` in `main.c` (test group 8). The rest is unchanged, `-O2`.

## Functional result

29 tests, 0 failed: the 25 taglib self-tests plus 4 pass-through tests:

| Test | What it shows |
|---|---|
| store untagged, load tagged | 16 words written via the stripped address read back correctly through the tagged pointer |
| store tagged, load untagged | the reverse direction |
| all 16 tags reach the same word | for each tag t = 0..15: store through alias t, read back through the stripped address and through alias 15 - t |
| byte store changes only its byte lane | a byte store through a tagged pointer, at each of the 8 byte positions of a 64-bit beat, changes only that byte (WSTRB is forwarded correctly) |

Test object: tagged 0x94003450 (tag 2), stripped 0x84003450.

## Timing

Same numbers as run 1, except `free` at 16 B: 152 cycles (run 1: 151). Treat about +/-1 cycle as
run-to-run noise.

| Size (B) | alloc, new chunk | alloc, reused chunk | free | check (whole object) |
|---|---|---|---|---|
| 16 | 150 | 215 | 152 | 51 |
| 64 | 182 | 251 | 188 | 99 |
| 256 | 365 | 395 | 332 | 291 |
| 1024 | 1070 | 971 | 908 | 1059 |

| Access | Cycles |
|---|---|
| cached load | 12 |
| uncached heap load | 54 |
| uncached load + check | 101 |
| cached store | 8 |
| uncached heap store | 37 |
| uncached store + check | 85 |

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
