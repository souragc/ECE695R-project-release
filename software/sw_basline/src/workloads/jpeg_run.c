/* JPEG decoder (access-heavy real program): the course's build of libjpeg 6a
 * (workloads/jpeg/, unchanged except jmemnobs.c, marked PORT) decoding house.jpg
 * (256x256) from memory with djpeg's default settings (integer IDCT, fancy upsampling,
 * RGB output). libjpeg's memory manager takes a few large pools from t_alloc and carves
 * its objects out of them, so every image buffer is in the tagged, uncached heap: few
 * allocations, many accesses. Tagging is per pool, so this workload measures cost, not
 * detection. The decoded rows go into an FNV-1a checksum instead of onto a screen.
 * SW mode has no checks here (why: PROGRESS.md, "Notes for the report and presentation");
 * the engine with the check off strips the pointer tags, so tagged pointers still work. */

#include <stdio.h>
#include "jpeg/jpeglib.h"
#include "workloads.h"
#include "../taglib/taglib.h"

extern const unsigned char house_jpg[];
extern const unsigned int house_jpg_len;

/* jmemnobs.c's hooks: all of libjpeg's memory comes from the tagged heap */
static uint32_t allocs;
void* jpeg_heap_alloc(size_t n) { allocs++; return t_alloc((int)n); }
void jpeg_heap_free(void* p) { t_free(p); }

/* Source manager for a JPEG in memory (libjpeg 6a only has the stdio one) */
static void src_init(j_decompress_ptr c) { (void)c; }
static void src_term(j_decompress_ptr c) { (void)c; }

static boolean src_fill(j_decompress_ptr c) {
    static const JOCTET eoi[2] = { 0xFF, JPEG_EOI };    /* past the end: fake an end marker */
    c->src->next_input_byte = eoi;
    c->src->bytes_in_buffer = 2;
    return TRUE;
}

static void src_skip(j_decompress_ptr c, long n) {
    if (n <= 0) return;
    if ((size_t)n > c->src->bytes_in_buffer) n = (long)c->src->bytes_in_buffer;
    c->src->next_input_byte += n;
    c->src->bytes_in_buffer -= n;
}

static struct jpeg_source_mgr src = {
    NULL, 0, src_init, src_fill, src_skip, jpeg_resync_to_restart, src_term
};

uint32_t wl_jpeg(int checked, uint32_t* info) {
    struct jpeg_decompress_struct cinfo;
    struct jpeg_error_mgr jerr;
    uint32_t sum = 2166136261u;
    (void)checked;
    allocs = 0;

    cinfo.err = jpeg_std_error(&jerr);
    jpeg_create_decompress(&cinfo);
    src.next_input_byte = house_jpg;
    src.bytes_in_buffer = house_jpg_len;
    cinfo.src = &src;
    (void)jpeg_read_header(&cinfo, TRUE);
    (void)jpeg_start_decompress(&cinfo);

    JDIMENSION stride = cinfo.output_width * cinfo.output_components;
    JSAMPARRAY row = (*cinfo.mem->alloc_sarray)((j_common_ptr)&cinfo, JPOOL_IMAGE, stride, 1);
    while (cinfo.output_scanline < cinfo.output_height) {
        (void)jpeg_read_scanlines(&cinfo, row, 1);
        JSAMPROW p = row[0];
        for (JDIMENSION i = 0; i < stride; i++)
            sum = (sum ^ p[i]) * 16777619u;
    }

    (void)jpeg_finish_decompress(&cinfo);
    jpeg_destroy_decompress(&cinfo);
    *info = allocs;
    return sum;
}
