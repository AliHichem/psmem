#ifndef PSMEM_FORMAT_H
#define PSMEM_FORMAT_H

#include <stddef.h>
#include <stdint.h>

/* "1234 KiB" below 1 MiB, "1.5 MiB" below 1 GiB, "1.25 GiB" otherwise. */
void format_kb(char *buf, size_t bufsz, uint64_t kb);

/* Writes a share the way serde_json writes an f64: integral values without
 * ".0", tiny values in exponent form, otherwise the shortest decimal that
 * reads back as the same double. */
void share_text(char *buf, size_t bufsz, double v);

/* Counts UTF-8 code points (input is already valid UTF-8). */
size_t cp_count(const char *s);

/* Byte length of the first `n` code points of `s`. */
size_t cp_prefix_bytes(const char *s, size_t n);

/* Truncates the malloc'd copy of `s` to `width` code points, the last one
 * replaced by an ellipsis (U+2026). Caller frees. */
char *cp_truncate(const char *s, size_t width);

#endif
