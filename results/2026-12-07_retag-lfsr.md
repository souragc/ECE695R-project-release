# 2026-12-07 (night): retag engine + hardware LFSR, all design points on one bitstream

Five runs on the same bitstream, all with the two taglib fixes: SW baseline, `TAG_HW` (HW check),
`TAG_HW` + LFSR, `TAG_HW` + retag, `TAG_HW` + both. **This is the reference set for the final report**: it
replaces the 12-06 SW baseline and the 12-07 `TAG_HW` run, which predate the taglib fixes.

## Configuration

- Hardware: new bitstream with the retag engine and the LFSR register in `axilite.v`; checkers, tag table
  and window unchanged. XSA `software/platform/hw/hw_lfsr_retag.xsa`.
  - Registers: RETAG_BASE 0x10 (heap address, tag bits ignored, keeps `[21:4]`), RETAG_LEN 0x14 (bytes,
    keeps `[22:4]`), RETAG_TAG 0x18 (a write starts the retag), LFSR 0x20 (read = next tag, write = seed,
    0 means 0xACE1).
  - Retag: one tag-table write per engine cycle through port B. The B response of the RETAG_TAG write is held
    until the last granule is written, so the CPU's next access is ordered after the retag (no polling).
  - LFSR: the SW `tag_gen` in hardware (16-bit Galois, mask 0xB400, 4 steps per try, skips 0 and 15).
    A read of 0x20 is held until a valid tag is ready.
  - Simulation: `tb_axilite` 58/58 (LFSR against a model of the SW sequence, retag range, neighbours, LEN
    16 / 0, B held exactly granules + 1 cycles, whole-table retag), `tb_tag_engine` 163/163.
- Programming: Vitis programs the FPGA from the platform's XSA at launch (no manual Vivado programming). The
  LFSR/retag runs pass only on the new bitstream (old one: LFSR reads 0, retag writes nothing), so it was loaded.
- Software: `sw_basline`, `-O2`. SW baseline: no flags. HW runs: `TAG_HW` + `TAG_HW_CTRL` (enforce), plus:
  - `TAG_HW_RETAG`: `set_tags` = 3 AXI-Lite stores (BASE, LEN, TAG) instead of one window store per granule;
    `mem_init` clears the table with one 4 MB retag.
  - `TAG_HW_LFSR`: `tag_gen` = one AXI-Lite load of 0x20; `mem_init` seeds it with 0xACE1.
- Includes the two taglib fixes made after the [2026-12-07 `TAG_HW` run](2026-12-07_tag-hw_check.md): the reuse
  path no longer re-tags the header, and `t_free` reads `mem_tag(addr)` once.
- Common setup (clock, caches, benchmark method): see [README.md](README.md). Heap 4 MB.

## Implementation (Vivado, implemented design)

| | read + write check (12-07) | + retag + LFSR |
|---|---|---|
| WNS / WHS | -0.122 ns / - | **+0.123 ns / +0.041 ns**, 0 failing endpoints |
| System LUTs / FFs | 15,905 / 16,793 | 16,030 / 16,892 (+125 / +99) |
| System BRAM / DSP | 54 / 6 | 54 / 6 |
| `tag_engine_0` alone | not recorded | **362 LUTs, 339 FFs, 32 BRAM36 (tag table), 0 DSP, 169 slices** |

Timing being met is probably placement variation (Performance_ExplorePostRoutePhysOpt), since most of the
earlier failing paths were inside the MIG. Retag + LFSR cost about 125 LUTs and 99 FFs, no BRAM.

## Functional result

44/44 in all five configurations (25 taglib + 4 pass-through + 15 HW check). Every run draws the same tags in
the self-test (p tag 14, q tag 4), with the SW and the HW LFSR alike: the hardware sequence matches.

## Timing (CPU cycles, average of 256 calls)

Per 4 B access, every HW run: load + check 56, store + check 39 (unchecked 54 / 37, cached 12 / 8).
SW baseline: 101 / 85. Timer read overhead 30-31. "check whole obj" is 0 in all HW runs (no SW check);
SW: 51 / 99 / 291 / 1059.

| alloc new | SW | `TAG_HW` | + LFSR | + retag | + both |
|---|---|---|---|---|---|
| 16 | 151 | 222 | 195 | 345 | 319 |
| 64 | 183 | 362 | 336 | 348 | 320 |
| 256 | 366 | 924 | 898 | 354 | 328 |
| 1024 | 1072 | 3173 | 3147 | 384 | 356 |

| alloc reuse | SW | `TAG_HW` | + LFSR | + retag | + both |
|---|---|---|---|---|---|
| 16 | 208 | 247 | 221 | 304 | 277 |
| 64 | 244 | 388 | 365 | 306 | 279 |
| 256 | 388 | 950 | 924 | 314 | 286 |
| 1024 | 965 | 3198 | 3173 | 342 | 315 |

| free | SW | `TAG_HW` | + LFSR | + retag | + both |
|---|---|---|---|---|---|
| 16 | 152 | 263 | 263 | 322 | 322 |
| 64 | 188 | 404 | 403 | 323 | 324 |
| 256 | 332 | 965 | 966 | 331 | 331 |
| 1024 | 908 | 3215 | 3216 | 360 | 360 |

"+ LFSR" tags through the window (one store per granule); "+ retag" uses the SW `tag_gen`.

### What the numbers show

- **Retag: 1 granule per engine cycle on the board.** 16 B to 1 KB adds 37-39 cycles for 63 more granules,
  0.6 CPU cycles per granule = 100 / 166.67 MHz. Alloc and free become almost flat in size:
  1 KB alloc 3173 -> 384 (retag alone), free 3215 -> 360 (about 9x).
