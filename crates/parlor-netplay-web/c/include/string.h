/* Minimal freestanding string.h for the wasm32 build of bumperbash.c (no libc). memcpy/memset come from
 * Rust's compiler_builtins; strlen is defined in src/lib.rs. */
#ifndef PARLOR_WEB_STRING_H
#define PARLOR_WEB_STRING_H
#include <stddef.h>
void *memcpy(void *, const void *, size_t);
void *memset(void *, int, size_t);
int memcmp(const void *, const void *, size_t);
size_t strlen(const char *);
#endif
