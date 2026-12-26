#include "parse.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

enum parse_err kb_field(const char *text, const char *key, uint64_t *out) {
	size_t keylen = strlen(key);
	const char *p = text;
	while (*p) {
		const char *eol = strchr(p, '\n');
		size_t linelen = eol ? (size_t)(eol - p) : strlen(p);
		if (linelen == 0) {
			if (!eol) break;
			p = eol + 1;
			continue;
		}
		if (linelen >= keylen && strncmp(p, key, keylen) == 0) {
			const char *v = p + keylen;
			const char *end = p + linelen;
			while (v < end && isspace((unsigned char)*v)) v++;
			if (v >= end) return PE_NO_VALUE;
			/* Must be a plain non-negative integer token. */
			uint64_t val = 0;
			const char *d = v;
			while (d < end && isdigit((unsigned char)*d)) {
				val = val * 10 + (uint64_t)(*d - '0');
				d++;
			}
			if (d == v) return PE_BAD_VALUE;
			*out = val;
			return PE_OK;
		}
		if (!eol) break;
		p = eol + 1;
	}
	return PE_MISSING;
}

enum parse_err smaps_rollup_pss(const char *text, uint64_t *out) {
	return kb_field(text, "Pss:", out);
}

enum parse_err mem_total(const char *text, uint64_t *out) {
	return kb_field(text, "MemTotal:", out);
}

int is_pid_name(const char *s) {
	if (!*s) return 0;
	for (; *s; s++) {
		if (!isdigit((unsigned char)*s)) return 0;
	}
	return 1;
}

void strip_comm(char *s) {
	size_t n = strlen(s);
	if (n > 0 && s[n - 1] == '\n') s[n - 1] = '\0';
}

/* Length of the valid UTF-8 sequence starting at s[0] (n bytes available),
 * or 0 if the bytes there are not one valid sequence. */
static size_t utf8_seq_len(const unsigned char *s, size_t n) {
	if (n == 0) return 0;
	unsigned char c = s[0];
	size_t len;
	uint32_t cp;
	if (c < 0x80) return 1;
	if (c >= 0xC0 && c <= 0xDF) { len = 2; cp = c & 0x1F; }
	else if (c >= 0xE0 && c <= 0xEF) { len = 3; cp = c & 0x0F; }
	else if (c >= 0xF0 && c <= 0xF7) { len = 4; cp = c & 0x07; }
	else return 0;
	if (n < len) return 0;
	for (size_t i = 1; i < len; i++) {
		if ((s[i] & 0xC0) != 0x80) return 0;
		cp = (cp << 6) | (s[i] & 0x3F);
	}
	/* Reject overlong forms, surrogates, and values past U+10FFFF. */
	if ((len == 2 && cp < 0x80) || (len == 3 && cp < 0x800) ||
	    (len == 4 && cp < 0x10000) || cp > 0x10FFFF ||
	    (cp >= 0xD800 && cp <= 0xDFFF))
		return 0;
	return len;
}

char *lossy_utf8(const char *s) {
	size_t n = strlen(s);
	char *out = malloc(n * 3 + 1); /* worst case: every byte -> U+FFFD */
	if (!out) return NULL;
	size_t oi = 0, i = 0;
	while (i < n) {
		size_t len = utf8_seq_len((const unsigned char *)s + i, n - i);
		if (len > 0) {
			memcpy(out + oi, s + i, len);
			oi += len;
			i += len;
		} else {
			memcpy(out + oi, "\xEF\xBF\xBD", 3);
			oi += 3;
			i++;
		}
	}
	out[oi] = '\0';
	return out;
}