- **Retag loses on small objects.** A `set_tags` is 3 AXI-Lite stores (about 103 cycles for one granule)
  instead of one window store per granule (about 47). Break-even is about 2 granules; 64 B (4 granules) is
  about even (348 vs 362). `alloc new` does two `set_tags` (header + body): at 16 B, 345 vs 222.
  Not done yet: a hybrid `set_tags` (window for 1-2 granules, retag above). Expected with both: alloc new
  16 B about 195, and 64 B-1 KB about 56 lower (the header goes back to one window store).
- **HW LFSR: about 26 cycles faster than the SW `tag_gen`** per alloc, confirmed twice: LFSR vs `TAG_HW`
  -26/-27 (alloc new) and -23 to -26 (reuse); both vs retag -26 to -28. Free doesn't call `tag_gen` and is
  unchanged. One AXI-Lite read is about 30 cycles (same as the timer read), so the SW `tag_gen` costs about 56.
  Claude had predicted the HW LFSR would be neutral or slower; it is faster.
- **The taglib fixes, measured** (against the pre-fix runs): `TAG_HW` reuse -44 to -48 (header re-tag removed,
  one window store) and free -36 to -38 (one window read removed); `TAG_HW` alloc new unchanged, as expected.
  SW: reuse -6/-7 (one table write), free and alloc new within 1-2 cycles.
- **The SW baseline on this bitstream** matches the 12-06 reference within 1-2 cycles (besides the reuse fix):
  the new hardware does not change the SW path.
- Prediction from PROGRESS.md: 1 KB alloc "a few hundred" (150-250 estimated). Measured 356 (both): the
  estimate forgot the second `set_tags` (header) and the allocator's own work.

### Design points (16 B / 1 KB)

| | SW baseline | HW check | + retag + LFSR |
|---|---|---|---|
| load / store + check | 101 / 85 | 56 / 39 | 56 / 39 |
| alloc new | 151 / 1072 | 222 / 3173 | 319 / 356 |
| alloc reuse | 208 / 965 | 247 / 3198 | 277 / 315 |
| free | 152 / 908 | 263 / 3215 | 322 / 360 |
| check whole object | 51 / 1059 | 0 | 0 |

With retag + LFSR, alloc/free beat software from about 256 B up and cost about 2x software at 16 B; every
checked access saves about 45 cycles.

## Raw UART output

The self-test and HW-test part is identical in all four HW runs except the stack address in "free of non-heap
pointer" (code size). Shown once (LFSR only), then the timing of each run. The SW baseline's self-test also
prints the `t_check` violation lines (heap overflow, tag mismatch, use after free); 44/44 as well.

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
[taglib] invalid free (pointer outside the heap) at 0x80005180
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
```

LFSR only (`TAG_HW`, `TAG_HW_LFSR`):
```
--- TAG_HW timing, CTRL = 1 (cycles @ 100 MHz) ---
timer read overhead: 30 cycles
avg of 256 calls:
  size    alloc(new) alloc(reuse)  free     check(whole obj)
    16        195        221        263          0
    64        336        365        403          0
   256        898        924        966          0
  1024       3147       3173       3216          0
per 4 B access (avg of 1024):
  cached load                12
  uncached heap load         54
  uncached load + check      56
  cached store                8
  uncached heap store        37
  uncached store + check     39
--- end timing ---
```

Retag only (`TAG_HW`, `TAG_HW_RETAG`):
```
--- TAG_HW timing, CTRL = 1 (cycles @ 100 MHz) ---
timer read overhead: 31 cycles
avg of 256 calls:
  size    alloc(new) alloc(reuse)  free     check(whole obj)
    16        345        304        322          0
    64        348        306        323          0
   256        354        314        331          0
  1024        384        342        360          0
per 4 B access (avg of 1024):
  cached load                12
  uncached heap load         54
  uncached load + check      56
  cached store                8
  uncached heap store        37
  uncached store + check     39
--- end timing ---
```

Both (`TAG_HW`, `TAG_HW_RETAG`, `TAG_HW_LFSR`):
```
--- TAG_HW timing, CTRL = 1 (cycles @ 100 MHz) ---
timer read overhead: 30 cycles
avg of 256 calls:
  size    alloc(new) alloc(reuse)  free     check(whole obj)
    16        319        277        322          0
    64        320        279        324          0
   256        328        286        331          0
  1024        356        315        360          0
per 4 B access (avg of 1024):
  cached load                12
  uncached heap load         54
  uncached load + check      56
  cached store                8
  uncached heap store        37
  uncached store + check     39
--- end timing ---
```

`TAG_HW` only:
```
--- TAG_HW timing, CTRL = 1 (cycles @ 100 MHz) ---
timer read overhead: 31 cycles
avg of 256 calls:
  size    alloc(new) alloc(reuse)  free     check(whole obj)
    16        222        247        263          0
    64        362        388        404          0
   256        924        950        965          0
  1024       3173       3198       3215          0
per 4 B access (avg of 1024):
  cached load                12
  uncached heap load         54
  uncached load + check      56
  cached store                8
  uncached heap store        37
  uncached store + check     39
--- end timing ---
```

SW baseline (no flags):
```
--- baseline timing (cycles @ 100 MHz) ---
timer read overhead: 30 cycles
avg of 256 calls:
  size    alloc(new) alloc(reuse)  free     check(whole obj)
    16        151        208        152         51
    64        183        244        188         99
   256        366        388        332        291
  1024       1072        965        908       1059
per 4 B access (avg of 1024):
  cached load                12
  uncached heap load         54
  uncached load + check     101
  cached store                8
  uncached heap store        37
  uncached store + check     85
--- end timing ---
```
