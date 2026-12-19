/* Host dry run of the workloads, SW mode, real taglib. The heap (0x8400_0000) is mapped at
 * all 16 tag aliases (tag in bits [30:27]), so a tagged pointer reaches the same memory, as
 * the engine makes it on the board. Prints the checksums the board runs must reproduce. */
#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include "workloads/workloads.h"
#include "taglib/taglib.h"

static void one(const char* name, wl_fn fn, int checked) {
    uint32_t info, sum;
    mem_init();
    memset(tag_tbl_entries, 0, TAG_TBL_SIZE);
    int v0 = violation_counter;
    sum = fn(checked, &info);
    printf("%-5s %-9s checksum 0x%08x  info %u  false positives %d\n",
           name, checked ? "checked" : "unchecked", sum, info, violation_counter - v0);
}

int main(void) {
    int fd = memfd_create("heap", 0);
    if (fd < 0 || ftruncate(fd, HEAP_SIZE) != 0) { puts("memfd failed"); return 1; }
    for (unsigned long t = 0; t < 16; t++) {
        void* a = (void*)(0x84000000UL | (t << 27));
        if (mmap(a, HEAP_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED_NOREPLACE, fd, 0) != a) {
            printf("mmap alias %lu failed\n", t); return 1;
        }
    }
    one("trees", wl_trees, 1);
    one("trees", wl_trees, 0);
    one("jpeg", wl_jpeg, 0);
    return 0;
}
