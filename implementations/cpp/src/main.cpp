// psmem_cpp: PSS memory per program, read from /proc. Read-only.

#include <dirent.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <sys/types.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <cmath>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <system_error>
#include <thread>
#include <unordered_map>
#include <vector>

#include "format.hpp"
#include "parse.hpp"

namespace {

constexpr const char* kVersion = "0.1.0";
constexpr const char* kProcRoot = "/proc";
constexpr long kDefaultTop = 50;
constexpr std::size_t kNameMax = 32;
constexpr long kBarMin = 10;
constexpr long kBarMax = 60;
constexpr long kFallbackWidth = 80;
constexpr std::size_t kMaxProcFile = 1u << 16;
constexpr std::size_t kMaxMeminfo = 1u << 20;

// --- report ----------------------------------------------------------------

struct Program {
	std::string name;
	long procs = 0;
	std::uint64_t pss_kb = 0;
};

struct Report {
	std::vector<Program> programs; // sorted: PSS descending, then name bytewise
	std::uint64_t used_kb = 0;
	std::uint64_t total_kb = 0;
	int skipped = 0;
};

std::size_t top_count(const Report& rep, long top) {
	if (top <= 0 || static_cast<std::size_t>(top) > rep.programs.size())
		return rep.programs.size();
	return static_cast<std::size_t>(top);
}

double share_of(const Report& rep, const Program& p) {
	if (rep.used_kb == 0) return 0.0;
	return static_cast<double>(p.pss_kb) * 100.0 / static_cast<double>(rep.used_kb);
}

// --- low-level procfs reads ------------------------------------------------

enum class ReadErr { Ok, NotFound, Other };

class Fd {
public:
	explicit Fd(int fd) : fd_(fd) {}
	~Fd() {
		if (fd_ >= 0) ::close(fd_);
	}
	Fd(const Fd&) = delete;
	Fd& operator=(const Fd&) = delete;
	int get() const { return fd_; }

private:
	int fd_;
};

// Reads a procfs file to EOF (its reported size is 0). More than `max` bytes
// is unreadable. The text is cut at the first NUL, as C string handling would.
ReadErr read_capped(const char* path, std::size_t max, std::string& out) {
	const int raw = ::open(path, O_RDONLY | O_CLOEXEC);
	if (raw < 0) return errno == ENOENT ? ReadErr::NotFound : ReadErr::Other;
	const Fd fd(raw);
	std::size_t len = 0;
	out.resize(4096);
	for (;;) {
		if (len == out.size()) out.resize(out.size() * 2);
		const std::size_t want = std::min(out.size() - len, max + 1 - len);
		if (want == 0) return ReadErr::Other;
		const ssize_t n = ::read(fd.get(), &out[len], want);
		if (n < 0) return ReadErr::Other;
		if (n == 0) break;
		len += static_cast<std::size_t>(n);
	}
	out.resize(len);
	out.resize(std::strlen(out.c_str()));
	return ReadErr::Ok;
}

enum class ProcKind { Counted, NoAddressSpace, Unreadable };

ProcKind proc_error(ReadErr e) {
	// ENOENT is what procfs returns for ESRCH: a process that exited
	// mid-scan. It counts as "no address space", not skipped.
	return e == ReadErr::NotFound ? ProcKind::NoAddressSpace : ProcKind::Unreadable;
}

ProcKind read_process(const std::string& root, const std::string& pid,
                      std::string& name, std::uint64_t& pss) {
	// smaps_rollup first: a skipped process then costs one failed read.
	std::string rollup;
	if (ReadErr e = read_capped((root + "/" + pid + "/smaps_rollup").c_str(),
	                            kMaxProcFile, rollup);
	    e != ReadErr::Ok)
		return proc_error(e);
	std::string comm;
	if (ReadErr e = read_capped((root + "/" + pid + "/comm").c_str(), kMaxProcFile, comm);
	    e != ReadErr::Ok)
		return proc_error(e);

	std::uint64_t value = 0;
	switch (smaps_rollup_pss(rollup, value)) {
	case ParseErr::Ok: break;
	case ParseErr::Missing: return ProcKind::NoAddressSpace;
	default: return ProcKind::Unreadable;
	}
	strip_comm(comm);
	name = lossy_utf8(comm);
	pss = value;
	return ProcKind::Counted;
}

// --- scan ------------------------------------------------------------------

struct Agg {
	long procs = 0;
	std::uint64_t pss_kb = 0;
};

using Programs = std::unordered_map<std::string, Agg>;

// Each worker owns its aggregation; the main thread reads it only after join.
struct Partial {
	Programs programs;
	int skipped = 0;
};

// Pulls pid indices from one shared counter. Pids vary wildly in cost, so
// dynamic pulling beats static chunks.
void scan_worker(const std::string& root, const std::vector<std::string>& pids,
                 std::atomic<std::size_t>& next, Partial& out) {
	for (;;) {
		const std::size_t i = next.fetch_add(1, std::memory_order_relaxed);
		if (i >= pids.size()) break;
		std::string name;
		std::uint64_t pss = 0;
		const ProcKind kind = read_process(root, pids[i], name, pss);
		if (kind == ProcKind::Unreadable) {
			out.skipped++;
			continue;
		}
		if (kind != ProcKind::Counted) continue;
		Agg& a = out.programs[std::move(name)];
		a.procs++;
		a.pss_kb += pss;
	}
}

// Moves every entry of `src` into `dst` by node handle, summing entries
// present in both.
void merge_into(Programs& dst, Programs& src) {
	for (auto it = src.begin(); it != src.end();) {
		auto node = src.extract(it++);
		const auto found = dst.find(node.key());
		if (found == dst.end()) {
			dst.insert(std::move(node));
		} else {
			found->second.procs += node.mapped().procs;
			found->second.pss_kb += node.mapped().pss_kb;
		}
	}
}

struct DirCloser {
	void operator()(DIR* d) const { ::closedir(d); }
};

enum class ScanErr { None, NoMeminfo, BadMemTotal, NoProc };

const char* scan_error_text(ScanErr e) {
	switch (e) {
	case ScanErr::NoMeminfo: return "cannot read /proc/meminfo";
	case ScanErr::BadMemTotal: return "cannot parse MemTotal in /proc/meminfo";
	case ScanErr::NoProc: return "cannot read /proc";
	case ScanErr::None: break;
	}
	return "";
}

ScanErr scan(const std::string& root, Report& rep) {
	std::string meminfo;
	if (read_capped((root + "/meminfo").c_str(), kMaxMeminfo, meminfo) != ReadErr::Ok)
		return ScanErr::NoMeminfo;
	if (mem_total(meminfo, rep.total_kb) != ParseErr::Ok) return ScanErr::BadMemTotal;

	std::unique_ptr<DIR, DirCloser> dir(::opendir(root.c_str()));
	if (!dir) return ScanErr::NoProc;
	std::vector<std::string> pids;
	while (const dirent* entry = ::readdir(dir.get())) {
		if (is_pid_name(entry->d_name)) pids.emplace_back(entry->d_name);
	}
	dir.reset();

	Programs merged;
	if (!pids.empty()) {
		const long ncpu = ::sysconf(_SC_NPROCESSORS_ONLN);
		std::size_t nworkers = ncpu > 0 ? static_cast<std::size_t>(ncpu) : 1;
		nworkers = std::min(nworkers, pids.size());

		std::vector<Partial> parts(nworkers);
		std::atomic<std::size_t> next{0};
		std::vector<std::thread> threads;
		threads.reserve(nworkers);
		for (std::size_t k = 0; k < nworkers; k++) {
			try {
				threads.emplace_back(scan_worker, std::cref(root), std::cref(pids),
				                     std::ref(next), std::ref(parts[k]));
			} catch (const std::system_error&) {
				// No thread for this slot; the others (or the caller) pull its work.
			}
		}
		// No thread could start: run the worker loop on the calling thread.
		if (threads.empty()) scan_worker(root, pids, next, parts[0]);
		for (std::thread& t : threads) t.join();

		for (Partial& part : parts) {
			rep.skipped += part.skipped;
			if (merged.empty()) merged = std::move(part.programs);
			else merge_into(merged, part.programs);
		}
	}

	rep.programs.reserve(merged.size());
	for (auto it = merged.begin(); it != merged.end();) {
		auto node = merged.extract(it++);
		rep.programs.push_back(
		    Program{std::move(node.key()), node.mapped().procs, node.mapped().pss_kb});
	}
	std::sort(rep.programs.begin(), rep.programs.end(),
	          [](const Program& a, const Program& b) {
		          if (a.pss_kb != b.pss_kb) return a.pss_kb > b.pss_kb;
		          return a.name < b.name;
	          });
	for (const Program& p : rep.programs) rep.used_kb += p.pss_kb;
	return ScanErr::None;
}

// ASCII case-insensitive substring match.
bool contains_ci(std::string_view name, std::string_view needle) {
	const auto lower = [](char c) {
		return (c >= 'A' && c <= 'Z') ? static_cast<char>(c - 'A' + 'a') : c;
	};
	return std::search(name.begin(), name.end(), needle.begin(), needle.end(),
	                   [&](char a, char b) { return lower(a) == lower(b); }) != name.end();
}

void filter_report(Report& rep, std::string_view needle) {
	rep.programs.erase(
	    std::remove_if(rep.programs.begin(), rep.programs.end(),
	                   [&](const Program& p) { return !contains_ci(p.name, needle); }),
	    rep.programs.end());
	rep.used_kb = 0;
	for (const Program& p : rep.programs) rep.used_kb += p.pss_kb;
}

// --- JSON ------------------------------------------------------------------

void json_write_string(std::string& out, std::string_view text) {
	out += '"';
	for (char ch : text) {
		const auto c = static_cast<unsigned char>(ch);
		switch (c) {
		case '"': out += "\\\""; break;
		case '\\': out += "\\\\"; break;
		case '\n': out += "\\n"; break;
		case '\r': out += "\\r"; break;
		case '\t': out += "\\t"; break;
		case '\b': out += "\\b"; break;
		case '\f': out += "\\f"; break;
		default:
			if (c < ' ') out += printf_string("\\u%04x", static_cast<unsigned>(c));
			else out += ch;
		}
	}
	out += '"';
}

void render_json(std::string& out, const Report& rep, long top) {
	const std::size_t shown = top_count(rep, top);
	out += printf_string(
	    "{\n  \"total_kb\": %llu,\n  \"used_kb\": %llu,\n"
	    "  \"program_count\": %zu,\n  \"skipped\": %d,\n  \"programs\": ",
	    static_cast<unsigned long long>(rep.total_kb),
	    static_cast<unsigned long long>(rep.used_kb), rep.programs.size(), rep.skipped);
	if (shown == 0) {
		out += "[]\n}\n";
		return;
	}
	out += "[\n";
	for (std::size_t i = 0; i < shown; i++) {
		const Program& p = rep.programs[i];
		out += "    {\n      \"name\": ";
		json_write_string(out, p.name);
		out += printf_string(
		    ",\n      \"procs\": %ld,\n      \"pss_kb\": %llu,\n"
		    "      \"share_percent\": %s\n    }%s",
		    p.procs, static_cast<unsigned long long>(p.pss_kb),
		    share_text(share_of(rep, p)).c_str(), i + 1 < shown ? "," : "");
		out += "\n";
	}
	out += "  ]\n}\n";
}

// --- table -----------------------------------------------------------------

void pad_left(std::string& out, std::string_view text, std::size_t width) {
	out += text;
	const std::size_t n = cp_count(text);
	if (width > n) out.append(width - n, ' ');
}

void pad_right(std::string& out, std::string_view text, std::size_t width) {
	const std::size_t n = cp_count(text);
	if (width > n) out.append(width - n, ' ');
	out += text;
}

const char* level_color(double share) {
	if (share < 10) return "\x1b[32m";
	if (share <= 25) return "\x1b[33m";
	return "\x1b[31m";
}

void render_table(std::string& out, const Report& rep, long top, long width, bool pretty) {
	const std::size_t rows = top_count(rep, top);
	std::size_t name_w = std::strlen("PROGRAM");
	std::size_t procs_w = std::strlen("PROCS");
	std::size_t mem_w = std::strlen("MEMORY");
	std::uint64_t max_pss = 1;
	for (std::size_t i = 0; i < rows; i++) {
		const Program& p = rep.programs[i];
		name_w = std::max(name_w, std::min(cp_count(p.name), kNameMax));
		procs_w = std::max(procs_w, std::to_string(p.procs).size());
		mem_w = std::max(mem_w, format_kb(p.pss_kb).size());
		max_pss = std::max(max_pss, p.pss_kb);
	}
	const std::size_t pct_w = rows == 0 ? std::strlen("USE%") : 6;
	const long fixed = static_cast<long>(name_w + procs_w + mem_w + 6 + pct_w + 4);
	long bar_w = rows == 0 ? static_cast<long>(std::strlen("SHARE")) : width - fixed;
	if (rows != 0) bar_w = std::clamp(bar_w, kBarMin, kBarMax);

	const std::string used = format_kb(rep.used_kb);
	const std::string total = format_kb(rep.total_kb);
	out += printf_string("%zu program%s \xC2\xB7 %s used \xC2\xB7 %s total\n",
	                     rep.programs.size(), rep.programs.size() == 1 ? "" : "s",
	                     used.c_str(), total.c_str());

	out += ' ';
	pad_left(out, "PROGRAM", name_w);
	out += "  ";
	pad_right(out, "PROCS", procs_w);
	out += "  ";
	pad_right(out, "MEMORY", mem_w);
	out += "  ";
	pad_left(out, "SHARE", static_cast<std::size_t>(bar_w));
	out += "  ";
	pad_right(out, "USE%", pct_w);
	out += " \n";

	for (std::size_t idx = rows; idx-- > 0;) {
		const Program& p = rep.programs[idx];
		const double share = share_of(rep, p);
		long filled = std::lround(static_cast<double>(p.pss_kb) /
		                          static_cast<double>(max_pss) * static_cast<double>(bar_w));
		if (p.pss_kb > 0 && filled < 1) filled = 1;

		out += ' ';
		pad_left(out, cp_truncate(p.name, name_w), name_w);
		out += "  ";
		pad_right(out, std::to_string(p.procs), procs_w);
		out += "  ";
		pad_right(out, format_kb(p.pss_kb), mem_w);
		out += "  ";
		if (pretty) out += level_color(share);
		out.append(static_cast<std::size_t>(filled), '#');
		out.append(static_cast<std::size_t>(bar_w - filled), ' ');
		if (pretty) out += "\x1b[0m";
		out += "  ";
		if (pretty) out += level_color(share);
		pad_right(out, printf_string("%.1f%%", share), pct_w);
		if (pretty) out += "\x1b[0m";
		out += " \n";
	}
}

// --- terminal --------------------------------------------------------------

bool stdout_is_terminal() { return ::isatty(STDOUT_FILENO) == 1; }

long stdout_width() {
	winsize ws{};
	if (::ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) != 0 || ws.ws_col == 0) return 0;
	return ws.ws_col;
}

