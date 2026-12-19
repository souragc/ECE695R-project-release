/* Workloads, build with "WORKLOADS" (and "NO_JULIET"): an allocation-heavy kernel
 * (binary trees, trees.c) and an access-heavy real program (the course's JPEG decoder,
 * jpeg_run.c). Every run starts on a fresh heap and prints its cycles and a checksum;
 * the checksum must be the same in every mode.
 *
 * HW modes run each workload twice: check on (report-only, so a false positive is counted
 * instead of trapping) and check off. A checked heap access costs exactly 2 cycles more,
 * so (on - off) / 2 = the number of checked heap accesses, counted by the hardware.
 * SW mode runs binary trees with and without its per-access checks; the decoder has no
 * SW checks (see PROGRESS.md, "Notes for the report and presentation"). */

#include <string.h>
#include "workloads.h"
#include "../taglib/taglib.h"
#include "../taglib/tag_hw.h"
#include "../tag_mode.h"
#include "xtmrctr.h"

static XTmrCtr wl_timer;

static inline uint32_t wl_now(void) {
    return XTmrCtr_GetTimerCounterReg(XPAR_XTMRCTR_0_BASEADDR, 0);
}

/* One timed run on a fresh heap. ctrl: CTRL value for HW modes. Returns cycles. */
static uint32_t run(const char* name, const char* how, wl_fn fn, int checked, uint32_t ctrl) {
    uint32_t info, sum, t0, cyc, fp;

    mem_init();
#ifdef TAG_HW
    te_set_ctrl(ctrl);
    te_write(TE_FAULT_COUNT, 0);
#else
    (void)ctrl;
    memset(tag_tbl_entries, 0, TAG_TBL_SIZE);   /* SW mem_init doesn't clear the table */
    int v0 = violation_counter;
#endif

    t0 = wl_now();
    sum = fn(checked, &info);
    cyc = wl_now() - t0;

#ifdef TAG_HW
    fp = te_read(TE_FAULT_COUNT);
    te_set_ctrl(0);
#else
    fp = violation_counter - v0;
#endif
    xil_printf("[%s] %-5s %-9s %10d cycles  checksum 0x%08x  %s %d  false positives %d\r\n",
               TAG_MODE, name, how, (int)cyc, (unsigned)sum,
               fn == wl_trees ? "nodes" : "allocs", (int)info, (int)fp);
    return cyc;
}

#ifdef TAG_HW
/* HW: check on and off, and the number of checked heap accesses from the difference */
static void on_off(const char* name, wl_fn fn) {
    uint32_t on  = run(name, "check on",  fn, 0, CTRL_CHECK | CTRL_REPORT);
    uint32_t off = run(name, "check off", fn, 0, 0);
    xil_printf("[%s] %-5s checked heap accesses (on - off) / 2 = %d\r\n",
               TAG_MODE, name, (int)((on - off) / 2));
}
#endif

void run_workloads(void) {
    XTmrCtr_Initialize(&wl_timer, XPAR_XTMRCTR_0_BASEADDR);
    XTmrCtr_SetOptions(&wl_timer, 0, 0);        /* timer 0: count up, no reload, no IRQ */
    XTmrCtr_Reset(&wl_timer, 0);
    XTmrCtr_Start(&wl_timer, 0);

    xil_printf("\r\n--- [%s] workloads (cycles @ 100 MHz) ---\r\n", TAG_MODE);
#ifdef TAG_HW
    on_off("trees", wl_trees);
    on_off("jpeg", wl_jpeg);
#else
    run("trees", "checked", wl_trees, 1, 0);
    run("trees", "unchecked", wl_trees, 0, 0);
    run("jpeg", "unchecked", wl_jpeg, 0, 0);
#endif
    xil_printf("--- [%s] end workloads ---\r\n", TAG_MODE);
}
