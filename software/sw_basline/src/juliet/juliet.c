/* Juliet CWE-122/416 subset (juliet/SUBSET.md) on the tagged heap.
 *
 * Each case's bad() and good() runs on a fresh heap (mem_init); the result is the
 * number of reports it caused: violation_counter (SW) or FAULT_COUNT (HW, report-only).
 * Detected = bad() > 0; good() must stay at 0.
 *   SW: two passes. SW-T checks only the heap accesses in the test code (H()),
 *       SW+C also checks before each library or print-helper call (j_libcheck).
 *       The first failed check ends the case (longjmp), like HWASan's abort.
 *   HW: one pass in report-only mode; the engine checks every access, library
 *       code included. Overflowing stores still happen, but in every bad() the
 *       overflowed chunk is the last one allocated, so they land in unused heap. */

#define JULIET_SUPPORT      /* the real library calls, not the j_ wrappers */
#include "std_testcase.h"
#include "juliet.h"
#include "../tag_mode.h"
#include <setjmp.h>
#include <stdarg.h>
#ifdef TAG_HW
#include "../taglib/tag_hw.h"
#endif

static volatile uint32_t sink;      /* the print helpers read into this */
#ifndef TAG_HW
static jmp_buf abort_case;          /* a failed SW check ends the case */
static int libcheck;                /* SW+C pass: check before library and helper calls */
#endif

/* A library or helper call will touch n bytes at p: check them (SW+C pass only) and
 * return the pointer to use (tag stripped in SW). */
static void* lib(const void* p, size_t n) {
#ifndef TAG_HW
    if (libcheck && n > 0 && !check((void*)p, n))
        longjmp(abort_case, 1);
#else
    (void)n;
#endif
    return get_ptr((void*)p);
}

/* ---- allocator and test-code accesses ---- */

void* j_calloc(size_t n, size_t size) {
    void* p = t_alloc(n * size);
    if (p != NULL)
        memset(get_ptr(p), 0, n * size);
    return p;
}

#ifndef TAG_HW
void* j_access(void* p, int size) {     /* H() */
    if (!check(p, size))
        longjmp(abort_case, 1);
    return get_ptr(p);
}
#endif

/* ---- print helpers: read like Juliet's io.c, print nothing ---- */

void printLine(const char* line) {
    if (line != NULL)
        sink += strlen(lib(line, strlen(get_ptr((void*)line)) + 1));
}
void printWLine(const wchar_t* line) {
    if (line != NULL)
        sink += wcslen(lib(line, (wcslen(get_ptr((void*)line)) + 1) * sizeof(wchar_t)));
}
void printIntLine(int n)            { sink += n; }
void printLongLine(long n)          { sink += n; }
void printLongLongLine(int64_t n)   { sink += (uint32_t)n; }
void printDoubleLine(double d)      { sink += (d != 0); }
void printStructLine(const twoIntsStruct* s) {
    const twoIntsStruct* p = lib(s, sizeof *s);
    sink += p->intOne + p->intTwo;
}

/* ---- SW: library calls (std_testcase.h maps the real names here) ---- */

#ifndef TAG_HW
static size_t min(size_t a, size_t b) { return a < b ? a : b; }
static size_t len(const char* s) { return strlen(get_ptr((void*)s)); }
static size_t wlen(const wchar_t* s) { return wcslen(get_ptr((void*)s)); }

void* j_memcpy(void* d, const void* s, size_t n) {
    memcpy(lib(d, n), lib(s, n), n);
    return d;
}
void* j_memmove(void* d, const void* s, size_t n) {
    memmove(lib(d, n), lib(s, n), n);
    return d;
}
void* j_memset(void* d, int c, size_t n) {
    memset(lib(d, n), c, n);
    return d;
}
wchar_t* j_wmemset(wchar_t* d, wchar_t c, size_t n) {
    wmemset(lib(d, n * sizeof(wchar_t)), c, n);
    return d;
}
char* j_strcpy(char* d, const char* s) {
    size_t n = len(s) + 1;
    strcpy(lib(d, n), lib(s, n));
    return d;
}
char* j_strcat(char* d, const char* s) {
    size_t ns = len(s) + 1;
    strcat(lib(d, len(d) + ns), lib(s, ns));
    return d;
}
char* j_strncpy(char* d, const char* s, size_t n) {
    strncpy(lib(d, n), lib(s, min(len(s) + 1, n)), n);
    return d;
}
char* j_strncat(char* d, const char* s, size_t n) {
    size_t ns = min(len(s), n);
    strncat(lib(d, len(d) + ns + 1), lib(s, ns), n);
    return d;
}
wchar_t* j_wcscpy(wchar_t* d, const wchar_t* s) {
    size_t n = (wlen(s) + 1) * sizeof(wchar_t);
    wcscpy(lib(d, n), lib(s, n));
    return d;
}
size_t j_strlen(const char* s) {
    return strlen(lib(s, len(s) + 1));
}
size_t j_wcslen(const wchar_t* s) {
    return wcslen(lib(s, (wlen(s) + 1) * sizeof(wchar_t)));
}
int j_snprintf(char* d, size_t n, const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    int out = vsnprintf(NULL, 0, fmt, ap);      /* length first, to check before writing */
    va_end(ap);
    char* p = lib(d, min(out + 1, n));
    va_start(ap, fmt);
    vsnprintf(p, n, fmt, ap);
    va_end(ap);
    return out;
}
#endif

/* ---- the cases, in SUBSET.md order, with the predicted detection ---- */

enum { E_HW = 1, E_SWT = 2, E_SWC = 4, E_ALL = 7, E_HWC = E_HW | E_SWC, E_NONE = 0 };

