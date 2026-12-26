#define _POSIX_C_SOURCE 200809L
#include "format.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void format_kb(char *buf, size_t bufsz, uint64_t kb) {
	if (kb < 1024) {
		snprintf(buf, bufsz, "%llu KiB", (unsigned long long)kb);
		return;
	}
	double mib = (double)kb / 1024.0;
	if (mib < 1024.0) {
		snprintf(buf, bufsz, "%.1f MiB", mib);
		return;
	}
	snprintf(buf, bufsz, "%.2f GiB", mib / 1024.0);
}

void share_text(char *buf, size_t bufsz, double v) {
	if (v == 0.0) {
		snprintf(buf, bufsz, "0");
		return;
	}
	if (v == floor(v) && fabs(v) < 1e15) {
		snprintf(buf, bufsz, "%lld", (long long)v);
		return;
	}
	if (v < 1e-6) {
		/* Exponent form, e.g. "1e-7" (no ".0", no leading zero exponent). */
		for (int p = 1; p <= 17; p++) {
			snprintf(buf, bufsz, "%.*e", p, v);
			if (strtod(buf, NULL) == v) {
				/* Strip a ".0" mantissa and zero-padded exponents. */
				char *e = strchr(buf, 'e');
				if (e && e - buf >= 2 && e[-2] == '.' && e[-1] == '0') {
					memmove(e - 2, e, strlen(e) + 1);
					e = strchr(buf, 'e');
				}
				if (e) {
					char *exp = e + 1;
					int neg = (*exp == '-');
					if (neg || *exp == '+') exp++;
					while (exp[0] == '0' && exp[1] != '\0') {
						memmove(exp, exp + 1, strlen(exp));
					}
					if (neg && exp[-1] == '+') exp[-1] = '-';
				}
				return;
			}
		}
		snprintf(buf, bufsz, "%.*e", 17, v);
		return;
	}
	for (int p = 1; p <= 20; p++) {
		snprintf(buf, bufsz, "%.*f", p, v);
		if (strtod(buf, NULL) == v) return;
	}
	snprintf(buf, bufsz, "%.17f", v);
}

size_t cp_count(const char *s) {
	size_t n = 0;
	for (; *s; s++) {
		if (((unsigned char)*s & 0xC0) != 0x80) n++;
	}
	return n;
}

size_t cp_prefix_bytes(const char *s, size_t n) {
	size_t count = 0, i = 0;
	while (s[i] && count < n) {
		i++;
		while (s[i] && ((unsigned char)s[i] & 0xC0) == 0x80) i++;
		count++;
	}
	return i;
}

char *cp_truncate(const char *s, size_t width) {
	if (cp_count(s) <= width) return strdup(s);
	size_t bytes = cp_prefix_bytes(s, width - 1);
	char *out = malloc(bytes + 4);
	if (!out) return NULL;
	memcpy(out, s, bytes);
	memcpy(out + bytes, "\xE2\x80\xA6", 3);
	out[bytes + 3] = '\0';
	return out;
}
