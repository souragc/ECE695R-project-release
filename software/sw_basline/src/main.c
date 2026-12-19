#include "taglib/taglib.h"
#include "taglib/tag_hw.h"
#include "tag_mode.h"
#include "juliet/juliet.h"
#include "workloads/workloads.h"
#include "xil_cache.h"
#include "xil_exception.h"
#include "mb_interface.h"
#include "xtmrctr.h"

static int tests = 0, fails = 0;

static void result(const char* name, bool pass) {
    tests++;
    if (!pass)
        fails++;
    xil_printf("[%s] %s  %s\r\n", TAG_MODE, pass ? "PASS" : "FAIL", name);
}

/* Is an access of `size` bytes at p allowed?
 * SW: t_check. HW: load the first and last byte through p and let the engine
 * check them (needs report-only mode); a new fault means "not allowed". */
static bool access_ok(void* p, int size) {
#ifndef TAG_HW
    return t_check(p, size);
#else
    uint32_t before = te_read(TE_FAULT_COUNT);
    (void)*(volatile char*)p;
    (void)*((volatile char*)p + size - 1);
    return te_read(TE_FAULT_COUNT) == before;
#endif
}

#ifdef TAG_HW
/* the kind of the last HW fault, from the memory tag in FAULT_INFO[3:0] */
static enum KIND hw_kind(void) {
    uint8_t mem = te_read(TE_FAULT_INFO) & 0xF;
    return mem == reserved_head ? HEAP_OVERFLOW : mem == reserved_0 ? USE_AFTER_FREE : TAG_MISMATCH;
}
#endif

/* the access must be allowed and report nothing */
static void expect_ok(const char* name, void* p, int size) {
    int before = violation_counter;
    bool ok = access_ok(p, size);
    result(name, ok && violation_counter == before);
}

/* the access must fail with a violation of `kind` */
static void expect_violation(const char* name, void* p, int size, enum KIND kind) {
    int before = violation_counter;
    bool ok = access_ok(p, size);
#ifndef TAG_HW
    result(name, !ok && violation_counter == before + 1 && last_violation == kind);
#else
    (void)before;
    result(name, !ok && hw_kind() == kind);
#endif
}

/* t_free must refuse with exactly one violation of `kind` */
static void expect_bad_free(const char* name, void* p, enum KIND kind) {
    int before = violation_counter;
    t_free(p);
    result(name, violation_counter == before + 1 && last_violation == kind);
}

static char not_heap[32] __attribute__((aligned(16)));

/* ------------------------------------------------------------------------
 * Pass-through Tag Engine (HW week 1). The engine clears address bits
 * [30:27] before forwarding to the MIG, so every tagged alias of a heap word
 * must reach the same DDR bytes as the stripped address. No t_check here:
 * this tests the hardware path, not the tag check.
 * Without the engine, a tagged address has no slave behind the SmartConnect
 * (decode error, data bus exception): the CPU either hangs or reads garbage.
 * Each step prints before it runs, so the last UART line shows where it stopped.
 * ---------------------------------------------------------------------- */