#define P122 CWE122_Heap_Based_Buffer_Overflow__
#define P416 CWE416_Use_After_Free__
#define CASES \
    X(P122, CWE131_loop_01,                E_ALL)  \
    X(P122, CWE131_memcpy_01,              E_HWC)  \
    X(P122, CWE131_memmove_01,             E_HWC)  \
    X(P122, c_CWE805_char_loop_01,         E_ALL)  \
    X(P122, c_CWE805_char_memcpy_01,       E_ALL)  \
    X(P122, c_CWE805_char_memmove_01,      E_ALL)  \
    X(P122, c_CWE805_char_ncat_01,         E_HWC)  \
    X(P122, c_CWE805_char_ncpy_01,         E_ALL)  \
    X(P122, c_CWE805_char_snprintf_01,     E_HWC)  \
    X(P122, c_CWE805_int_loop_01,          E_ALL)  \
    X(P122, c_CWE805_int_memcpy_01,        E_HWC)  \
    X(P122, c_CWE805_int64_t_loop_01,      E_ALL)  \
    X(P122, c_CWE805_int64_t_memcpy_01,    E_HWC)  \
    X(P122, c_CWE805_struct_loop_01,       E_ALL)  \
    X(P122, c_CWE805_struct_memcpy_01,     E_HWC)  \
    X(P122, c_CWE805_wchar_t_loop_01,      E_ALL)  \
    X(P122, c_dest_char_cpy_01,            E_HWC)  \
    X(P122, c_dest_char_cat_01,            E_HWC)  \
    X(P122, CWE135_01,                     E_HWC)  \
    X(P122, c_CWE193_char_loop_01,         E_NONE) \
    X(P122, c_CWE193_char_cpy_01,          E_NONE) \
    X(P122, c_CWE193_char_memcpy_01,       E_NONE) \
    X(P122, c_CWE129_large_01,             E_NONE) \
    X(P122, sizeof_double_01,              E_NONE) \
    X(P122, sizeof_int64_t_01,             E_NONE) \
    X(P122, sizeof_struct_01,              E_NONE) \
    X(P122, char_type_overrun_memcpy_01,   E_NONE) \
    X(P416, malloc_free_char_01,           E_HWC)  \
    X(P416, malloc_free_int_01,            E_ALL)  \
    X(P416, malloc_free_int64_t_01,        E_ALL)  \
    X(P416, malloc_free_long_01,           E_ALL)  \
    X(P416, malloc_free_struct_01,         E_HWC)  \
    X(P416, malloc_free_wchar_t_01,        E_HWC)  \
    X(P416, return_freed_ptr_01,           E_HWC)

#define CAT3(a, b, c) a##b##c
#define X(pre, name, e) void CAT3(pre, name, _bad)(void); void CAT3(pre, name, _good)(void);
CASES
#undef X

static const struct {
    const char* name;
    void (*bad)(void), (*good)(void);
    int expect;
} cases[] = {
#define X(pre, name, e) { #name, CAT3(pre, name, _bad), CAT3(pre, name, _good), e },
    CASES
#undef X
};

enum { NUM_CASES = sizeof cases / sizeof cases[0], NUM_122 = 27 };

/* run one bad() or good() on a fresh heap; returns the number of reports */
static int run(void (*fn)(void)) {
    mem_init();
#ifdef TAG_HW
    te_set_ctrl(CTRL_CHECK | CTRL_REPORT);
    te_write(TE_FAULT_COUNT, 0);
    fn();
    return te_read(TE_FAULT_COUNT);
#else
    /* SW mem_init leaves the tag table as it is (HW mem_init clears the window). A case
     * that ended early leaves live tags behind, and the next run draws the same tags
     * (LFSR reset), so an overflow could land on granules that still match. */
    memset(tag_tbl_entries, 0, sizeof tag_tbl_entries);
    int before = violation_counter;
    if (setjmp(abort_case) == 0)
        fn();
    return violation_counter - before;
#endif
}

static void run_pass(const char* pass, int col) {
    int det122 = 0, det416 = 0, false_pos = 0, as_predicted = 0;

    xil_printf("\r\n--- [%s] Juliet CWE-122/416, pass %s ---\r\n", TAG_MODE, pass);
    for (int i = 0; i < NUM_CASES; i++) {
        int bad = run(cases[i].bad);
        int good = run(cases[i].good);
        bool det = bad > 0, expected = (cases[i].expect & col) != 0;

        if (det && i < NUM_122)
            det122++;
        else if (det)
            det416++;
        false_pos += good > 0;
        as_predicted += det == expected && good == 0;

        xil_printf("[%s %s] %2d %s  bad %3d  good %d  %s %s%s%s\r\n", TAG_MODE, pass, i + 1,
                   det ? "DETECTED" : "missed  ", bad, good,
                   i < NUM_122 ? "CWE122" : "CWE416", cases[i].name,
                   det != expected ? (expected ? "  <- expected DETECTED" : "  <- expected missed") : "",
                   good > 0 ? "  <- FALSE POSITIVE" : "");
    }
    xil_printf("[%s %s] detected %d/%d (CWE-122 %d/%d, CWE-416 %d/%d), false positives %d, as predicted %d/%d\r\n",
               TAG_MODE, pass, det122 + det416, NUM_CASES, det122, NUM_122, det416, NUM_CASES - NUM_122,
               false_pos, as_predicted, NUM_CASES);
}

void run_juliet(void) {
#ifdef TAG_HW
    run_pass("HW", E_HW);
    mem_init();
    te_set_ctrl(0);             /* as test_hw leaves it, so the benchmarks run as before */
#else
    libcheck = 0;
    run_pass("SW-T", E_SWT);    /* checks only where the test code touches the heap */
    libcheck = 1;
    run_pass("SW+C", E_SWC);    /* also before library and print-helper calls */
    libcheck = 0;
    mem_init();
#endif
}
