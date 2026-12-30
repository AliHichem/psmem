#ifndef PSMEM_FORMAT_HPP
#define PSMEM_FORMAT_HPP

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <string>
#include <string_view>

// printf-style formatting into a new std::string, sized exactly.
template <typename... Args>
std::string printf_string(const char* format, Args... args) {
	const int n = std::snprintf(nullptr, 0, format, args...);
	std::string out(static_cast<std::size_t>(n) + 1, '\0');
	std::snprintf(&out[0], out.size(), format, args...);
	out.resize(static_cast<std::size_t>(n));
	return out;
}

// "1234 KiB" below 1 MiB, "1.5 MiB" below 1 GiB, "1.25 GiB" otherwise.
std::string format_kb(std::uint64_t kb);

// Writes a share the way serde_json writes an f64: integral values without
// ".0", tiny values in exponent form, otherwise the shortest decimal that
// reads back as the same double.
std::string share_text(double v);

// Counts UTF-8 code points (input is already valid UTF-8).
std::size_t cp_count(std::string_view s);

// Byte length of the first `n` code points of `s`.
std::size_t cp_prefix_bytes(std::string_view s, std::size_t n);

// `s` truncated to `width` code points, the last one replaced by an ellipsis (U+2026).
std::string cp_truncate(std::string_view s, std::size_t width);

#endif