static void test_passthrough(void) {
    enum { WORDS = 16 };
    xil_printf("--- [%s] pass-through engine ---\r\n", TAG_MODE);

    uint32_t* obj = t_alloc(WORDS * 4);
    if (obj == NULL) {
        result("pass-through: alloc", false);
        return;
    }
    volatile uint32_t* raw = strip(obj);
    volatile uint32_t* tagged = obj;
    xil_printf("      tagged = 0x%08x (tag %d), raw = 0x%08x\r\n",
               (unsigned)(uintptr_t)tagged, tag(obj), (unsigned)(uintptr_t)raw);
    bool ok;

    /* 1. store untagged, load tagged */
    xil_printf("      step 1: store untagged, load tagged\r\n");
    for (int i = 0; i < WORDS; i++)
        raw[i] = 0xA5A50000u | i;
    ok = true;
    for (int i = 0; i < WORDS; i++)
        ok = ok && tagged[i] == (0xA5A50000u | i);
    result("pass-through: store untagged, load tagged", ok);

    /* 2. store tagged, load untagged */
    xil_printf("      step 2: store tagged, load untagged\r\n");
    for (int i = 0; i < WORDS; i++)
        tagged[i] = 0x5A5A0000u | i;
    ok = true;
    for (int i = 0; i < WORDS; i++)
        ok = ok && raw[i] == (0x5A5A0000u | i);
    result("pass-through: store tagged, load untagged", ok);

    /* 3. All 16 tag values alias the same word: store through alias t,
     *    load back untagged and through a different alias (15 - t). */
    xil_printf("      step 3: all 16 tags on one word\r\n");
    ok = true;
    for (int t = 0; t < 16; t++) {
        volatile uint32_t* alias = do_tag((void*)raw, t);
        volatile uint32_t* other = do_tag((void*)raw, 15 - t);
        *alias = 0xC0DE0000u | t;
        ok = ok && *raw == (0xC0DE0000u | t) && *other == (0xC0DE0000u | t);
    }
    result("pass-through: all 16 tags reach the same word", ok);

    /* 4. Byte stores through a tagged pointer change only their own byte.
     *    The engine sits on a 64-bit bus, so this walks all 8 WSTRB lanes. */
    xil_printf("      step 4: byte stores through a tagged pointer\r\n");
    volatile uint8_t* raw_b = (volatile uint8_t*)raw;
    volatile uint8_t* tagged_b = (volatile uint8_t*)tagged;
    ok = true;
    for (int lane = 0; lane < 8; lane++) {
        raw[0] = 0;
        raw[1] = 0;
        tagged_b[lane] = 0x80 | lane;
        for (int j = 0; j < 8; j++)
            ok = ok && raw_b[j] == (j == lane ? (0x80 | lane) : 0);
    }
    result("pass-through: byte store changes only its byte lane", ok);

    t_free(obj);
}

/* ------------------------------------------------------------------------
 * HW tag check (week 2), through the engine's control port.
 * One granule of a fresh chunk gets memory tag 5, then is accessed with
 * pointer tag 5 (good), 6 (bad) and 0 (raw). Ends with CTRL = 0 and the
 * tag back at 0, so the benchmarks run exactly as in the baseline.
 * ---------------------------------------------------------------------- */
static volatile int bus_errors;
static volatile uint32_t bus_error_addr;

/* data bus exception: the BSP returns to the instruction after the faulting one */
static void on_bus_error(void* data) {
    (void)data;
    bus_errors++;
    bus_error_addr = mfear();       /* address of the faulting access */
}

