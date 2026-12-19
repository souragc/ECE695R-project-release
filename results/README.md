# Measured results

Numbers measured on the Urbana board, saved so they never have to be re-run for the report.
One file per run; add a row to the index and a column to the comparison table for each new run.

## Setup common to all runs

- Timing: AXI Timer 0, free-running on the 100 MHz CPU clock, so 1 tick = 1 CPU cycle.
- Build: `-O2` (`software/sw_basline/src/UserConfig.cmake`).
- Caches: 32 KB I$ and 32 KB write-back D$, cacheable range 0x8000_0000-0x83FF_FFFF (64 MB).
- Heap: 16 MB at 0x8400_0000, outside the cacheable range (uncached). Pointer tag in address bits [30:27].
- Benchmark code: `run_benchmarks()` in `software/sw_basline/src/main.c`.
  - Allocator rows: average of 256 calls on an empty heap.
  - Per-access rows: average of 1024 4-byte accesses (256 words x 4 passes) to one 1 KB object.

## Runs

| Date | Run | Hardware | File |
|---|---|---|---|
| 2026-11-19 | SW baseline, no engine (prelim report) | MIG directly on SmartConnect M01 | [2026-11-19_sw-baseline_no-engine.md](2026-11-19_sw-baseline_no-engine.md) |
| 2026-12-06 | SW baseline, pass-through Tag Engine | `tag_engine` (wires only, clears addr[30:27]) between SmartConnect M01 and MIG; XSA `software/platform/hw/passthrough.xsa` | [2026-12-06_sw-baseline_passthrough.md](2026-12-06_sw-baseline_passthrough.md) |
| 2026-12-06 | Pass-through test (week-1 milestone): tagged pointers dereferenced directly, 29/29 pass | same bitstream as above | [2026-12-06_passthrough-test.md](2026-12-06_passthrough-test.md) |
| 2026-12-06 | SW baseline, engine + AXI-Lite control port + BRAM tag table, no check yet (29/29 pass) | pass-through data path + `axilite`/`tag_tbl` on SmartConnect M03 @0x5000_0000; 54 BRAM; XSA `software/platform/hw/hw_with_setup_no_check.xsa` | [2026-12-06_sw-baseline_setup-no-check.md](2026-12-06_sw-baseline_setup-no-check.md) |
| 2026-12-07 | HW tag check, read + write, on the board (44/44 pass: report-only and enforce mode), plus SW baseline parity with the check off | read + write checkers in `tag_engine`; WNS -0.122 ns (mostly inside the MIG); XSA `software/platform/hw/hw_rw_check.xsa` | [2026-12-07_hw-check_read-write.md](2026-12-07_hw-check_read-write.md) |
| 2026-12-07 | **HW check design point**: taglib in `TAG_HW` mode (tags through the window, no SW check, 4 MB heap), 44/44 pass, check on (enforce) | same bitstream as above | [2026-12-07_tag-hw_check.md](2026-12-07_tag-hw_check.md) |
| 2026-12-07 | **All design points on one bitstream (reference set for the report)**: SW baseline, `TAG_HW`, + LFSR, + retag, + both; 44/44 in each; includes the two taglib fixes | retag engine + LFSR register in `axilite`; WNS +0.123 ns (met); engine 362 LUTs / 339 FFs / 32 BRAM; XSA `software/platform/hw/hw_lfsr_retag.xsa` | [2026-12-07_retag-lfsr.md](2026-12-07_retag-lfsr.md) |
| 2026-12-11 | **Small-size fixes + Juliet**, all five design points: 44/44 each; Juliet SW-T 12/34, SW+C 26/34, HW 26/34 (all four HW points identical), 0 false positives. Benchmarks from `NO_JULIET` builds (linking Juliet moved SW free by +117, a direct-mapped cache layout effect): + both alloc new 16 B 177 (was 319), 1 KB 214 (was 356); `set_chunk_tags` made `static inline` (otherwise `TAG_HW` alloc +22 from a stack frame) | 0x18 = `len \| tag` start, 0x14 removed, 0x1C chunk retag; WNS -0.009 ns (1 endpoint, SmartConnect -> engine AW bypass -> MIG); engine 353 LUTs / 321 FFs / 32 BRAM; XSA `software/platform/hw/hw_lfsr_retag_3improves.xsa` | [2026-12-11_small-size-fixes_juliet.md](2026-12-11_small-size-fixes_juliet.md) |
| 2026-12-11 | **Workloads**, all five design points: binary trees (131,759 nodes) and the course's libjpeg decoder; checksums identical everywhere (jpeg = PIL), 0 false positives. trees: SW checked +50.8% over unchecked (46.3 cycles per check), HW + both +12.1% (1.35x faster than SW checked). jpeg: HW check +3.3%, SW estimate >= +75% (>= 1.7x). (on - off) / 2 undercounts accesses (77-83% on trees), so the estimate is a lower bound | same bitstream as above; `NO_JULIET` + `WORKLOADS` builds | [2026-12-11_workloads.md](2026-12-11_workloads.md) |

