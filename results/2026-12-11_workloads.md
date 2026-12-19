# 2026-12-11: workloads (binary trees, JPEG decoder) on all five design points

Same bitstream as [2026-12-11_small-size-fixes_juliet.md](2026-12-11_small-size-fixes_juliet.md)
(XSA `software/platform/hw/hw_lfsr_retag_3improves.xsa`). Software: `sw_basline`, `-O2`, defines `"NO_JULIET"
"WORKLOADS"` plus the mode flags. The self-test runs first, and then `run_workloads()` replaces the micro-benchmarks.
Code: `software/sw_basline/src/workloads/`. The description is in PROGRESS.md, section "Workloads".

- **trees** (allocation-heavy): builds, walks and frees complete binary trees of depths 4-10, plus one
  long-lived tree. 131,759 nodes, each one 16 B granule plus its header. There are 8 heap accesses per node in
  the program, plus the allocator's own.
- **jpeg** (a real program, access-heavy): the course's libjpeg 6a decoder decoding `house.jpg` (256x256) from
  memory. Its 10 memory pools come from `t_alloc`, so it does few allocations and many heap accesses.
- **SW** runs trees with a real `t_check` before every node access ("checked") and without it ("unchecked").
  It runs jpeg unchecked only (see "JPEG SW estimate").
- **HW** runs each workload with the check on (report-only, so `FAULT_COUNT` counts false positives) and with
  the check off.

## Functional result

- **The checksums are identical in all 13 runs:** trees 0x0003E763 (131,759 nodes), jpeg 0x039D7873. The jpeg
  checksum is the same as the PC run and as PIL (libjpeg-turbo) decoding the same file, so the decode is correct.
- **0 false positives everywhere.** That is every heap access of a real 12k-line C program checked by the engine.
- jpeg makes 10 allocations on the board and 11 on the PC. The PC run uses 64-bit pointers, so libjpeg's
  structures are bigger and need one more pool. This is expected.

## Cycles (100 MHz, so 1 M cycles = 10 ms)

| Workload | SW unchecked | SW checked | `TAG_HW` on / off | + LFSR on / off | + retag on / off | + both on / off |
|---|---|---|---|---|---|---|
| trees | 95,939,347 | 144,711,662 | 111,807,666 / 109,369,068 | 108,518,772 / 106,062,476 | 110,815,439 / 108,183,253 | 107,532,997 / 104,903,594 |
| jpeg | 82,258,425 | (estimate below) | 85,151,125 / 82,498,445 | 85,149,624 / 82,494,900 | 84,972,582 / 82,149,991 | 84,976,549 / 82,153,802 |
| (on - off) / 2, trees | | | 1,219,299 | 1,228,148 | 1,316,093 | 1,314,701 |
| (on - off) / 2, jpeg | | | 1,326,340 | 1,327,362 | 1,411,295 | 1,411,373 |

### Overhead (relative to SW unchecked, i.e. no protection)

| Workload | SW checked | `TAG_HW` | + LFSR | + retag | + both |
|---|---|---|---|---|---|
| trees | **+50.8%** | +16.5% | +13.1% | +15.5% | **+12.1%** |
| jpeg | **>= +75%** (estimate) | +3.5% | +3.5% | +3.3% | **+3.3%** |
| trees, SW checked / HW checked | 1 | 1.29x | 1.33x | 1.31x | **1.35x** |

- **trees, SW:** the 1,054,072 hand-inserted checks (8 per node) cost 48.77 M cycles, which is **46.3 cycles per
  check**. That matches the micro-benchmark (SW load + check 101 vs HW 56, store 85 vs 39: about 45-46).
- **trees, HW:** the check itself costs 2.2-2.5% (on vs off). Most of the HW overhead is the allocator. Every
  alloc and free tags one granule through the control port (window store, about 47 cycles), which is 2 per node.
  SW writes its tag table with a plain store instead. The LFSR saves about 3.3 M (about 25 cycles per alloc).
- **jpeg, HW:** the check costs 3.2-3.4%. The allocator costs nothing measurable (10 allocations). The HW `off`
  times are within 0.3% of SW unchecked (layout, see below).

## JPEG SW estimate

There is no hand-checked SW build of the decoder (reasons: PROGRESS.md, "Notes for the report and
presentation", point 2). It is estimated from what the hardware measures:

SW checked >= SW unchecked + N x 46.3, where N = (on - off) / 2 and 46.3 is the measured cost of one SW check (from trees).

| From the build | N | SW checked estimate | vs SW unchecked | HW checked (same build) | SW / HW |
|---|---|---|---|---|---|
| `TAG_HW`, + LFSR | 1.33 M | 143.6 M | +74.6% | 85.15 M | 1.69x |
| + retag, + both | 1.41 M | 147.6 M | +79.4% | 84.97 M | 1.74x |

**HW checking is at least 1.7x faster than SW checking on the decoder: +3.3% overhead vs at least +75%.** This
is a lower bound for two reasons:
- N undercounts the heap accesses (next section).
- An instrumented build would also have to check (or at least range-test) stack and global accesses.

## Measurement note: (on - off) / 2 is a lower bound on the access count, not an exact count

PROGRESS note 2 said that a checked access costs exactly +2 cycles, so N is exact. The board shows that it is not:
- **trees:** from the code and the disassembly (`t_alloc`, `t_free`, `make`, `walk`, `drop`), the program
  makes about **1.58 M** heap accesses:
  - 1,054,072 node accesses;
  - about 2 per alloc and 2 per free (`head->size`, `->next`; the compiler removes `t_free`'s redundant size store);
  - about 4 k header writes.

  The measured N is 1.22-1.32 M, i.e. **77-83%** of that. So one access costs **1.55-1.67 cycles on average**
  in a real program, not 2.
- The micro-benchmark's exact +2 came from back-to-back accesses. Likely reason (not verified): some uncached
  stores are posted, so the 2 cycles overlap with the following non-memory instructions.
- **Layout:** N falls into two groups. The builds without retag (`TAG_HW`, + LFSR) agree within 0.1-0.7%, and
  so do the builds with retag. The two groups differ by about 7% on both workloads. jpeg's libjpeg code is
  identical in all builds (10 allocations, no taglib calls in the loop), yet its **check-off** time also
  differs by 0.35 M between the groups. So this is a code-layout effect (taglib's size moves libjpeg in the
  direct-mapped I-cache), not a different number of accesses.
- **Consequence:** the JPEG SW estimate stays a lower bound. If anything, it is more conservative than
  intended. HW overheads should be reported as measured cycles (on vs off, and vs SW unchecked), not as
  "N x 2".
- An exact count would need an access counter in the engine (a 32-bit register counting checked beats). That
  is not needed for the conclusion.
