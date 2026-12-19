# 2026-11-19: SW baseline, no Tag Engine (preliminary report)

## Configuration

- Hardware: baseline SoC, MIG directly on SmartConnect M01 (MIG at 0x8000_0000, 128 MB). No Tag Engine.
- Software: `sw_basline` (taglib SW tagging: allocator, LFSR tag generation, `t_check`), `-O2`.
- Common setup (clock, caches, heap, benchmark method): see [README.md](README.md).

## Source of these numbers

The raw UART log of this run was not saved. The numbers below are the board measurements used in the
preliminary report, copied from `report/make_figures.py` (the data behind Figure 1 and Table 1 of
`soc design - preliminary report.pdf`). The timer read overhead was not recorded.

## Functional result

Self-test: 25 tests, 0 failed (`main.c`, same test list as the 2026-12-06 run).

## Per 4-byte access (CPU cycles, average of 1024 accesses)

| Access | Cycles |
|---|---|
| cached load | 12 |
| uncached heap load | 52 |
| uncached load + check | 99 |
| cached store | 8 |
| uncached heap store | 36 |
| uncached store + check | 84 |

## Allocator and check cost (CPU cycles, average of 256 calls)

| Size (B) | alloc, new chunk | alloc, reused chunk | free | check (whole object) |
|---|---|---|---|---|
| 16 | 149 | 211 | 149 | 51 |
| 64 | 181 | 247 | 185 | 99 |
| 256 | 363 | 391 | 329 | 291 |
| 1024 | 1064 | 968 | 905 | 1059 |