static void test_hw(void) {
    xil_printf("--- [%s] HW tag check ---\r\n", TAG_MODE);

    /* 1. Registers and tag window (check off) */
    result("hw: CTRL is 0 after reset (check off)", te_read(TE_CTRL) == 0);
    te_set_ctrl(CTRL_CHECK | CTRL_REPORT);
    result("hw: CTRL write/read back", te_read(TE_CTRL) == (CTRL_CHECK | CTRL_REPORT));
    te_set_ctrl(0);

    /* restore the old tags afterwards: in TAG_HW mode the window holds the allocator's tags */
    void* first = (void*)HEAP_BASE;
    void* last  = (void*)(HEAP_BASE + HW_HEAP_SIZE - ALIGNMENT);
    uint8_t old_first = hw_get_tag(first), old_last = hw_get_tag(last);
    hw_set_tag(first, 0xA);
    hw_set_tag(last, 0xB);
    result("hw: window write/read back (first and last granule)",
           hw_get_tag(first) == 0xA && hw_get_tag(last) == 0xB);
    hw_set_tag(first, old_first);
    hw_set_tag(last, old_last);

    te_write(TE_FAULT_COUNT, 0);
    result("hw: FAULT_COUNT clears", te_read(TE_FAULT_COUNT) == 0);

    uint32_t* obj = t_alloc(64);
    if (obj == NULL) {
        result("hw: alloc", false);
        return;
    }
    volatile uint32_t* raw  = strip(obj);
    volatile uint32_t* good = do_tag((void*)raw, 5);
    volatile uint32_t* bad  = do_tag((void*)raw, 6);
    volatile uint32_t v;
    uint8_t old_tag = hw_get_tag((void*)raw);
    raw[0] = 0x11111111;
    hw_set_tag((void*)raw, 5);

    /* 2. Report-only: wrong tags are counted, accesses still go through */
    te_set_ctrl(CTRL_CHECK | CTRL_REPORT);

    v = *good;
    *good = 0x22222222;
    result("hw report: right tag, no fault", te_read(TE_FAULT_COUNT) == 0 && v == 0x11111111);

    v = *bad;
    result("hw report: wrong-tag load counted, data returned",
           te_read(TE_FAULT_COUNT) == 1 && v == 0x22222222);
    result("hw report: load FAULT_ADDR / FAULT_INFO (0x065)",
           te_read(TE_FAULT_ADDR) == (uintptr_t)bad && te_read(TE_FAULT_INFO) == 0x065);

    *bad = 0x33333333;
    result("hw report: wrong-tag store counted, FAULT_INFO 0x165",
           te_read(TE_FAULT_COUNT) == 2 && te_read(TE_FAULT_INFO) == 0x165);
    result("hw report: wrong-tag store still done", *good == 0x33333333);

    v = *raw;
    result("hw report: untagged pointer is checked too (0x005)",
           te_read(TE_FAULT_COUNT) == 3 && te_read(TE_FAULT_INFO) == 0x005);
    xil_printf("      FAULT_COUNT %d, FAULT_ADDR 0x%08x, FAULT_INFO 0x%03x\r\n",
               te_read(TE_FAULT_COUNT), te_read(TE_FAULT_ADDR), te_read(TE_FAULT_INFO));

    /* 3. Enforce: wrong tags raise a data bus exception (SLVERR) */
    Xil_ExceptionRegisterHandler(XIL_EXCEPTION_ID_M_AXI_D_EXCEPTION, on_bus_error, NULL);
    microblaze_enable_exceptions();
    te_write(TE_FAULT_COUNT, 0);
    bus_errors = 0;
    te_set_ctrl(CTRL_CHECK);

    v = *good;
    result("hw enforce: right tag, no exception", bus_errors == 0 && v == 0x33333333);

    v = *bad;
    result("hw enforce: wrong-tag load traps", bus_errors == 1 && bus_error_addr == (uintptr_t)bad);

    *bad = 0x44444444;
    result("hw enforce: wrong-tag store traps", bus_errors == 2 && bus_error_addr == (uintptr_t)bad);
    result("hw enforce: wrong-tag store was dropped", *good == 0x33333333);
    result("hw enforce: both counted in FAULT_COUNT", te_read(TE_FAULT_COUNT) == 2);

    /* cleanup */
    te_set_ctrl(0);
    microblaze_disable_exceptions();
    hw_set_tag((void*)raw, old_tag);    /* TAG_HW: t_free checks this tag */
    t_free(obj);
}

/* Turn the HW check on (TAG_HW_CTRL) or off. No-op in the SW baseline. */
static void hw_check(bool on) {
#ifdef TAG_HW
    te_set_ctrl(on ? TAG_HW_CTRL : 0);
#else
    (void)on;
#endif
}

/* ------------------------------------------------------------------------
 * Baseline timing. AXI Timer 0 runs free (count up) on the 100 MHz system
 * clock, the same clock as MicroBlaze, so 1 tick = 1 CPU cycle. Each number
 * is the average over BENCH_N calls, timed as one batch, so the cost of
 * reading the timer (printed first) is spread out and negligible.
 * ---------------------------------------------------------------------- */

#define BENCH_N 256

static XTmrCtr timer;
static char* ptrs[BENCH_N];
static volatile uint32_t sink;      /* keeps the compiler from deleting loads */

static inline uint32_t now(void) {
    return XTmrCtr_GetTimerCounterReg(XPAR_XTMRCTR_0_BASEADDR, 0);
}

/* Bench-only: forget all chunks so every measurement starts on an empty heap
 * (no leftover free list from earlier runs). */
static void bench_reset_heap(void) {
    free_list = NULL;
    current_heap_high = (void*)HEAP_BASE;
    mem_init();
}

