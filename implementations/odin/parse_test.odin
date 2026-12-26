package main

import "core:testing"

@(test)
test_kb_field :: proc(t: ^testing.T) {
	v, err := kb_field("Pss: 1234 kB\n", "Pss:")
	testing.expect(t, err == .Ok && v == 1234)
	v, err = kb_field("Rss: 1 kB\nPss: 42 kB\n", "Pss:")
	testing.expect(t, err == .Ok && v == 42)
	_, err = kb_field("Rss: 1 kB\n", "Pss:")
	testing.expect(t, err == .Missing)
	_, err = kb_field("Pss:\n", "Pss:")
	testing.expect(t, err == .No_Value)
	_, err = kb_field("Pss: abc kB\n", "Pss:")
	testing.expect(t, err == .Bad_Value)
	_, err = kb_field("xxPss: 9 kB\n", "Pss:")
	testing.expect(t, err == .Missing)
	v, err = mem_total("MemTotal: 16384000 kB\n")
	testing.expect(t, err == .Ok && v == 16384000)
}

@(test)
test_helpers :: proc(t: ^testing.T) {
	testing.expect(t, is_pid("1234"))
	testing.expect(t, !is_pid(""))
	testing.expect(t, !is_pid("12a"))
	testing.expect(t, comm_name("my prog\n") == "my prog")
	testing.expect(t, comm_name("nonl") == "nonl")
	testing.expect(t, lossy_utf8("a\xFFb") == "a\uFFFDb")
	testing.expect(t, lossy_utf8("café") == "café")
	testing.expect(t, format_kb(512) == "512 KiB")
	testing.expect(t, format_kb(1536) == "1.5 MiB")
	testing.expect(t, format_kb(3 * 1024 * 1024) == "3.00 GiB")
	testing.expect(t, share_text(0) == "0")
	testing.expect(t, share_text(100) == "100")
	testing.expect(t, share_text(12.5) == "12.5")
	testing.expect(t, share_text(1e-7) == "1e-7")
	testing.expect(t, cp_count("…") == 1)
	testing.expect(t, cp_truncate("abcdefghij", 4) == "abc…")
	testing.expect(t, cp_truncate("abc", 4) == "abc")
}
