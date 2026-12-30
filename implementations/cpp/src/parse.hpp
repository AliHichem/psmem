#ifndef PSMEM_PARSE_HPP
#define PSMEM_PARSE_HPP

#include <cstdint>
#include <string>
#include <string_view>

enum class ParseErr { Ok, Missing, NoValue, BadValue };

// Parses the first integer after the first line starting with `key`
// (e.g. "Pss:" or "MemTotal:"). Pure text parsing, no I/O.
ParseErr kb_field(std::string_view text, std::string_view key, std::uint64_t& out);
ParseErr smaps_rollup_pss(std::string_view text, std::uint64_t& out);
ParseErr mem_total(std::string_view text, std::uint64_t& out);

// All-digits, non-empty: a /proc entry name that is a pid.
bool is_pid_name(std::string_view s);

// Strips one trailing '\n' from comm text in place.
void strip_comm(std::string& s);

// Copy of `s` with invalid UTF-8 bytes replaced by U+FFFD, one replacement per bad byte.
std::string lossy_utf8(std::string_view s);

#endif
