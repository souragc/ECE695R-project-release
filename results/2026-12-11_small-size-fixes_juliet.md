# 2026-12-11: small-size fixes + Juliet, all design points on one bitstream

Five runs on the same new bitstream: SW baseline, `TAG_HW`, + LFSR, + retag, + both. Each run is the full app:
self-test (44), Juliet CWE-122/416, then the benchmarks. **The Juliet results are final. The benchmark numbers of
the retag runs are valid** (the changes are large and match the predictions), **but the SW and `TAG_HW` numbers
moved where the code did not change**, most likely a cache layout effect of linking Juliet (see "Open: layout
effect"). **Resolved:** the benchmarks were re-run without Juliet (`NO_JULIET`); see "Final benchmark reference"
below, which replaces the Dec 7 reference set. The with-Juliet benchmark tables are kept only as a record.

## Configuration

- Hardware: XSA `software/platform/hw/hw_lfsr_retag_3improves.xsa`. Same as the Dec 7 bitstream
  (`hw_lfsr_retag.xsa`) plus the three small-size fixes in `axilite.v`:
  1. 0x18 takes `[22:4]` length + `[3:0]` tag and starts the retag (2 stores per retag instead of 3); the
     RETAG_LEN register (0x14) is gone.
  2. (software only) `set_tags` under `TAG_HW_RETAG`: one window store when `len == 16`, retag otherwise.
  3. 0x1C RETAG_CHUNK: like 0x18, but the first granule gets 15; `t_alloc`'s new-chunk path tags header + body
     with one retag (`set_chunk_tags`).
  - Simulation: `tb_axilite` 80/80, `tb_tag_engine` 163/163.
- Implementation: WNS **-0.009 ns, 1 failing endpoint**, WHS +0.051 ns. The path: SmartConnect M01 AW output
  register (`m01_exit_pipeline/.../aw_reg/m_vector_i_reg[1087]`) -> the engine's combinational AW bypass -> a
  flop inside the MIG (7 levels, 2.4 ns logic + 3.6 ns route). Not from the fixes; the same family as the Dec 7
  miss (`aw_fwd` -> `w_pass` -> MIG). Closing it means registering the bypass, which costs a cycle on every DDR
  access; not done. Board runs are correct.
- Utilization: system 16,008 LUTs / 16,875 FFs / 54 BRAM / 6 DSP. `tag_engine_0` alone **353 LUTs, 321 FFs, 32
  BRAM36**, 163 slices (Dec 7: 362 / 339; removing the 32-bit LEN register saved more than 0x1C costs).
- Software: `sw_basline`, `-O2`, Juliet linked in (`.text` about 93 KB instead of 18 KB). `TAG_HW_CTRL` not set
  (enforce); Juliet switches to report-only itself. Heap 16 MB (SW) / 4 MB (HW).

## Functional result

- **Self-test: 44/44 in all five configurations.** Same tags as before (p tag 14, q tag 4).
- **Juliet: exactly as predicted in all five** (`juliet/SUBSET.md`, "as predicted 34/34" in every pass):

| Pass | Detected | CWE-122 | CWE-416 | False positives |
|---|---|---|---|---|
| SW-T (checks in the test code only) | **12/34** | 9/27 | 3/7 | 0 |
| SW+C (also before library calls) | **26/34** | 19/27 | 7/7 | 0 |
| HW (`TAG_HW`, + LFSR, + retag, + both) | **26/34** | 19/27 | 7/7 | 0 |

- The four HW runs are identical case by case, including the number of faulting accesses per `bad()` (e.g. 145
  for `c_CWE805_wchar_t_loop`, 200 for `malloc_free_wchar_t`). Expected: both LFSRs start at 0xACE1 and draw the
  same tags, and retag vs window only changes how the same tags get written.
- The 8 misses are the same in every mode and undetectable by design (SUBSET.md cases 20-27): 7 overflows stay
  inside the slack of the last 16 B granule (`CWE193_*` 11 B into 10 -> 16 B, `CWE129_large` 44 B into
  40 -> 48 B, `sizeof_*` 8 B into 4 -> 16 B), and `char_type_overrun_memcpy` overflows into the next field of the
  same struct (intra-object).
- SW-T reports overflows as "use after free": the overflowed chunk is always the last one allocated, so the
  overflow hits unallocated memory (tag 0). That is the classification, not a different bug.
- HW mode counts every faulting access (report-only), SW stops at the first failed check (one line per case).

## Timing (CPU cycles, average of 256 calls; Dec 7 values in parentheses)

Per 4 B access, every HW run: load + check 56, store + check 39 (unchecked 54 / 37, cached 12 / 8). SW: 101 / 85,
cached load 13 (was 12). Timer read overhead 30-31.

| alloc new | SW | `TAG_HW` | + LFSR | + retag | + both |
|---|---|---|---|---|---|
| 16 | 156 (151) | 244 (222) | 218 (195) | **204** (345) | **178** (319) |
| 64 | 197 (183) | 383 (362) | 357 (336) | **204** (348) | **178** (320) |
| 256 | 380 (366) | 942 (924) | 917 (898) | **213** (354) | **186** (328) |
| 1024 | 1105 (1072) | 3177 (3173) | 3151 (3147) | **240** (384) | **214** (356) |

| alloc reuse | SW | `TAG_HW` | + LFSR | + retag | + both |
|---|---|---|---|---|---|
| 16 | 208 (208) | 260 (247) | 232 (221) | **243** (304) | **216** (277) |
| 64 | 244 (244) | 400 (388) | 372 (365) | **279** (306) | **252** (279) |
| 256 | 388 (388) | 959 (950) | 932 (924) | **286** (314) | **259** (286) |
| 1024 | 964 (965) | 3194 (3198) | 3168 (3173) | **315** (342) | **288** (315) |

| free | SW | `TAG_HW` | + LFSR | + retag | + both |
|---|---|---|---|---|---|
| 16 | **269** (152) | 262 (263) | 262 (263) | **261** (322) | **261** (322) |
| 64 | **304** (188) | 402 (404) | 402 (403) | **297** (323) | **297** (324) |
| 256 | **450** (332) | 960 (965) | 961 (966) | **305** (331) | **305** (331) |
| 1024 | **1025** (908) | 3196 (3215) | 3197 (3216) | **333** (360) | **333** (360) |

### What the fixes did (retag runs)

- **alloc new: -141 to -144 cycles at every size** (both: 319 -> 178 at 16 B, 356 -> 214 at 1 KB). Before: two
  retags of 3 stores each; now one chunk retag of 2 stores, so 4 control-port stores fewer, about 35 each.
  Predicted: ~180 / ~215. Measured: 178 / 214.
- **reuse and free above 16 B: -26 to -28** (one store fewer per retag, fix 1). One control-port store is
  about 27-35 cycles.
- **reuse and free at 16 B: -61** (fixes 1 + 2: a 3-store retag became one window store). The window store also
  beats the new 2-store retag: 16 B is now 36 cycles cheaper than 64 B (reuse 243 vs 279, free 261 vs 297).
- **Still flat in size:** 16 B to 1 KB adds 26-36 cycles (0.6 per granule, unchanged).
- **HW LFSR saves 26-27 per alloc**, as on Dec 7 (retag vs both). Free doesn't call `tag_gen`.
- **Against the SW baseline (Dec 7 numbers, see the open point below):** with both, alloc new now costs 178 vs
  151 at 16 B (+18 %, was +111 %) and beats software from 64 B up; 1 KB is 5x faster (214 vs 1072). Reuse is
  about even at 64 B (252 vs 244) and faster from 256 B; free is still slower at 16 / 64 B (261 / 297 vs
  152 / 188) and faster from 256 B (305 vs 332; 1 KB 333 vs 908).

## Open: layout effect in the SW and `TAG_HW` runs

Numbers moved in runs whose code path did not change:
- **SW free +117 at every size** (152 -> 269, 908 -> 1025); SW alloc new +5 to +33; SW cached load 12 -> 13.
- **`TAG_HW` / + LFSR:** alloc new +22 at 16 B shrinking to +4 at 1 KB; reuse +13 to -5; free -1 to -19.
  `set_chunk_tags` adds one function call to alloc new in these modes, which explains a few cycles, not 22;
  reuse and free code is unchanged.
- **The `TAG_HW` free path did not move, the SW free path moved by +117.** The SW path reads and writes the
  cached tag table (`tag_tbl_entries`, 1 MB in `.bss`); the HW path doesn't have it. MicroBlaze caches are
  direct-mapped, and linking Juliet moved code (18 -> 93 KB `.text`) and data, so a constant penalty of about
  two cache line misses per call points at a conflict between the tag table lines and other hot data or code.
  Not proven yet.

**Next step:** rebuild the five configurations with `"NO_JULIET"` added to `USER_COMPILE_DEFINITIONS` (main.c then
skips `run_juliet()`, and `--gc-sections` drops the Juliet code) and re-run the benchmarks only. If SW free goes
back to about 152, the layout explanation holds. Those runs then become the benchmark reference set, and this
file stays the Juliet reference. Until then, don't compare SW free from this file with the HW runs: with these
numbers HW free would look faster than SW at 16 B (261 vs 269), which is an artifact.

### Result of the check: layout effect confirmed (SW, `NO_JULIET`, same bitstream)

| SW, 16 / 64 / 256 / 1024 B | Dec 7 | with Juliet | `NO_JULIET` |
|---|---|---|---|
| alloc new | 151 / 183 / 366 / 1072 | 156 / 197 / 380 / 1105 | **150 / 182 / 365 / 1070** |
| alloc reuse | 208 / 244 / 388 / 965 | 208 / 244 / 388 / 964 | **207 / 244 / 387 / 963** |
| free | 152 / 188 / 332 / 908 | 269 / 304 / 450 / 1025 | **151 / 187 / 331 / 907** |

Without Juliet the SW baseline is back to Dec 7 within 1-2 cycles (cached load 12 again; access rows unchanged:
101 / 85). The +117 on free came from linking Juliet, not from code. **Benchmark numbers for the report come from
`NO_JULIET` builds**; this file's benchmark tables (with Juliet) are not used. For the report: with direct-mapped
caches, linking more code moved a 150-cycle operation by about 120 cycles, so every design point is measured with
the same image. The other four `NO_JULIET` runs: pending.

Raw (`NO_JULIET`, SW):
```
timer read overhead: 30 cycles
    16        150        207        151         51
    64        182        244        187         99
   256        365        387        331        291
  1024       1070        963        907       1059
  cached load 12, uncached heap load 54, load + check 101, cached store 8, uncached heap store 37, store + check 85
```

### `NO_JULIET` runs, all five (benchmark reference candidates)

| alloc new / reuse / free | 16 B | 64 B | 256 B | 1 KB |
|---|---|---|---|---|
| SW | 150 / 207 / 151 | 182 / 244 / 187 | 365 / 387 / 331 | 1070 / 963 / 907 |
| `TAG_HW` (before `static inline`) | 244 / 260 / 263 | 383 / 401 / 403 | 942 / 959 / 962 | 3177 / 3195 / 3198 |
| + LFSR (before `static inline`) | 217 / 233 / 263 | 357 / 372 / 403 | 916 / 931 / 962 | 3151 / 3168 / 3197 |
| + retag | 204 / 244 / 262 | 205 / 279 / 298 | 213 / 286 / 306 | 241 / 315 / 335 |
| + both | 177 / 216 / 262 | 178 / 252 / 298 | 186 / 259 / 306 | 214 / 288 / 334 |

Per 4 B access in every run: cached 12 / 8, uncached heap 54 / 37; checked 56 / 39 (HW), 101 / 85 (SW).
Timer overhead 30. Retag runs match the with-Juliet runs within 1-2 cycles.

**`TAG_HW` and + LFSR alloc are +22 (new) and +13 (reuse) over Dec 7, also without Juliet: a codegen side effect of
fix 3, not layout.** Compiling `t_alloc` (mb-gcc -O2) in all five configs, old (Dec 7) vs new code: in `TAG_HW` and
+ LFSR, `set_chunk_tags` (two window loops) is not inlined, so `t_alloc` stops being a leaf function and gets a
stack frame (saves/restores r15, r19, r22-r24) on every call, reuse included (+13), plus the call and
`set_chunk_tags`' own frame on alloc new (+22). SW and both retag configs keep a leaf `t_alloc`. Free doesn't go
through `t_alloc` and is unchanged. Fix: `static inline` on `set_chunk_tags` (checked: `t_alloc` is a leaf with no
calls again in all five configs). Then re-run `TAG_HW` and + LFSR with `NO_JULIET`; expected about 222 / 247 and
195 / 221 (alloc new / reuse, 16 B).

**Re-run after `static inline` (user, Dec 11):** as expected.

| alloc new / reuse / free | 16 B | 64 B | 256 B | 1 KB |
|---|---|---|---|---|
| `TAG_HW` | 221 / 248 / 263 | 361 / 388 / 403 | 920 / 947 / 962 | 3155 / 3183 / 3197 |
| + LFSR | 195 / 220 / 263 | 334 / 360 / 403 | 893 / 919 / 962 | 3129 / 3155 / 3197 |

Access rows and timer overhead as above. Against Dec 7: equal within 1 cycle at 16 B; at 1 KB about 15-18 lower
(about -0.28 cycles per granule in the window loops; free already showed it before the inline fix, so it is
codegen/alignment of the loop, not the fix). Checked with mb-gcc: `static inline` leaves `t_alloc`, `t_free`,
`set_tags` and `mem_init` instruction-for-instruction identical in SW, + retag and + both, so those runs were not
repeated.

## Final benchmark reference (`NO_JULIET`, this bitstream, 16 B / 1 KB)

| | SW | `TAG_HW` | + LFSR | + retag | + both |
|---|---|---|---|---|---|
| load / store + check (4 B) | 101 / 85 | 56 / 39 | 56 / 39 | 56 / 39 | 56 / 39 |
| alloc new | 150 / 1070 | 221 / 3155 | 195 / 3129 | 204 / 241 | **177 / 214** |
| alloc reuse | 207 / 963 | 248 / 3183 | 220 / 3155 | 244 / 315 | **216 / 288** |
| free | 151 / 907 | 263 / 3197 | 263 / 3197 | 262 / 335 | **262 / 334** |
| check whole object | 51 / 1059 | 0 | 0 | 0 | 0 |

64 B and 256 B: the two tables above. With + both: alloc new beats SW from 64 B (178 vs 182, about even) and is 5x
faster at 1 KB; reuse beats SW from 256 B (259 vs 387); free from 256 B (306 vs 331). At 16 B, + both costs +27
(alloc new), +9 (reuse) and +111 (free) over SW; free is the remaining gap (two window reads for validation +
one window store).

## Raw UART output

Self-test: 44/44 in every run, identical to the Dec 7 output apart from the `[mode]` labels and the stack address
in "free of non-heap pointer" (code size). Not repeated here.

SW (no flags), Juliet:
```
--- [SW] Juliet CWE-122/416, pass SW-T ---
[SW SW-T]  1 DETECTED  bad   1  good 0  CWE122 CWE131_loop_01
[SW SW-T]  2 missed    bad   0  good 0  CWE122 CWE131_memcpy_01
[SW SW-T]  3 missed    bad   0  good 0  CWE122 CWE131_memmove_01
[SW SW-T]  4 DETECTED  bad   1  good 0  CWE122 c_CWE805_char_loop_01
[SW SW-T]  5 DETECTED  bad   1  good 0  CWE122 c_CWE805_char_memcpy_01
[SW SW-T]  6 DETECTED  bad   1  good 0  CWE122 c_CWE805_char_memmove_01
[SW SW-T]  7 missed    bad   0  good 0  CWE122 c_CWE805_char_ncat_01
[SW SW-T]  8 DETECTED  bad   1  good 0  CWE122 c_CWE805_char_ncpy_01
[SW SW-T]  9 missed    bad   0  good 0  CWE122 c_CWE805_char_snprintf_01
[SW SW-T] 10 DETECTED  bad   1  good 0  CWE122 c_CWE805_int_loop_01
[SW SW-T] 11 missed    bad   0  good 0  CWE122 c_CWE805_int_memcpy_01
[SW SW-T] 12 DETECTED  bad   1  good 0  CWE122 c_CWE805_int64_t_loop_01
[SW SW-T] 13 missed    bad   0  good 0  CWE122 c_CWE805_int64_t_memcpy_01
[SW SW-T] 14 DETECTED  bad   1  good 0  CWE122 c_CWE805_struct_loop_01
[SW SW-T] 15 missed    bad   0  good 0  CWE122 c_CWE805_struct_memcpy_01
[SW SW-T] 16 DETECTED  bad   1  good 0  CWE122 c_CWE805_wchar_t_loop_01
[SW SW-T] 17 missed    bad   0  good 0  CWE122 c_dest_char_cpy_01
[SW SW-T] 18 missed    bad   0  good 0  CWE122 c_dest_char_cat_01
[SW SW-T] 19 missed    bad   0  good 0  CWE122 CWE135_01
[SW SW-T] 20 missed    bad   0  good 0  CWE122 c_CWE193_char_loop_01
[SW SW-T] 21 missed    bad   0  good 0  CWE122 c_CWE193_char_cpy_01
[SW SW-T] 22 missed    bad   0  good 0  CWE122 c_CWE193_char_memcpy_01
[SW SW-T] 23 missed    bad   0  good 0  CWE122 c_CWE129_large_01
[SW SW-T] 24 missed    bad   0  good 0  CWE122 sizeof_double_01
[SW SW-T] 25 missed    bad   0  good 0  CWE122 sizeof_int64_t_01
[SW SW-T] 26 missed    bad   0  good 0  CWE122 sizeof_struct_01
[SW SW-T] 27 missed    bad   0  good 0  CWE122 char_type_overrun_memcpy_01
[SW SW-T] 28 missed    bad   0  good 0  CWE416 malloc_free_char_01
[SW SW-T] 29 DETECTED  bad   1  good 0  CWE416 malloc_free_int_01
[SW SW-T] 30 DETECTED  bad   1  good 0  CWE416 malloc_free_int64_t_01
[SW SW-T] 31 DETECTED  bad   1  good 0  CWE416 malloc_free_long_01
[SW SW-T] 32 missed    bad   0  good 0  CWE416 malloc_free_struct_01
[SW SW-T] 33 missed    bad   0  good 0  CWE416 malloc_free_wchar_t_01
[SW SW-T] 34 missed    bad   0  good 0  CWE416 return_freed_ptr_01
[SW SW-T] detected 12/34 (CWE-122 9/27, CWE-416 3/7), false positives 0, as predicted 34/34

--- [SW] Juliet CWE-122/416, pass SW+C ---
[SW SW+C]  1-19 DETECTED (bad 1, good 0 each)
[SW SW+C] 20-27 missed   (CWE193 x3, CWE129_large, sizeof x3, char_type_overrun_memcpy)
[SW SW+C] 28-34 DETECTED (bad 1, good 0 each)
[SW SW+C] detected 26/34 (CWE-122 19/27, CWE-416 7/7), false positives 0, as predicted 34/34
```
(SW+C condensed here; every detected case printed one `[taglib]` line, mostly "use after free" at
0xF4000010, `CWE135_01` at 0xA40000F0.)

HW, Juliet (identical in `TAG_HW`, + LFSR, + retag, + both; shown with the `[HW HW]` label):
```
[HW HW]  1 DETECTED  bad   6  good 0  CWE122 CWE131_loop_01
[HW HW]  2 DETECTED  bad   6  good 0  CWE122 CWE131_memcpy_01
[HW HW]  3 DETECTED  bad   6  good 0  CWE122 CWE131_memmove_01
[HW HW]  4 DETECTED  bad  50  good 0  CWE122 c_CWE805_char_loop_01
[HW HW]  5 DETECTED  bad  23  good 0  CWE122 c_CWE805_char_memcpy_01
[HW HW]  6 DETECTED  bad  22  good 0  CWE122 c_CWE805_char_memmove_01
[HW HW]  7 DETECTED  bad  49  good 0  CWE122 c_CWE805_char_ncat_01
[HW HW]  8 DETECTED  bad  25  good 0  CWE122 c_CWE805_char_ncpy_01
[HW HW]  9 DETECTED  bad  25  good 0  CWE122 c_CWE805_char_snprintf_01
[HW HW] 10 DETECTED  bad  48  good 0  CWE122 c_CWE805_int_loop_01
[HW HW] 11 DETECTED  bad  48  good 0  CWE122 c_CWE805_int_memcpy_01
[HW HW] 12 DETECTED  bad 100  good 0  CWE122 c_CWE805_int64_t_loop_01
[HW HW] 13 DETECTED  bad 100  good 0  CWE122 c_CWE805_int64_t_memcpy_01
[HW HW] 14 DETECTED  bad 100  good 0  CWE122 c_CWE805_struct_loop_01
[HW HW] 15 DETECTED  bad 100  good 0  CWE122 c_CWE805_struct_memcpy_01
[HW HW] 16 DETECTED  bad 145  good 0  CWE122 c_CWE805_wchar_t_loop_01
[HW HW] 17 DETECTED  bad  22  good 0  CWE122 c_dest_char_cpy_01
[HW HW] 18 DETECTED  bad  25  good 0  CWE122 c_dest_char_cat_01
[HW HW] 19 DETECTED  bad  46  good 0  CWE122 CWE135_01
[HW HW] 20 missed    bad   0  good 0  CWE122 c_CWE193_char_loop_01
[HW HW] 21 missed    bad   0  good 0  CWE122 c_CWE193_char_cpy_01
[HW HW] 22 missed    bad   0  good 0  CWE122 c_CWE193_char_memcpy_01
[HW HW] 23 missed    bad   0  good 0  CWE122 c_CWE129_large_01
[HW HW] 24 missed    bad   0  good 0  CWE122 sizeof_double_01
[HW HW] 25 missed    bad   0  good 0  CWE122 sizeof_int64_t_01
[HW HW] 26 missed    bad   0  good 0  CWE122 sizeof_struct_01
[HW HW] 27 missed    bad   0  good 0  CWE122 char_type_overrun_memcpy_01
[HW HW] 28 DETECTED  bad  29  good 0  CWE416 malloc_free_char_01
[HW HW] 29 DETECTED  bad   1  good 0  CWE416 malloc_free_int_01
[HW HW] 30 DETECTED  bad   2  good 0  CWE416 malloc_free_int64_t_01
[HW HW] 31 DETECTED  bad   1  good 0  CWE416 malloc_free_long_01
[HW HW] 32 DETECTED  bad   2  good 0  CWE416 malloc_free_struct_01
[HW HW] 33 DETECTED  bad 200  good 0  CWE416 malloc_free_wchar_t_01
[HW HW] 34 DETECTED  bad   6  good 0  CWE416 return_freed_ptr_01
[HW HW] detected 26/34 (CWE-122 19/27, CWE-416 7/7), false positives 0, as predicted 34/34
```

Timing, SW (no flags):
```
timer read overhead: 30 cycles
  size    alloc(new) alloc(reuse)  free     check(whole obj)
    16        156        208        269         51
    64        197        244        304         99
   256        380        388        450        291
  1024       1105        964       1025       1059
  cached load 13, uncached heap load 54, load + check 101, cached store 8, uncached heap store 37, store + check 85
```

Timing, `TAG_HW`:
```
timer read overhead: 31 cycles
    16        244        260        262          0
    64        383        400        402          0
   256        942        959        960          0
  1024       3177       3194       3196          0
  cached load 12, uncached heap load 54, load + check 56, cached store 8, uncached heap store 37, store + check 39
```

Timing, `TAG_HW` + `TAG_HW_LFSR`:
```
timer read overhead: 30 cycles
    16        218        232        262          0
    64        357        372        402          0
   256        917        932        961          0
  1024       3151       3168       3197          0
  per-access rows identical to TAG_HW
```

Timing, `TAG_HW` + `TAG_HW_RETAG`:
```
timer read overhead: 30 cycles
    16        204        243        261          0
    64        204        279        297          0
   256        213        286        305          0
  1024        240        315        333          0
  per-access rows identical to TAG_HW
```

Timing, `TAG_HW` + `TAG_HW_RETAG` + `TAG_HW_LFSR`:
```
timer read overhead: 31 cycles
    16        178        216        261          0
    64        178        252        297          0
   256        186        259        305          0
  1024        214        288        333          0
  per-access rows identical to TAG_HW
```