/* alloc (fresh / from free list), free, and a whole-object check for one size */
static void bench_alloc_free(int size) {
    uint32_t t0, cyc_alloc, cyc_check, cyc_free, cyc_reuse;
    bench_reset_heap();

    t0 = now();
    for (int i = 0; i < BENCH_N; i++)
        ptrs[i] = t_alloc(size);
    cyc_alloc = now() - t0;

    t0 = now();
    for (int i = 0; i < BENCH_N; i++)
        check(ptrs[i], size);           /* TAG_HW: no SW check, so ~0 */
    cyc_check = now() - t0;

    t0 = now();
    for (int i = 0; i < BENCH_N; i++)
        t_free(ptrs[i]);
    cyc_free = now() - t0;

    t0 = now();
    for (int i = 0; i < BENCH_N; i++)
        ptrs[i] = t_alloc(size);
    cyc_reuse = now() - t0;

    for (int i = 0; i < BENCH_N; i++)
        t_free(ptrs[i]);

    xil_printf("%6d %10d %10d %10d %10d\r\n", size,
               (int)(cyc_alloc / BENCH_N), (int)(cyc_reuse / BENCH_N),
               (int)(cyc_free / BENCH_N), (int)(cyc_check / BENCH_N));
}

/* cost of one 4 B load/store: cached, uncached heap, and uncached heap + check */
static void bench_access(void) {
    enum { WORDS = 256, REPS = 4, ACCESSES = WORDS * REPS };
    static uint32_t cached_buf[WORDS];
    volatile uint32_t* cbuf = cached_buf;

    bench_reset_heap();
    uint32_t* obj = t_alloc(WORDS * 4);                  /* tagged, 1 KB */
    volatile uint32_t* raw = strip(obj);
    uint32_t sum = 0, t0, c_ld, u_ld, chk_ld, c_st, u_st, chk_st;

    t0 = now();
    for (int r = 0; r < REPS; r++)
        for (int i = 0; i < WORDS; i++)
            sum += cbuf[i];
    c_ld = now() - t0;

    /* "uncached" = check off; "+ check" = SW check + strip, or (TAG_HW) the engine's check */
    hw_check(false);
    t0 = now();
    for (int r = 0; r < REPS; r++)
        for (int i = 0; i < WORDS; i++)
            sum += raw[i];
    u_ld = now() - t0;

    hw_check(true);
    t0 = now();
    for (int r = 0; r < REPS; r++)
        for (int i = 0; i < WORDS; i++) {
            check(obj + i, 4);
            sum += *(volatile uint32_t*)get_ptr(obj + i);
        }
    chk_ld = now() - t0;

    t0 = now();
    for (int r = 0; r < REPS; r++)
        for (int i = 0; i < WORDS; i++)
            cbuf[i] = i;
    c_st = now() - t0;

    hw_check(false);
    t0 = now();
    for (int r = 0; r < REPS; r++)
        for (int i = 0; i < WORDS; i++)
            raw[i] = i;
    u_st = now() - t0;

    hw_check(true);
    t0 = now();
    for (int r = 0; r < REPS; r++)
        for (int i = 0; i < WORDS; i++) {
            check(obj + i, 4);
            *(volatile uint32_t*)get_ptr(obj + i) = i;
        }
    chk_st = now() - t0;

    sink = sum;
    t_free(obj);

    xil_printf("per 4 B access (avg of %d):\r\n", ACCESSES);
    xil_printf("  cached load            %6d\r\n", (int)(c_ld / ACCESSES));
    xil_printf("  uncached heap load     %6d\r\n", (int)(u_ld / ACCESSES));
    xil_printf("  uncached load + check  %6d\r\n", (int)(chk_ld / ACCESSES));
    xil_printf("  cached store           %6d\r\n", (int)(c_st / ACCESSES));
    xil_printf("  uncached heap store    %6d\r\n", (int)(u_st / ACCESSES));
    xil_printf("  uncached store + check %6d\r\n", (int)(chk_st / ACCESSES));
}

