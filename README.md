# Hardware Memory Tagging for an Unmodified MicroBlaze SoC

ECE 695R final project. A bus-side AXI Tag Engine adds MTE-style memory tagging (4-bit tags on 16-byte
granules) to an unmodified MicroBlaze on the RealDigital Urbana board (Spartan-7 XC7S50). It checks every
heap access for 2 extra cycles. See `report.pdf` for the design and results.

## Contents

| Path | Contents |
|---|---|
| `hardware/vivado/` | Vivado 2026.1 project. RTL in `project.srcs/sources_1/` (`tag_engine.v`, `tag_tbl.v`, `axilite.v`), block design in `sources_1/bd/system/`, testbenches in `sim_1/` |
| `hardware/bitstream/`, `hardware/xsa/` | Final build |
| `hardware/reports/` | Utilization, timing and power reports |
| `software/sw_basline/src/` | MicroBlaze app: tagging library and allocator (`taglib/`), micro-benchmarks (`main.c`), Juliet tests (`juliet/`), workloads (`workloads/`) |
| `juliet/`, `workloads_host/` | Dry runs on a PC (no board) |
| `results/` | Board measurement logs |
| `figures/` | Figure scripts and diagram sources |

## Build and run

1. **Hardware:** open `hardware/vivado/project.xpr`, or use the prebuilt bitstream and XSA.
2. **Software:** in Vitis 2026.1, create a standalone platform for `microblaze_0` from
   `hardware/xsa/hw_lfsr_retag_3improves.xsa`, then an application with the sources in
   `software/sw_basline/src`.
3. **Design point:** set `USER_COMPILE_DEFINITIONS` in `UserConfig.cmake`. All design points use the same
   bitstream.

   | Design point | Defines |
   |---|---|
   | SW | (none) |
   | HW | `TAG_HW` |
   | HW+LFSR | `TAG_HW`, `TAG_HW_LFSR` |
   | HW+retag | `TAG_HW`, `TAG_HW_RETAG` |
   | HW+retag+LFSR | `TAG_HW`, `TAG_HW_RETAG`, `TAG_HW_LFSR` |

   Add `WORKLOADS` to run the workloads instead of the micro-benchmarks. Add `NO_JULIET` to leave out the
   Juliet tests; use it for timing runs. Results print on the UART at 115200 baud.
4. **PC dry runs:** `sh juliet/host/run.sh` or `sh workloads_host/run.sh` (Linux or WSL, gcc).

## Third-party code

- JPEG decoder: libjpeg 6a. This software is based in part on the work of the Independent JPEG Group.
- Juliet tests: NIST Juliet C/C++ test suite v1.3 (public domain).
- Binary trees: based on the binary-trees benchmark of the Computer Language Benchmarks Game.
