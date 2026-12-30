#include "parse.hpp"

#include <cctype>
#include <cstddef>

namespace {

bool is_digit(char c) { return c >= '0' && c <= '9'; }

bool is_space(char c) { return std::isspace(static_cast<unsigned char>(c)) != 0; }

// Length of the valid UTF-8 sequence at the start of `s`, or 0 if the bytes
// there are not one valid sequence.
std::size_t utf8_seq_len(std::string_view s) {
	if (s.empty()) return 0;
	const auto c = static_cast<unsigned char>(s[0]);
	if (c < 0x80) return 1;
	std::size_t len;
	std::uint32_t cp;
	if (c >= 0xC0 && c <= 0xDF) { len = 2; cp = c & 0x1F; }
	else if (c >= 0xE0 && c <= 0xEF) { len = 3; cp = c & 0x0F; }
	else if (c >= 0xF0 && c <= 0xF7) { len = 4; cp = c & 0x07; }
	else return 0;
	if (s.size() < len) return 0;
	for (std::size_t i = 1; i < len; i++) {
		const auto b = static_cast<unsigned char>(s[i]);
		if ((b & 0xC0) != 0x80) return 0;
		cp = (cp << 6) | (b & 0x3F);
	}
	// Reject overlong forms, surrogates, and values past U+10FFFF.
	if ((len == 2 && cp < 0x80) || (len == 3 && cp < 0x800) ||
	    (len == 4 && cp < 0x10000) || cp > 0x10FFFF ||
	    (cp >= 0xD800 && cp <= 0xDFFF))
		return 0;
	return len;
}

} // namespace

ParseErr kb_field(std::string_view text, std::string_view key, std::uint64_t& out) {
	std::size_t pos = 0;
	while (pos < text.size()) {
		const std::size_t eol = text.find('\n', pos);
		const bool more = eol != std::string_view::npos;
		const std::string_view line =
		    text.substr(pos, (more ? eol : text.size()) - pos);
		if (line.size() >= key.size() && line.substr(0, key.size()) == key) {
			std::size_t v = key.size();
			while (v < line.size() && is_space(line[v])) v++;
			if (v == line.size()) return ParseErr::NoValue;
			// Must be a plain non-negative integer token.
			std::uint64_t val = 0;
			std::size_t d = v;
			while (d < line.size() && is_digit(line[d])) {
				val = val * 10 + static_cast<std::uint64_t>(line[d] - '0');
				d++;
			}
			if (d == v) return ParseErr::BadValue;
			out = val;
			return ParseErr::Ok;
		}
		if (!more) break;
		pos = eol + 1;
	}
	return ParseErr::Missing;
}

ParseErr smaps_rollup_pss(std::string_view text, std::uint64_t& out) {
	return kb_field(text, "Pss:", out);
}

ParseErr mem_total(std::string_view text, std::uint64_t& out) {
	return kb_field(text, "MemTotal:", out);
}

bool is_pid_name(std::string_view s) {
	if (s.empty()) return false;
	for (char c : s) {
		if (!is_digit(c)) return false;
	}
	return true;
}

void strip_comm(std::string& s) {
	if (!s.empty() && s.back() == '\n') s.pop_back();
}

std::string lossy_utf8(std::string_view s) {
	std::string out;
	out.reserve(s.size());
	std::size_t i = 0;
	while (i < s.size()) {
		const std::size_t len = utf8_seq_len(s.substr(i));
		if (len > 0) {
			out.append(s.substr(i, len));
			i += len;
		} else {
			out += "\xEF\xBF\xBD";
			i++;
		}
	}
	return out;
}