// --- args / main -----------------------------------------------------------

constexpr const char* kUsage =
    "usage: psmem_cpp [-n N] [-p NAME] [--json]\n"
    "\n"
    "  -n N        show the top N programs (default 50, 0 = all)\n"
    "  -p NAME     only programs whose name contains NAME (case-insensitive)\n"
    "  --json      print JSON instead of a table\n"
    "  --version   print the version and exit\n"
    "  -h, --help  print this help and exit\n";

struct Options {
	long top = kDefaultTop;
	std::string needle; // empty: no name filter
	bool json = false;
};

enum class Action { Run, Help, Version };

bool starts_with(std::string_view s, std::string_view prefix) {
	return s.substr(0, prefix.size()) == prefix;
}

// Truncates to at most `max` bytes, as a fixed-size C buffer would.
std::string clip(std::string_view s, std::size_t max) {
	return std::string(s.substr(0, max));
}

// Returns the message for a bad command line, or nullopt on success.
std::optional<std::string> parse_args(int argc, char** argv, Options& opts, Action& action) {
	action = Action::Run;
	for (int i = 1; i < argc; i++) {
		const char* arg = argv[i];
		const std::string_view a(arg);
		if (a == "-h" || a == "--help") {
			action = Action::Help;
			return std::nullopt;
		}
		if (a == "--version") {
			action = Action::Version;
			return std::nullopt;
		}
		if (a == "--json") {
			opts.json = true;
		} else if (starts_with(a, "-n")) {
			const char* value = a.size() > 2 ? arg + 2 : nullptr;
			if (!value) {
				if (++i >= argc) return "option -n requires a value";
				value = argv[i];
			}
			char* end = nullptr;
			errno = 0;
			const long n = std::strtol(value, &end, 10);
			if (errno != 0 || end == value || *end != '\0')
				return "invalid value for -n: '" + clip(value, 63) + "'";
			opts.top = n <= 0 ? 0 : n;
		} else if (starts_with(a, "-p")) {
			const char* value = a.size() > 2 ? arg + 2 : nullptr;
			if (!value) {
				if (++i >= argc) return "option -p requires a value";
				value = argv[i];
			}
			opts.needle = value;
		} else {
			return clip("unexpected argument '" + std::string(a) + "'", 255);
		}
	}
	return std::nullopt;
}

} // namespace

