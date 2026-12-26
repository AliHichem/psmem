#ifndef PSMEM_PARSE_H
#define PSMEM_PARSE_H

#include <stddef.h>
#include <stdint.h>

enum parse_err { PE_OK, PE_MISSING, PE_NO_VALUE, PE_BAD_VALUE };

/* Parses the first integer after the first line starting with `key`
 * (e.g. "Pss:" or "MemTotal:"). Pure text parsing, no I/O. */
enum parse_err kb_field(const char *text, const char *key, uint64_t *out);
enum parse_err smaps_rollup_pss(const char *text, uint64_t *out);
enum parse_err mem_total(const char *text, uint64_t *out);

/* All-digits, non-empty: a /proc entry name that is a pid. */
int is_pid_name(const char *s);

/* Strips one trailing '\n' from comm text in place. */
void strip_comm(char *s);

/* Returns a malloc'd copy of `s` with invalid UTF-8 bytes replaced by
 * U+FFFD, one replacement per bad byte. Caller frees. */
char *lossy_utf8(const char *s);

#endif
