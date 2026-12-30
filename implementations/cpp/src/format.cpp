#include "format.hpp"

#include <cmath>
#include <cstdlib>

std::string format_kb(std::uint64_t kb) {
	if (kb < 1024) return printf_string("%llu KiB", static_cast<unsigned long long>(kb));
	const double mib = static_cast<double>(kb) / 1024.0;
	if (mib < 1024.0) return printf_string("%.1f MiB", mib);
	return printf_string("%.2f GiB", mib / 1024.0);
}

std::string share_text(double v) {
	if (v == 0.0) return "0";
	if (v == std::floor(v) && std::fabs(v) < 1e15)
		return printf_string("%lld", static_cast<long long>(v));
	if (v < 1e-6) {
		// Exponent form, e.g. "1e-7" (no ".0", no zero-padded exponent).
		for (int p = 1; p <= 17; p++) {
			std::string s = printf_string("%.*e", p, v);
			if (std::strtod(s.c_str(), nullptr) == v) {
				std::size_t e = s.find('e');
				if (e >= 2 && s[e - 2] == '.' && s[e - 1] == '0') {
					s.erase(e - 2, 2);
					e -= 2;
				}
				std::size_t exp = e + 1;
				if (exp < s.size() && (s[exp] == '-' || s[exp] == '+')) exp++;
				while (exp + 1 < s.size() && s[exp] == '0') s.erase(exp, 1);
				return s;
			}
		}
		return printf_string("%.*e", 17, v);
	}
	for (int p = 1; p <= 20; p++) {
		std::string s = printf_string("%.*f", p, v);
		if (std::strtod(s.c_str(), nullptr) == v) return s;
	}
	return printf_string("%.17f", v);
}

std::size_t cp_count(std::string_view s) {
	std::size_t n = 0;
	for (char c : s) {
		if ((static_cast<unsigned char>(c) & 0xC0) != 0x80) n++;
	}
	return n;
}

std::size_t cp_prefix_bytes(std::string_view s, std::size_t n) {
	std::size_t count = 0, i = 0;
	while (i < s.size() && count < n) {
		i++;
		while (i < s.size() && (static_cast<unsigned char>(s[i]) & 0xC0) == 0x80) i++;
		count++;
	}
	return i;
}

std::string cp_truncate(std::string_view s, std::size_t width) {
	if (cp_count(s) <= width) return std::string(s);
	std::string out(s.substr(0, cp_prefix_bytes(s, width - 1)));
	out += "\xE2\x80\xA6";
	return out;
}
