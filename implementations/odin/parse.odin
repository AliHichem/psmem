package main

import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

Parse_Err :: enum {
	Ok,
	Missing,
	No_Value,
	Bad_Value,
}

// Parses the first integer after the first line starting with `key`.
kb_field :: proc(text, key: string) -> (u64, Parse_Err) {
	for line in strings.split_lines(text, context.temp_allocator) {
		if !strings.has_prefix(line, key) do continue
		fields := strings.fields(line[len(key):])
		if len(fields) == 0 do return 0, .No_Value
		v, ok := strconv.parse_u64_of_base(fields[0], 10)
		if !ok do return 0, .Bad_Value
		return v, .Ok
	}
	return 0, .Missing
}

smaps_rollup_pss :: proc(text: string) -> (u64, Parse_Err) {
	return kb_field(text, "Pss:")
}

mem_total :: proc(text: string) -> (u64, Parse_Err) {
	return kb_field(text, "MemTotal:")
}

is_pid :: proc(name: string) -> bool {
	if len(name) == 0 do return false
	for c in name {
		if c < '0' || c > '9' do return false
	}
	return true
}

// The process name from comm text without its trailing newline. The kernel
// truncates comm to 15 bytes, and names may contain spaces.
comm_name :: proc(text: string) -> string {
	return strings.trim_suffix(text, "\n")
}

// Replaces invalid UTF-8 with U+FFFD, one replacement per bad byte.
lossy_utf8 :: proc(s: string, allocator := context.allocator) -> string {
	if utf8.valid_string(s) do return strings.clone(s, allocator)
	b := strings.builder_make(allocator = allocator)
	for i := 0; i < len(s); {
		r, size := utf8.decode_rune(s[i:])
		if r == utf8.RUNE_ERROR && size == 1 {
			strings.write_byte(&b, 0xEF)
			strings.write_byte(&b, 0xBF)
			strings.write_byte(&b, 0xBD)
			i += 1
		} else {
			strings.write_string(&b, s[i:i + size])
			i += size
		}
	}
	return strings.to_string(b)
}
