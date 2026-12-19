/* Binary trees (allocation-heavy kernel): build, walk and free complete binary trees,
 * many small ones and a few big ones, while one long-lived tree stays allocated.
 * A node is 12 B on MicroBlaze: one 16 B granule plus its header granule.
 * Per node there are exactly 8 heap accesses: 3 stores (make), 3 loads (walk) and
 * 2 loads (drop), plus the allocator's own t_alloc / t_free.
 *
 * Every node field access goes through F(). In SW mode with checking on, that is one
 * t_check of the field (the SW baseline's check before every heap access), then the
 * access through the stripped pointer. In HW mode it is a plain access: the engine checks. */

#include <stddef.h>
#include "workloads.h"
#include "../taglib/taglib.h"

typedef struct tnode { struct tnode *l, *r; uint32_t v; } tnode;

#define MIN_DEPTH 4
#define MAX_DEPTH 10

#ifdef TAG_HW
#define F(p, f) ((p)->f)
#else
static int checking;
#define F(p, f) (*((checking ? (void)check(&(p)->f, sizeof((p)->f)) : (void)0), \
                   &((tnode*)get_ptr(p))->f))
#endif

static uint32_t nodes;

static tnode* make(int d) {
    tnode* n = t_alloc(sizeof(tnode));
    nodes++;
    F(n, v) = d;
    if (d > 0) {
        tnode* l = make(d - 1);
        tnode* r = make(d - 1);
        F(n, l) = l;
        F(n, r) = r;
    } else {
        F(n, l) = NULL;
        F(n, r) = NULL;
    }
    return n;
}

static uint32_t walk(tnode* n) {
    uint32_t s = F(n, v) + 1;
    tnode* l = F(n, l);
    tnode* r = F(n, r);
    if (l)
        s += walk(l) + walk(r);
    return s;
}

static void drop(tnode* n) {
    tnode* l = F(n, l);
    tnode* r = F(n, r);
    if (l) {
        drop(l);
        drop(r);
    }
    t_free(n);
}

uint32_t wl_trees(int checked, uint32_t* info) {
#ifdef TAG_HW
    (void)checked;
#else
    checking = checked;
#endif
    uint32_t sum = 0;
    nodes = 0;

    tnode* keep = make(MAX_DEPTH);
    for (int d = MIN_DEPTH; d <= MAX_DEPTH; d += 2) {
        int iters = 1 << (MAX_DEPTH - d + MIN_DEPTH);     /* about the same node count per depth */
        for (int i = 0; i < iters; i++) {
            tnode* t = make(d);
            sum += walk(t);
            drop(t);
        }
    }
    sum += walk(keep);
    drop(keep);

    *info = nodes;
    return sum;
}