**Reference for the final report: [2026-12-11_small-size-fixes_juliet.md](2026-12-11_small-size-fixes_juliet.md)**:
Juliet from its with-Juliet runs, benchmarks from its section "Final benchmark reference" (`NO_JULIET`, all five
design points on one bitstream). Earlier references: [2026-12-07_retag-lfsr.md](2026-12-07_retag-lfsr.md) (before
the small-size fixes; the "before" numbers), and the 2026-12-06 pass-through run. Every
hardware design point runs with the engine in the path, so the software baseline is measured on that same hardware.

## Comparison (CPU cycles)

### Per 4-byte access

| Access | No engine (11-19) | Pass-through (12-06) | + ctrl port, no check (12-06) | + HW checkers, check off (12-07) |
|---|---|---|---|---|
| cached load | 12 | 12 | 12 | 12 |
| uncached heap load | 52 | 54 | 54 | 54 |
| uncached load + SW check | 99 | 101 | 101 | 101 |
| cached store | 8 | 8 | 8 | 8 |
| uncached heap store | 36 | 37 | 37 | 37 |
| uncached store + SW check | 84 | 85 | 85 | 85 |

### Allocator and whole-object check (average of 256 calls)

| Size (B) | alloc new | | alloc reuse | | free | | check whole obj | |
|---|---|---|---|---|---|---|---|---|
| | 11-19 | 12-06 | 11-19 | 12-06 | 11-19 | 12-06 | 11-19 | 12-06 |
| 16 | 149 | 150 | 211 | 215 | 149 | 151 | 51 | 51 |
| 64 | 181 | 182 | 247 | 251 | 185 | 188 | 99 | 99 |
| 256 | 363 | 365 | 391 | 395 | 329 | 332 | 291 | 291 |
| 1024 | 1064 | 1070 | 968 | 971 | 905 | 908 | 1059 | 1059 |

Notes on the difference: the pass-through engine is pure combinational wiring (no registers), yet uncached
accesses got 1-2 cycles slower and allocator calls 1-6 cycles slower. Cached accesses and the SW check itself
did not change. The most likely cause is that SmartConnect rebuilt its M01 path for a different slave: Vivado
inferred the engine's interfaces with NUM_READ_OUTSTANDING = NUM_WRITE_OUTSTANDING = 2, while the MIG
declares 8. Not investigated further.

The ctrl-port run (no check yet) matches the pass-through run exactly, except `free` at 64 B and 256 B
(1 cycle lower each, within noise); its allocator numbers are in its own file.

The HW-checker run with the check off (12-07, parity run) matches the pass-through run except `free` at 16 B
(152 vs 151, within noise). Building the checkers into the engine did not change the unchecked data path.
Checked-access costs (check on) are not measured yet.

### Design points: SW baseline vs HW check (`TAG_HW`)

Reference SW baseline (12-06 pass-through) against the HW check design point (12-07, `TAG_HW`, check on).

Final numbers (12-07 night, one bitstream, after the taglib fixes; per-flag tables in the run file):

| | SW baseline | HW check | + retag + LFSR |
|---|---|---|---|
| load + check (4 B) | 101 | **56** (unchecked: 54) | 56 |
| store + check (4 B) | 85 | **39** (unchecked: 37) | 39 |
| alloc new 16 B / 1 KB | 151 / 1072 | 222 / 3173 | 319 / 356 |
| alloc reuse 16 B / 1 KB | 208 / 965 | 247 / 3198 | 277 / 315 |
| free 16 B / 1 KB | 152 / 908 | 263 / 3215 | 322 / 360 |
| check whole object 16 B / 1 KB | 51 / 1059 | 0 | 0 |

First measurement of the HW check (12-07, before the taglib fixes): alloc new 222 / 3176, reuse 291 / 3246,
free 299 / 3253.

The check costs +2 cycles in hardware (+47 / +48 in software), but tagging through the AXI-Lite window costs
about 47 cycles per granule (software table: about 15), so alloc/free get slower. Details and two taglib fixes
made after this run (not yet re-measured) in [2026-12-07_tag-hw_check.md](2026-12-07_tag-hw_check.md).

The retag engine makes alloc/free almost flat in size (0.6 cycles per granule; 1 KB about 9x faster than the
window) but costs more for 16 B objects (3 register stores per `set_tags`). The HW LFSR saves about 27 cycles
per alloc. Per-flag numbers and the analysis: [2026-12-07_retag-lfsr.md](2026-12-07_retag-lfsr.md).

Run-to-run noise: repeating the pass-through measurement (run 2) gave identical numbers except one value
that moved by 1 cycle (`free`, 16 B: 151 vs 152). Treat differences of about 1 cycle as noise.
