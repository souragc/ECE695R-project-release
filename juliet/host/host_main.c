/* Host dry run of the Juliet port, SW mode: real taglib, heap mapped at 0x8400_0000,
 * stack below 0x0800_0000 so strip() leaves stack pointers alone (as on the board). */
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <ucontext.h>
#include "juliet/juliet.h"

static ucontext_t main_ctx, juliet_ctx;

int main(void) {
    void* heap = mmap((void*)0x84000000, 16 << 20, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED_NOREPLACE, -1, 0);
    void* stack = mmap((void*)0x01000000, 1 << 20, PROT_READ | PROT_WRITE,
                       MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED_NOREPLACE, -1, 0);
    if (heap != (void*)0x84000000 || stack != (void*)0x01000000) { puts("mmap failed"); return 1; }
    getcontext(&juliet_ctx);
    juliet_ctx.uc_stack.ss_sp = stack;
    juliet_ctx.uc_stack.ss_size = 1 << 20;
    juliet_ctx.uc_link = &main_ctx;
    makecontext(&juliet_ctx, run_juliet, 0);
    swapcontext(&main_ctx, &juliet_ctx);
    puts("host run done");
    return 0;
}