int main(int argc, char** argv) {
	std::signal(SIGPIPE, SIG_IGN);

	Options opts;
	Action action = Action::Run;
	if (const auto err = parse_args(argc, argv, opts, action)) {
		std::fprintf(stderr, "psmem_cpp: %s\nrun 'psmem_cpp --help' for usage\n", err->c_str());
		return 1;
	}
	if (action == Action::Help) {
		std::fputs(kUsage, stdout);
		return 0;
	}
	if (action == Action::Version) {
		std::printf("psmem_cpp %s\n", kVersion);
		return 0;
	}

	Report rep;
	if (const ScanErr err = scan(kProcRoot, rep); err != ScanErr::None) {
		std::fprintf(stderr, "psmem_cpp: %s\n", scan_error_text(err));
		return 1;
	}
	if (!opts.needle.empty()) filter_report(rep, opts.needle);

	std::string out;
	if (opts.json) {
		render_json(out, rep, opts.top);
	} else {
		const char* no_color = std::getenv("NO_COLOR");
		const bool pretty = stdout_is_terminal() && !(no_color && no_color[0]);
		long width = stdout_width();
		if (width == 0) width = kFallbackWidth;
		render_table(out, rep, opts.top, width, pretty);
		if (rep.skipped > 0 && ::geteuid() != 0) {
			out += printf_string(
			    "note: skipped %d process(es) that vanished or were unreadable; "
			    "run as root for full results\n",
			    rep.skipped);
		}
	}

	int rc = 0;
	if (!out.empty() && std::fwrite(out.data(), 1, out.size(), stdout) != out.size()) {
		if (errno != EPIPE) {
			std::fprintf(stderr, "psmem_cpp: %s\n", std::strerror(errno));
			rc = 1;
		}
	}
	if (std::fflush(stdout) != 0 && errno != EPIPE && rc == 0) {
		std::fprintf(stderr, "psmem_cpp: %s\n", std::strerror(errno));
		rc = 1;
	}
	return rc;
}
