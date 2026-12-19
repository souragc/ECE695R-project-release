#ifndef TAG_HW_H
#define TAG_HW_H

/* Tag Engine control port (hardware/.../axilite.v) */

#include "taglib.h"
#include "xil_io.h"

#define TE_BASE         XPAR_TAG_ENGINE_0_BASEADDR      /* 0x5000_0000 */
#define TE_CTRL         (TE_BASE + 0x00)
#define TE_FAULT_COUNT  (TE_BASE + 0x04)                /* any write clears it */
#define TE_FAULT_ADDR   (TE_BASE + 0x08)                /* last faulting address, tag included */
#define TE_FAULT_INFO   (TE_BASE + 0x0C)                /* [8] write, [7:4] pointer tag, [3:0] memory tag */
#define TE_RETAG_BASE   (TE_BASE + 0x10)                /* heap address of the first granule, pointer tag ignored */
#define TE_RETAG_TAG    (TE_BASE + 0x18)                /* [22:4] len in bytes, [3:0] tag; the write starts the retag, its B returns when done */
#define TE_RETAG_CHUNK  (TE_BASE + 0x1C)                /* same as RETAG_TAG, but the first granule gets 15 (chunk header) */
#define TE_LFSR         (TE_BASE + 0x20)                /* read: next tag (1-14), same sequence as SW tag_gen; write: seed (0 = 0xACE1) */
#define TE_WINDOW       (TE_BASE + 0x100000)            /* tag of granule i at TE_WINDOW + 4*i */

/* CTRL bits */
#define CTRL_CHECK      0x1     /* check heap accesses */
#define CTRL_REPORT     0x2     /* report only: count the fault but let the access through */
#ifndef TAG_HW_CTRL
#define TAG_HW_CTRL CTRL_CHECK
#endif
#define HW_HEAP_SIZE    (4 * MB)    /* the engine checks only the first 4 MB of the heap */

static inline uint32_t te_read(uint32_t reg)              { return Xil_In32(reg); }
static inline void     te_write(uint32_t reg, uint32_t v) { Xil_Out32(reg, v); }

/* Set CTRL, and read it back so the change is in place before the next heap access */
static inline void te_set_ctrl(uint32_t v) {
    Xil_Out32(TE_CTRL, v);
    (void)Xil_In32(TE_CTRL);
}

/* Window address of the granule that holds p (pointer tag ignored) */
static inline uint32_t te_slot(void* p) {
    return TE_WINDOW + 4 * (((uintptr_t)strip(p) - HEAP_BASE) >> 4);
}

static inline void    hw_set_tag(void* p, uint8_t t) { Xil_Out32(te_slot(p), t); }
static inline uint8_t hw_get_tag(void* p)            { return Xil_In32(te_slot(p)) & 0xF; }

#endif
