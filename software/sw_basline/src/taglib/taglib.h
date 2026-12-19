#ifndef TAGLIB_H
#define TAGLIB_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "xparameters.h"
#include "xil_printf.h"

#if (defined(TAG_HW_RETAG) || defined(TAG_HW_LFSR)) && !defined(TAG_HW)
#error "TAG_HW_RETAG and TAG_HW_LFSR need TAG_HW: add \"TAG_HW\" to USER_COMPILE_DEFINITIONS in UserConfig.cmake"
#endif

#define MB (1024 * 1024)
#ifdef TAG_HW
#define HEAP_SIZE (4*MB)
#else
#define HEAP_SIZE (16*MB)
#endif
#define TAG_SIZE 4
#define MASK 0x87FFFFFF
#define ALIGNMENT 16
#define HEAP_BASE ((uintptr_t)XPAR_MICROBLAZE_D_CACHE_HIGHADDR + 1u)
#define HEAP_TOP (HEAP_BASE + HEAP_SIZE)
#define TAG_TBL_SIZE (HEAP_SIZE / ALIGNMENT)
#define reserved_0 0
#define reserved_head 15

typedef struct header { 
    uint32_t size; 
    uint32_t user_size; 
    struct header* next; 
    uint32_t pad; 
} header;

enum KIND {
    /* t_check failures, classified by the memory tag that was hit */
    HEAP_OVERFLOW,      // memory tag 15: ran into a chunk header
    USE_AFTER_FREE,     // memory tag 0: freed or never-allocated memory
    TAG_MISMATCH,       // other tag: another live chunk, or stale pointer after reuse
    /* t_free failures */
    DOUBLE_FREE,        // chunk is already free
    INVALID_FREE,       // stale pointer: chunk was freed and reallocated since
    BAD_ALIGN,          // pointer not 16 B aligned
    INVALID_ADDR,       // pointer outside the heap
    NOT_CHUNK_START,    // pointer inside the heap but not at a chunk start
    NUM_KINDS
};

#define HEADER sizeof(header)
/* TAG_HW_RETAG: set_tags uses one window store up to this length, the retag engine above it.
 * Must stay one granule: the window branch writes a single tag. */
#define WINDOW_THRESHOLD ALIGNMENT
_Static_assert(WINDOW_THRESHOLD == ALIGNMENT, "set_tags' window branch writes only one granule");

#define BYTE_ALIGN(sz) ((sz) + (ALIGNMENT - ((sz) % ALIGNMENT)))

#ifndef TAG_HW
extern uint8_t  tag_tbl_entries[TAG_TBL_SIZE];
#endif
extern header* free_list;
extern int state;
extern int violation_counter;
extern enum KIND last_violation;

// Tracks where we are currently so a new chunk can be allocated
extern void* current_heap_high;

static inline void* strip(void* addr) {
    return (void*)((uintptr_t)addr & MASK);
}

static inline void* get_ptr(void* addr) {
#ifndef TAG_HW 
    return  strip(addr);
#else
    return addr;
#endif
}

static inline uint8_t tag(void* ptr) {
    return ((uintptr_t)ptr & ~MASK) >> 27;
}

static inline void* do_tag(void* ptr, uint8_t tag) {
    return (void*)((uintptr_t)ptr | (tag << 27));
}

bool t_check(void* addr, int size);
void* t_alloc(int size);
void t_free(void* addr);
void mem_init();
uint8_t mem_tag(void* addr);
const char* violation_name(enum KIND kind);

static inline bool check(void* ptr, int size) {
#ifndef TAG_HW
    return t_check(ptr, size);
#endif
    (void)ptr; (void)size;
    return true;
}

static inline void* header_tag(void* ptr) {
#ifndef TAG_HW
    return strip(ptr);
#else
    return do_tag(strip(ptr), reserved_head);
#endif
}

static inline int align(int size) {
    size = size + HEADER;
    if (size % ALIGNMENT != 0) {
        size = BYTE_ALIGN(size);
    }
    return size;
}

#ifndef TAG_HW_LFSR
static inline uint8_t advance() {
    for (int i = 0; i < 4; i ++)
        state = (state >> 1) ^ (-(state & 1) & 0xB400);

    return state & 0xf;
}
#endif

#ifdef TAG_HW
#include "tag_hw.h"
#endif
static inline uint8_t tag_gen() {
#ifndef TAG_HW_LFSR
    uint8_t tag = advance();
    while (tag == reserved_0 || tag == reserved_head)
        tag = advance();
    return tag;
#else
    return te_read(TE_LFSR);
#endif
}

#endif