static void run_benchmarks(void) {
    if (XTmrCtr_Initialize(&timer, XPAR_XTMRCTR_0_BASEADDR) != XST_SUCCESS) {
        xil_printf("timer init failed, skipping benchmarks\r\n");
        return;
    }
    XTmrCtr_SetOptions(&timer, 0, 0);       /* timer 0: count up, no reload, no IRQ */
    XTmrCtr_Reset(&timer, 0);
    XTmrCtr_Start(&timer, 0);

#ifdef TAG_HW
    xil_printf("\r\n--- [%s] timing, CTRL = %d (cycles @ %d MHz) ---\r\n",
               TAG_MODE, TAG_HW_CTRL, (int)(XPAR_XTMRCTR_0_CLOCK_FREQUENCY / 1000000));
    te_write(TE_FAULT_COUNT, 0);
#else
    xil_printf("\r\n--- [%s] baseline timing (cycles @ %d MHz) ---\r\n",
               TAG_MODE, (int)(XPAR_XTMRCTR_0_CLOCK_FREQUENCY / 1000000));
#endif
#ifndef __OPTIMIZE__
    xil_printf("WARNING: built with -O0, numbers are not representative\r\n");
#endif
    uint32_t a = now(), b = now();
    xil_printf("timer read overhead: %d cycles\r\n", (int)(b - a));

    int before = violation_counter;

    xil_printf("avg of %d calls:\r\n", BENCH_N);
    xil_printf("  size    alloc(new) alloc(reuse)  free     check(whole obj)\r\n");
    bench_alloc_free(16);
    bench_alloc_free(64);
    bench_alloc_free(256);
    bench_alloc_free(1024);
    bench_access();

    if (violation_counter != before)
        xil_printf("WARNING: %d violations during timing, numbers include printing\r\n",
                   violation_counter - before);
#ifdef TAG_HW
    if (te_read(TE_FAULT_COUNT) != 0)
        xil_printf("WARNING: %d HW faults during timing\r\n", (int)te_read(TE_FAULT_COUNT));
    hw_check(false);
#endif
    xil_printf("--- [%s] end timing ---\r\n", TAG_MODE);
}

