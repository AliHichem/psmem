package main

import "core:math"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

// KiB below 1 MiB, MiB below 1 GiB, GiB otherwise.
format_kb :: proc(kb: u64, allocator := context.allocator) -> string {
	if kb < 1024 {
		return strings.concatenate({strconv.write_uint(tmp_buf(), kb, 10), " KiB"}, allocator)
	}
	mib := f64(kb) / 1024.0
	if mib < 1024.0 {
		return strings.concatenate({ftoa(tmp_buf(), mib, 'f', 1), " MiB"}, allocator)
	}
	return strings.concatenate({ftoa(tmp_buf(), mib / 1024.0, 'f', 2), " GiB"}, allocator)
}

tmp_buf :: proc() -> []byte {
	// Small scratch buffer reused per call; callers concatenate at once.
	return make([]byte, 64, context.temp_allocator)
}

ftoa :: proc(buf: []byte, v: f64, fmt_char: byte, prec: int) -> string {
	return strconv.write_float(buf, v, fmt_char, prec, 64, {})
}

i64_str :: proc(v: i64, allocator := context.allocator) -> string {
	return strings.clone(strconv.write_int(tmp_buf(), v, 10), allocator)
}

int_str :: proc(v: int, allocator := context.allocator) -> string {
	return i64_str(i64(v), allocator)
}

// Writes a share the way serde_json writes an f64: integral values without
// ".0", tiny values in exponent form, otherwise the shortest decimal that
// reads back as the same float.
share_text :: proc(v: f64, allocator := context.allocator) -> string {
	if v == 0 do return "0"
	if v == math.floor(v) && v < 1e15 {
		return i64_str(i64(v), allocator)
	}
	if v < 1e-6 {
		for p in 1 ..= 17 {
			s := ftoa(tmp_buf(), v, 'e', p)
			parsed, ok := strconv.parse_f64(s)
			if ok && parsed == v do return normalize_exp(s, allocator)
		}
		return normalize_exp(ftoa(tmp_buf(), v, 'e', 17), allocator)
	}
	for p in 1 ..= 20 {
		s := ftoa(tmp_buf(), v, 'f', p)
		parsed, ok := strconv.parse_f64(s)
		if ok && parsed == v do return s
	}
	return ftoa(tmp_buf(), v, 'f', 17)
}

// "1.0e-07" -> "1e-7"
normalize_exp :: proc(s: string, allocator := context.allocator) -> string {
	idx := strings.index(s, "e")
	if idx < 0 do return s
	mantissa := strings.trim_suffix(s[:idx], ".0")
	exp_str := s[idx + 1:]
	neg := strings.has_prefix(exp_str, "-")
	exp_digits := strings.trim_left(exp_str, "+-")
	exp_digits = strings.trim_left(exp_digits, "0")
	if exp_digits == "" do exp_digits = "0"
	return strings.concatenate({mantissa, "e", neg ? "-" : "", exp_digits}, allocator)
}

cp_count :: proc(s: string) -> int {
	return utf8.rune_count(s)
}

// Truncates to `width` code points, the last one replaced by an ellipsis.
cp_truncate :: proc(s: string, width: int, allocator := context.allocator) -> string {
	if cp_count(s) <= width do return s
	b := strings.builder_make(allocator = allocator)
	n := 0
	for i := 0; i < len(s) && n < width - 1; {
		_, size := utf8.decode_rune(s[i:])
		strings.write_string(&b, s[i:i + size])
		i += size
		n += 1
	}
	strings.write_rune(&b, '…')
	return strings.to_string(b)
}
