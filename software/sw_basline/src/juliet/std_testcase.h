#ifndef STD_TESTCASE_H
#define STD_TESTCASE_H

/* Replaces Juliet's std_testcase.h for the bare-metal port, so the case files
 * keep their #include. Allocation goes to taglib; see juliet.c for the rest. */

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <wchar.h>
#include "../taglib/taglib.h"

typedef struct _twoIntsStruct {
    int intOne;
    int intTwo;
} twoIntsStruct;

/* Juliet's print helpers: they read the data but print nothing (juliet.c) */
void printLine(const char* line);
void printWLine(const wchar_t* line);
void printIntLine(int n);
void printLongLine(long n);
void printLongLongLine(int64_t n);
void printDoubleLine(double d);
void printStructLine(const twoIntsStruct* s);

/* allocator */
void* j_calloc(size_t n, size_t size);
#define malloc(n)       t_alloc(n)
#define calloc(n, size) j_calloc(n, size)
#define free(p)         t_free(p)

/* H(x): x is a heap access in the test code.
 * SW: check it (a failed check ends the case) and strip the tag. HW: just x. */
#ifdef TAG_HW
#define H(x) (x)
#else
void* j_access(void* p, int size);
#define H(x) (*(__typeof__(&(x)))j_access(&(x), sizeof(x)))
#endif

/* SW: library calls strip the tags, and (SW+C pass) check the bytes they touch.
 * HW: the real calls run on tagged pointers and the engine checks them. */
#if !defined(TAG_HW) && !defined(JULIET_SUPPORT)
void*    j_memcpy(void* d, const void* s, size_t n);
void*    j_memmove(void* d, const void* s, size_t n);
void*    j_memset(void* d, int c, size_t n);
wchar_t* j_wmemset(wchar_t* d, wchar_t c, size_t n);
char*    j_strcpy(char* d, const char* s);
char*    j_strcat(char* d, const char* s);
char*    j_strncpy(char* d, const char* s, size_t n);
char*    j_strncat(char* d, const char* s, size_t n);
wchar_t* j_wcscpy(wchar_t* d, const wchar_t* s);
size_t   j_strlen(const char* s);
size_t   j_wcslen(const wchar_t* s);
int      j_snprintf(char* d, size_t n, const char* fmt, ...);

#define memcpy(d, s, n)     j_memcpy(d, s, n)
#define memmove(d, s, n)    j_memmove(d, s, n)
#define memset(d, c, n)     j_memset(d, c, n)
#define wmemset(d, c, n)    j_wmemset(d, c, n)
#define strcpy(d, s)        j_strcpy(d, s)
#define strcat(d, s)        j_strcat(d, s)
#define strncpy(d, s, n)    j_strncpy(d, s, n)
#define strncat(d, s, n)    j_strncat(d, s, n)
#define wcscpy(d, s)        j_wcscpy(d, s)
#define strlen(s)           j_strlen(s)
#define wcslen(s)           j_wcslen(s)
#define snprintf(d, n, ...) j_snprintf(d, n, __VA_ARGS__)
#endif

#endif
