#include "taglib.h"
#ifdef TAG_HW
#include "tag_hw.h"
#endif
#include <stdint.h>

#ifndef TAG_HW
uint8_t  tag_tbl_entries[TAG_TBL_SIZE];
#endif
header* free_list;

// Tracks where we are currently so a new chunk can be allocated
void* current_heap_high = (void*)HEAP_BASE;
int state = 0xACE1;
int violation_counter = 0;
enum KIND last_violation;

void set_tags(void* raw_addr, int len, uint8_t tag);

void mem_init() {
    state = 0xACE1;
    free_list = NULL;
    current_heap_high = (void*)HEAP_BASE;
#ifdef TAG_HW
#ifndef TAG_HW_RETAG
    for (void *start = (void*)HEAP_BASE; start < (void*)HEAP_TOP; start += ALIGNMENT) {
        hw_set_tag(start, 0);
    }
#else
    set_tags((void*)HEAP_BASE, HEAP_SIZE, 0);
#endif
    te_set_ctrl(TAG_HW_CTRL);
#endif
#ifdef TAG_HW_LFSR
    te_write(TE_LFSR, 0xACE1);
#endif
}

static const char* const kind_names[NUM_KINDS] = {
    [HEAP_OVERFLOW]   = "heap overflow (hit a chunk header)",
    [USE_AFTER_FREE]  = "use after free (hit freed/unallocated memory)",
    [TAG_MISMATCH]    = "tag mismatch (hit another chunk, or stale pointer after reuse)",
    [DOUBLE_FREE]     = "double free",
    [INVALID_FREE]    = "invalid free (stale pointer, chunk was reallocated)",
    [BAD_ALIGN]       = "invalid free (pointer not 16 B aligned)",
    [INVALID_ADDR]    = "invalid free (pointer outside the heap)",
    [NOT_CHUNK_START] = "invalid free (pointer not at a chunk start)",
};

const char* violation_name(enum KIND kind) {
    return ((unsigned)kind < NUM_KINDS) ? kind_names[kind] : "unknown";
}

void report_violation(void* addr, enum KIND kind) {
    violation_counter++;
    last_violation = kind;
    xil_printf("[taglib] %s at 0x%08x\r\n", violation_name(kind), (unsigned)(uintptr_t)addr);
}

void set_tags(void* raw_addr, int len, uint8_t tag) {
#ifndef TAG_HW_RETAG
    for (void* start = raw_addr; start < raw_addr + len; start += ALIGNMENT) {
#ifndef TAG_HW
        int index = (uintptr_t)(strip(start) - HEAP_BASE) >> 4;
        tag_tbl_entries[index] = tag;
#else
        hw_set_tag(start, tag);
#endif
    }
#else
    if (len > 0 && len <= WINDOW_THRESHOLD) {
        hw_set_tag(raw_addr, tag);
    } else {
        te_write(TE_RETAG_BASE, (uint32_t)(uintptr_t)raw_addr);
        te_write(TE_RETAG_TAG, len | tag);
    }
#endif
}

static inline void set_chunk_tags(void* raw_addr, int len, uint8_t tag) {
#ifdef TAG_HW_RETAG
    te_write(TE_RETAG_BASE, (uint32_t)(uintptr_t)raw_addr);
    te_write(TE_RETAG_CHUNK, len | tag);
#else
    set_tags(raw_addr, HEADER, reserved_head);
    set_tags(raw_addr + HEADER, len - HEADER, tag);
#endif
}

void remove_from_freelist(header* to_remove) {
    header* head = free_list;
    if (to_remove == head) {
        head = head->next;
        free_list = head;
        return;
    }
    header* next = head->next;
    while (head != NULL && next != NULL) {
        if (next == to_remove) {
            head->next = next->next;
            return;
        }
        head = next;
        next = head->next;
    }
}

void* t_alloc(int size) {
    size = align(size);
    uint8_t t = tag_gen();
    // check the freelist first
    header* head = free_list;
    while (head != NULL) {
        if (head->size >= size) {
            break;
        }
        head = head->next;
    }
    if (head && head->size >= size) {
        remove_from_freelist(head);
        // header granule kept tag 15 through t_free, no need to retag it
        void* ret = (char*)head + HEADER;
        set_tags(ret, size - HEADER, t);
        return do_tag(strip(ret), t);
    }

    // allocate new chunk
    if (current_heap_high + size >= (void*)HEAP_TOP) {
        // not enough space
        return NULL;
    }

    void* ret = header_tag(current_heap_high);
    current_heap_high += size;
    set_chunk_tags(ret, size, t);
    ((header*)ret)->size = size;
    ret = strip(ret) + HEADER;
    return do_tag(ret, t);
}

uint8_t mem_tag(void *raw_addr) {
#ifndef TAG_HW
    void * addr = strip(raw_addr);
    return tag_tbl_entries[((uintptr_t)addr - HEAP_BASE) >> 4];
#else
    return hw_get_tag(raw_addr);
#endif
}

void t_free(void* addr) {

    if (addr == NULL)
        return;

    if ((uintptr_t)addr % ALIGNMENT != 0) {
        report_violation(addr, BAD_ALIGN);
        return;
    }

    if ((uintptr_t)strip(addr) < HEAP_BASE || (uintptr_t)strip(addr) >= HEAP_TOP){
        report_violation(addr, INVALID_ADDR);
        return;
    }

    if (mem_tag(addr - HEADER) != reserved_head){
        report_violation(addr, NOT_CHUNK_START);
        return;
    }

    uint8_t mt = mem_tag(addr);     // read once: in TAG_HW each read is an AXI-Lite access
    if (mt == reserved_0){
        report_violation(addr, DOUBLE_FREE);
        return;
    }

    // Same test as t_check(addr, 1), done inline so the violation is
    // reported once as INVALID_FREE instead of also as a TAG_MISMATCH.
    if (mt != tag(addr)){
        report_violation(addr, INVALID_FREE);
        return;
    }
    
    // add it to the freelist
    header* head = (header*)(header_tag((char*)strip(addr) - HEADER));
    int sz = head->size;
    header* current = (header*)head;
    current->next = free_list;
    current->size = sz;
    set_tags(addr, sz - HEADER, 0);
    free_list = current;
}

bool t_check(void* ptr, int size) {

    if ((uintptr_t)strip(ptr) < HEAP_BASE || (uintptr_t)strip(ptr) >= HEAP_TOP)
        return true;

    for (void* start = (void*)((uintptr_t)ptr & ~15); start <= (void*)((uintptr_t)(ptr + size - 1) & ~15); start += ALIGNMENT) {
        uint8_t ptr_tag = tag(start);
        uint8_t curr_tag = mem_tag(start);

        if (curr_tag != ptr_tag) {
            enum KIND kind = (curr_tag == reserved_head) ? HEAP_OVERFLOW
                           : (curr_tag == reserved_0)    ? USE_AFTER_FREE
                           :                               TAG_MISMATCH;
            report_violation(ptr, kind);
            return false;
        }
    }
    return true;
}