int main() {
    Xil_ICacheEnable();
    Xil_DCacheEnable();
    mem_init();
#ifdef TAG_HW
    /* self-test in report-only mode: faults are counted, accesses still complete */
    te_set_ctrl(CTRL_CHECK | CTRL_REPORT);
    te_write(TE_FAULT_COUNT, 0);
    xil_printf("\r\n--- [%s] taglib self-test (checks done by the engine) ---\r\n", TAG_MODE);
#else
    xil_printf("\r\n--- [%s] taglib self-test ---\r\n", TAG_MODE);
#endif

    /* 1. Allocation layout. 40 B -> 48 B user region (3 granules) + 16 B header.
     *    q is allocated right after p, so overflowing p lands on q's header. */
    char* p = t_alloc(40);
    char* q = t_alloc(40);
    result("alloc returns non-NULL", p != NULL && q != NULL);
    if (p == NULL || q == NULL) {
        xil_printf("--- aborting: allocator returned NULL ---\r\n");
        return 1;
    }
    xil_printf("      p = 0x%08x (tag %d), q = 0x%08x (tag %d)\r\n",
               (unsigned)(uintptr_t)p, tag(p), (unsigned)(uintptr_t)q, tag(q));
    result("pointer tag in 1..14", tag(p) >= 1 && tag(p) <= 14);
    result("user pointer is 16 B aligned", ((uintptr_t)strip(p) % ALIGNMENT) == 0);
    result("header granule tagged 15", mem_tag((char*)strip(p) - HEADER) == reserved_head);
    result("q placed right after p", (char*)strip(q) == (char*)strip(p) + 64);

    /* 2. The uncached heap window is actually readable/writable. */
    char* raw = get_ptr(p);
    for (int i = 0; i < 40; i++)
        raw[i] = (char)i;
    bool rw = true;
    for (int i = 0; i < 40; i++)
        rw = rw && (raw[i] == (char)i);
    result("uncached heap read/write", rw);

    /* 3. Bounds. */
    expect_ok("in bounds: whole object", p, 40);
    expect_ok("in bounds: last byte", p + 39, 1);
    expect_ok("slack in last granule NOT detected (16 B granularity)", p + 40, 8);
    expect_violation("overflow into next header", p + 48, 1, HEAP_OVERFLOW);
    expect_violation("access straddling into next header", p + 44, 8, HEAP_OVERFLOW);
    expect_violation("underflow into own header", p - 1, 1, HEAP_OVERFLOW);
    if (tag(p) != tag(q))
        expect_violation("p's tag used on q's memory", do_tag(strip(q), tag(p)), 1, TAG_MISMATCH);
    else
        xil_printf("[%s] SKIP  cross-chunk test (p and q drew the same tag)\r\n", TAG_MODE);
    int local = 0;
    expect_ok("non-heap pointer is ignored", &local, sizeof local);

    /* 4. Free, use-after-free, double free. */
    t_free(p);
    result("free retags user granules to 0", mem_tag(p) == reserved_0 && mem_tag(p + 32) == reserved_0);
    expect_violation("use after free", p, 1, USE_AFTER_FREE);
    expect_bad_free("double free", p, DOUBLE_FREE);

    /* 5. Reuse: same chunk comes back with a fresh tag. */
    char* r = t_alloc(40);
    result("freed chunk is reused", r != NULL && strip(r) == strip(p));
    if (r != NULL && tag(r) != tag(p)) {
        expect_violation("stale pointer after reuse", p, 1, TAG_MISMATCH);
        expect_bad_free("free through stale pointer", p, INVALID_FREE);
    } else {
        xil_printf("[%s] SKIP  stale-pointer tests (new tag equals old tag, 1/14 chance)\r\n", TAG_MODE);
    }

    /* 6. Invalid frees. */
    expect_bad_free("free of interior pointer (aligned)", r + 16, NOT_CHUNK_START);
    expect_bad_free("free of interior pointer (unaligned)", r + 4, BAD_ALIGN);
    expect_bad_free("free of non-heap pointer", not_heap, INVALID_ADDR);
    int before = violation_counter;
    t_free(NULL);
    t_free(r);
    t_free(q);
    result("free(NULL) and valid frees report nothing", violation_counter == before);

    /* 7. No false positives under churn: random sizes, random free order. */
    {
        enum { SLOTS = 32, ROUNDS = 2000 };
        char* live[SLOTS] = {0};
        int len[SLOTS] = {0};
        uint32_t seed = 12345;
        int before_churn = violation_counter;
        bool all_allocs_ok = true, all_accesses_ok = true;

        for (int i = 0; i < ROUNDS; i++) {
            seed = seed * 1103515245u + 12345u;
            int s = (seed >> 16) % SLOTS;
            int n = 1 + (int)((seed >> 4) % 300);
            if (live[s]) {
                all_accesses_ok &= access_ok(live[s], len[s]);
                t_free(live[s]);
            }
            live[s] = t_alloc(n);
            len[s] = n;
            if (live[s] == NULL)
                all_allocs_ok = false;
            else
                all_accesses_ok &= access_ok(live[s], n);
        }
        for (int s = 0; s < SLOTS; s++) {
            if (live[s]) {
                all_accesses_ok &= access_ok(live[s], len[s]);
                t_free(live[s]);
            }
        }
        result("2000 random alloc/check/free rounds: no false positives",
               all_allocs_ok && all_accesses_ok && violation_counter == before_churn);
    }

    /* 8. Hardware path: tagged pointers dereferenced directly (needs the engine).
     *    It also uses untagged pointers, so the check must be off (TAG_HW). */
    hw_check(false);
    test_passthrough();

    /* 9. HW tag check: control port, report-only and enforce mode. */
    test_hw();

    xil_printf("--- [%s] %d tests, %d failed ---\r\n", TAG_MODE, tests, fails);

    /* 10. Juliet CWE-122/416 detection (juliet/). Build with "NO_JULIET" for benchmark runs:
     *     --gc-sections then drops the Juliet code, so the code/data layout matches the earlier runs. */
#ifndef NO_JULIET
    run_juliet();
#endif

    /* 11. Build with "WORKLOADS" to run the workloads (workloads/) instead of the micro-benchmarks. */
#ifdef WORKLOADS
    run_workloads();
    (void)run_benchmarks;          /* not run in workload builds */
#else
    run_benchmarks();
#endif
    return 0;
}
