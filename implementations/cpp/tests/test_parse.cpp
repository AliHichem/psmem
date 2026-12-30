#include <cstdint>
#include <cstdio>
#include <string>

#include "../src/format.hpp"
#include "../src/parse.hpp"

namespace {

int failures = 0;

#define CHECK(cond)                                                       \
	do {                                                                  \
		if (!(cond)) {                                                    \
			std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);   \
			failures++;                                                   \
		}                                                                 \
	} while (0)

} // namespace

int main() {
	std::uint64_t kb = 0;
	// kb_field
	CHECK(kb_field("Pss: 1234 kB\n", "Pss:", kb) == ParseErr::Ok && kb == 1234);
	CHECK(kb_field("Rss: 1 kB\nPss: 42 kB\n", "Pss:", kb) == ParseErr::Ok && kb == 42);
	CHECK(kb_field("Rss: 1 kB\n", "Pss:", kb) == ParseErr::Missing);
	CHECK(kb_field("Pss:\n", "Pss:", kb) == ParseErr::NoValue);
	CHECK(kb_field("Pss:  \n", "Pss:", kb) == ParseErr::NoValue);
	CHECK(kb_field("Pss: abc kB\n", "Pss:", kb) == ParseErr::BadValue);
	CHECK(kb_field("Pss: -5 kB\n", "Pss:", kb) == ParseErr::BadValue);
	CHECK(kb_field("xxPss: 9 kB\n", "Pss:", kb) == ParseErr::Missing);
	CHECK(kb_field("MemTotal: 16384000 kB\n", "MemTotal:", kb) == ParseErr::Ok &&
	      kb == 16384000);
	CHECK(smaps_rollup_pss("Pss: 7 kB", kb) == ParseErr::Ok && kb == 7);

	// is_pid_name
	CHECK(is_pid_name("1234"));
	CHECK(!is_pid_name(""));
	CHECK(!is_pid_name("12a"));
	CHECK(!is_pid_name("self"));

	// strip_comm
	std::string comm = "my prog\n";
	strip_comm(comm);
	CHECK(comm == "my prog");
	std::string comm2 = "nonl";
	strip_comm(comm2);
	CHECK(comm2 == "nonl");

	// lossy_utf8
	CHECK(lossy_utf8("plain") == "plain");
	CHECK(lossy_utf8("caf\xC3\xA9") == "caf\xC3\xA9"); // valid é
	CHECK(lossy_utf8("a\xFF" "b") == "a\xEF\xBF\xBD" "b"); // invalid byte -> one U+FFFD
	CHECK(lossy_utf8("\xC0\x80") == "\xEF\xBF\xBD\xEF\xBF\xBD"); // overlong NUL: two bad bytes

	// format_kb
	CHECK(format_kb(512) == "512 KiB");
	CHECK(format_kb(1536) == "1.5 MiB");
	CHECK(format_kb(3ull * 1024 * 1024) == "3.00 GiB");

	// share_text
	CHECK(share_text(0.0) == "0");
	CHECK(share_text(100.0) == "100");
	CHECK(share_text(12.5) == "12.5");
	CHECK(share_text(1e-7) == "1e-7");

	// cp_count / cp_truncate
	CHECK(cp_count("abc") == 3);
	CHECK(cp_count("\xE2\x80\xA6") == 1); // ellipsis
	CHECK(cp_truncate("abcdefghij", 4) == "abc\xE2\x80\xA6"); // abc…
	CHECK(cp_truncate("abc", 4) == "abc");

	if (failures) {
		std::printf("%d failure(s)\n", failures);
		return 1;
	}
	std::printf("all tests passed\n");
	return 0;
}
