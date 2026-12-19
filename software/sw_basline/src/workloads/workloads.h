#ifndef WORKLOADS_H
#define WORKLOADS_H

#include <stdint.h>

/* Runs both workloads in the current mode (build with "WORKLOADS"; main.c calls it
 * instead of the micro-benchmarks). */
void run_workloads(void);

/* One run of a workload on the current heap. Returns a checksum that must be the same
 * in every mode; *info = nodes built (trees) or t_alloc calls (jpeg).
 * checked: SW mode only, binary trees with (1) or without (0) its per-access checks. */
typedef uint32_t (*wl_fn)(int checked, uint32_t* info);
uint32_t wl_trees(int checked, uint32_t* info);
uint32_t wl_jpeg(int checked, uint32_t* info);

#endif
