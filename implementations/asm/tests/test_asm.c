#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Assembly symbols from the src sources, declared with the C ABI. */
enum { PE_OK = 0, PE_MISSING = 1, PE_NO_VALUE = 2, PE_BAD_VALUE = 3 };
int kb_field(const char *text, const char *key, uint64_t *out);
int smaps_rollup_pss(const char *text, uint64_t *out);
int mem_total(const char *text, uint64_t *out);
int is_pid_name(const char *name);
void strip_comm(char *s);
char *lossy_utf8(const char *s);
void format_kb(char *buf, size_t bufsz, uint64_t kb);
void share_text(char *buf, size_t bufsz, double v);
size_t cp_count(const char *s);
char *cp_truncate(const char *s, size_t width);

static int failures = 0;
#define CHECK(cond) do { if (!(cond)) { \
	printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); failures++; } } while (0)

int main(void) {
	uint64_t kb = 0;
	/* kb_field */
	CHECK(kb_field("Pss: 1234 kB\n", "Pss:", &kb) == PE_OK && kb == 1234);
	CHECK(kb_field("Rss: 1 kB\nPss: 42 kB\n", "Pss:", &kb) == PE_OK && kb == 42);
	CHECK(kb_field("Rss: 1 kB\n", "Pss:", &kb) == PE_MISSING);
	CHECK(kb_field("Pss:\n", "Pss:", &kb) == PE_NO_VALUE);
	CHECK(kb_field("Pss:  \n", "Pss:", &kb) == PE_NO_VALUE);
	CHECK(kb_field("Pss: abc kB\n", "Pss:", &kb) == PE_BAD_VALUE);
	CHECK(kb_field("Pss: -5 kB\n", "Pss:", &kb) == PE_BAD_VALUE);
	CHECK(kb_field("xxPss: 9 kB\n", "Pss:", &kb) == PE_MISSING);
	CHECK(mem_total("MemTotal: 16384000 kB\n", &kb) == PE_OK && kb == 16384000);
	CHECK(smaps_rollup_pss("Pss: 7 kB", &kb) == PE_OK && kb == 7);

	/* is_pid_name */
	CHECK(is_pid_name("1234"));
	CHECK(!is_pid_name(""));
	CHECK(!is_pid_name("12a"));
	CHECK(!is_pid_name("self"));

	/* strip_comm */
	char comm[] = "my prog\n";
	strip_comm(comm);
	CHECK(strcmp(comm, "my prog") == 0);
	char comm2[] = "nonl";
	strip_comm(comm2);
	CHECK(strcmp(comm2, "nonl") == 0);

	/* lossy_utf8 */
	char *s = lossy_utf8("plain");
	CHECK(s && strcmp(s, "plain") == 0); free(s);
	s = lossy_utf8("caf\xC3\xA9");
	CHECK(s && strcmp(s, "caf\xC3\xA9") == 0); free(s);
	s = lossy_utf8("a\xFF" "b");
	CHECK(s && strcmp(s, "a\xEF\xBF\xBD" "b") == 0); free(s);
	s = lossy_utf8("\xC0\x80");
	CHECK(s && strcmp(s, "\xEF\xBF\xBD\xEF\xBF\xBD") == 0); free(s);

	/* format_kb */
	char buf[64];
	format_kb(buf, sizeof buf, 512);
	CHECK(strcmp(buf, "512 KiB") == 0);
	format_kb(buf, sizeof buf, 1536);
	CHECK(strcmp(buf, "1.5 MiB") == 0);
	format_kb(buf, sizeof buf, 3ull * 1024 * 1024);
	CHECK(strcmp(buf, "3.00 GiB") == 0);

	/* share_text */
	share_text(buf, sizeof buf, 0.0);
	CHECK(strcmp(buf, "0") == 0);
	share_text(buf, sizeof buf, 100.0);
	CHECK(strcmp(buf, "100") == 0);
	share_text(buf, sizeof buf, 12.5);
	CHECK(strcmp(buf, "12.5") == 0);
	share_text(buf, sizeof buf, 1e-7);
	CHECK(strcmp(buf, "1e-7") == 0);

	/* cp_count / cp_truncate */
	CHECK(cp_count("abc") == 3);
	CHECK(cp_count("\xE2\x80\xA6") == 1);
	char *t = cp_truncate("abcdefghij", 4);
	CHECK(t && strcmp(t, "abc\xE2\x80\xA6") == 0);
	free(t);
	t = cp_truncate("abc", 4);
	CHECK(t && strcmp(t, "abc") == 0);
	free(t);

	if (failures) { printf("%d failure(s)\n", failures); return 1; }
	printf("all tests passed\n");
	return 0;
}
