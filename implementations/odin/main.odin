package main

import "core:fmt"
import "core:math"
import "core:os"
import posix "core:sys/posix"
import "core:slice"
import "core:strconv"
import "core:sync"
import "core:strings"
import "core:thread"

VERSION :: "0.1.0"
PROC_ROOT :: "/proc"
DEFAULT_TOP :: 50
NAME_MAX :: 32
BAR_MIN :: 10
BAR_MAX :: 60
FALLBACK_WIDTH :: 80

USAGE :: `usage: psmem_odin [-n N] [-p NAME] [--json]

  -n N        show the top N programs (default 50, 0 = all)
  -p NAME     only programs whose name contains NAME (case-insensitive)
  --json      print JSON instead of a table
  --version   print the version and exit
  -h, --help  print this help and exit
`

Program :: struct {
	name:  string,
	procs: int,
	pss_kb: u64,
}

Report :: struct {
	programs: [dynamic]Program,
	used_kb:  u64,
	total_kb: u64,
	skipped:  int,
}

top_count :: proc(rep: ^Report, top: int) -> int {
	if top == 0 || top > len(rep.programs) do return len(rep.programs)
	return top
}

share_of :: proc(rep: ^Report, p: Program) -> f64 {
	if rep.used_kb == 0 do return 0
	return f64(p.pss_kb) * 100.0 / f64(rep.used_kb)
}

// --- libc edge: procfs reads and terminal queries ---------------------------

@(private = "file")
foreign {
	@(link_name = "ioctl") c_ioctl :: proc(fd: int, request: uint, arg: rawptr) -> int ---
	@(link_name = "getenv") c_getenv :: proc(name: cstring) -> cstring ---
	@(link_name = "opendir") c_opendir :: proc(path: cstring) -> rawptr ---
	@(link_name = "readdir") c_readdir :: proc(dir: rawptr) -> ^Dirent ---
}

Dirent :: struct {
	d_ino:    u64,
	d_off:    i64,
	d_reclen: u16,
	d_type:   u8,
	d_name:   [256]byte,
}

Winsize :: struct {
	ws_row, ws_col, ws_xpixel, ws_ypixel: u16,
}

TIOCGWINSZ :: 0x5413

Read_Err :: enum { Ok, Not_Found, Other }

// Reads to EOF (procfs reports size 0). Over `max` bytes is unreadable.
read_capped :: proc(path: string, max: int) -> (string, Read_Err) {
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	fd := posix.open(cpath, {})
	if int(fd) < 0 {
		if posix.get_errno() == .ENOENT do return "", .Not_Found
		return "", .Other
	}
	defer posix.close(fd)
	b := strings.builder_make(context.temp_allocator)
	buf: [4096]byte
	for {
		want := min(len(buf), max + 1 - strings.builder_len(b))
		if want <= 0 do return "", .Other
		n := posix.read(fd, raw_data(buf[:]), uint(want))
		if n < 0 do return "", .Other
		if n == 0 do break
		strings.write_bytes(&b, buf[:n])
	}
	if strings.builder_len(b) > max do return "", .Other
	return strings.to_string(b), .Ok
}

stdout_is_terminal :: proc() -> bool { return bool(posix.isatty(posix.FD(1))) }

stdout_width :: proc() -> int {
	ws: Winsize
	if c_ioctl(1, TIOCGWINSZ, &ws) != 0 || ws.ws_col == 0 do return 0
	return int(ws.ws_col)
}

is_root :: proc() -> bool { return posix.geteuid() == 0 }

no_color :: proc() -> bool {
	v := c_getenv("NO_COLOR")
	return v != nil && len(string(v)) > 0
}

// --- scan -------------------------------------------------------------------

Proc_Kind :: enum { Counted, No_Address_Space, Unreadable }

proc_error :: proc(e: Read_Err) -> Proc_Kind {
	// ENOENT is what procfs returns for ESRCH: a process that exited
	// mid-scan. It counts as "no address space", not skipped.
	return .No_Address_Space if e == .Not_Found else .Unreadable
}

read_process :: proc(root, pid: string) -> (name: string, pss: u64, kind: Proc_Kind) {
	// smaps_rollup first: a skipped process then costs one failed read.
	rollup, err := read_capped(strings.concatenate({root, "/", pid, "/smaps_rollup"}, context.temp_allocator), 1 << 16)
	if err != .Ok do return "", 0, proc_error(err)
	comm_text, err2 := read_capped(strings.concatenate({root, "/", pid, "/comm"}, context.temp_allocator), 1 << 16)
	if err2 != .Ok do return "", 0, proc_error(err2)
	kb, perr := smaps_rollup_pss(rollup)
	switch perr {
	case .Ok:
	case .Missing:
		return "", 0, .No_Address_Space
	case .No_Value, .Bad_Value:
		return "", 0, .Unreadable
	}
	return lossy_utf8(comm_name(comm_text)), kb, .Counted
}

Scan_Shared :: struct {
	mutex: sync.Mutex,
	next:  int,
	wg:    sync.Wait_Group,
}

Worker :: struct {
	root:   string,
	pids:   []string,
	shared: ^Scan_Shared,
	rep:    Report,
}

account :: proc(rep: ^Report, name: string, pss: u64, kind: Proc_Kind) {
	switch kind {
	case .Counted:
		for &p in rep.programs {
			if p.name == name {
				p.procs += 1
				p.pss_kb += pss
				return
			}
		}
		append(&rep.programs, Program{name = name, procs = 1, pss_kb = pss})
	case .No_Address_Space:
	case .Unreadable:
		rep.skipped += 1
	}
}

// Dynamic counter over the pid list, like the Go/Rust scans: pids vary
// wildly in cost, so static chunks would leave threads idle.
scan_worker :: proc(data: rawptr) {
	w := (^Worker)(data)
	defer sync.wait_group_done(&w.shared.wg)
	// Workers read many pid files; the per-thread temp arena balloons
	// (each thread grows its own), so read via the heap allocator instead
	// (short-lived process: these allocations are simply left unreclaimed).
	context.temp_allocator = context.allocator
	for {
		sync.mutex_lock(&w.shared.mutex)
		i := w.shared.next
		w.shared.next += 1
		sync.mutex_unlock(&w.shared.mutex)
		if i >= len(w.pids) do break
		name, pss, kind := read_process(w.root, w.pids[i])
		account(&w.rep, name, pss, kind)
	}
}

scan :: proc(root: string) -> (rep: Report, err_msg: string) {
	meminfo_path := strings.concatenate({root, "/meminfo"}, context.temp_allocator)
	text, rerr := read_capped(meminfo_path, 1 << 20)
	if rerr != .Ok do return {}, "cannot read /proc/meminfo"
	total, perr := mem_total(text)
	if perr != .Ok do return {}, "cannot parse MemTotal in /proc/meminfo"
	rep.total_kb = total

	dir := c_opendir(strings.clone_to_cstring(root, context.temp_allocator))
	if dir == nil do return {}, "cannot read /proc"
	pids := make([dynamic]string)
	for {
		entry := c_readdir(dir)
		if entry == nil do break
		pid := string(cstring(&entry.d_name[0]))
		if !is_pid(pid) do continue
		append(&pids, strings.clone(pid))
	}
	posix.closedir(posix.DIR(dir))

	if len(pids) > 0 {
		nworkers := int(posix.sysconf(posix.SC(posix._SC_NPROCESSORS_ONLN)))
		if nworkers < 1 do nworkers = 4
		nworkers = min(nworkers, len(pids))
		shared := Scan_Shared{}
		workers := make([]Worker, nworkers)
		sync.wait_group_add(&shared.wg, nworkers)
		spawned := 0
		for k in 0 ..< nworkers {
			workers[k] = Worker{root = root, pids = pids[:], shared = &shared}
			if thread.create_and_start_with_data(&workers[k], scan_worker) != nil {
				spawned += 1
			}
		}
		// Unspawned workers never call done; balance their counts.
		sync.wait_group_add(&shared.wg, -(nworkers - spawned))
		if spawned == 0 {
			for pid in pids {
				name, pss, kind := read_process(root, pid)
				account(&rep, name, pss, kind)
			}
		} else {
			sync.wait_group_wait(&shared.wg)
			for w in workers {
				rep.skipped += w.rep.skipped
				for p in w.rep.programs {
					found := false
					for &q in rep.programs {
						if q.name == p.name {
							q.procs += p.procs
							q.pss_kb += p.pss_kb
							found = true
							break
						}
					}
					if !found do append(&rep.programs, p)
				}
			}
		}
	}

	slice.sort_by(rep.programs[:], proc(a, b: Program) -> bool {
		if a.pss_kb != b.pss_kb do return a.pss_kb > b.pss_kb
		return a.name < b.name
	})
	for p in rep.programs do rep.used_kb += p.pss_kb
	return rep, ""
}

filter_report :: proc(rep: ^Report, needle: string) {
	want := strings.to_lower(needle, context.temp_allocator)
	kept := make([dynamic]Program, context.temp_allocator)
	used: u64 = 0
	for p in rep.programs {
		if !strings.contains(strings.to_lower(p.name, context.temp_allocator), want) do continue
		append(&kept, p)
		used += p.pss_kb
	}
	rep.programs = kept
	rep.used_kb = used
}

// --- JSON -------------------------------------------------------------------

json_string :: proc(b: ^strings.Builder, s: string) {
	strings.write_byte(b, '"')
	for i := 0; i < len(s); i += 1 {
		switch s[i] {
		case '"': strings.write_string(b, "\\\"")
		case '\\': strings.write_string(b, "\\\\")
		case '\n': strings.write_string(b, "\\n")
		case '\r': strings.write_string(b, "\\r")
		case '\t': strings.write_string(b, "\\t")
		case '\b': strings.write_string(b, "\\b")
		case '\f': strings.write_string(b, "\\f")
		case:
			if s[i] < ' ' {
				fmt.sbprintf(b, "\\u%04x", s[i])
			} else {
				strings.write_byte(b, s[i])
			}
		}
	}
	strings.write_byte(b, '"')
}

render_json :: proc(rep: ^Report, top: int) -> string {
	b := strings.builder_make(context.temp_allocator)
	shown := top_count(rep, top)
	fmt.sbprintf(&b, "{{\n  \"total_kb\": %d,\n  \"used_kb\": %d,\n  \"program_count\": %d,\n  \"skipped\": %d,\n  \"programs\": ",
		rep.total_kb, rep.used_kb, len(rep.programs), rep.skipped)
	if shown == 0 {
		strings.write_string(&b, "[]\n}\n")
		return strings.to_string(b)
	}
	strings.write_string(&b, "[\n")
	for i in 0 ..< shown {
		p := rep.programs[i]
		strings.write_string(&b, "    {\n      \"name\": ")
		json_string(&b, p.name)
		fmt.sbprintf(&b, ",\n      \"procs\": %d,\n      \"pss_kb\": %d,\n      \"share_percent\": %s\n    }%s\n",
			p.procs, p.pss_kb, share_text(share_of(rep, p), context.temp_allocator), i + 1 < shown ? "," : "")
	}
	strings.write_string(&b, "  ]\n}\n")
	return strings.to_string(b)
}

// --- table ------------------------------------------------------------------

level_color :: proc(share: f64) -> string {
	if share < 10 do return "\x1b[32m"
	if share <= 25 do return "\x1b[33m"
	return "\x1b[31m"
}

pad_str :: proc(s: string, width: int) -> string {
	n := cp_count(s)
	if n >= width do return s
	return strings.concatenate({s, strings.repeat(" ", width - n, context.temp_allocator)}, context.temp_allocator)
}

pad_left_num :: proc(s: string, width: int) -> string {
	n := cp_count(s)
	if n >= width do return s
	return strings.concatenate({strings.repeat(" ", width - n, context.temp_allocator), s}, context.temp_allocator)
}

render_table :: proc(rep: ^Report, top, width: int, pretty: bool) -> string {
	b := strings.builder_make(context.temp_allocator)
	rows := top_count(rep, top)
	name_w := len("PROGRAM")
	procs_w := len("PROCS")
	mem_w := len("MEMORY")
	max_pss: u64 = 1
	for i in 0 ..< rows {
		p := rep.programs[i]
		name_w = max(name_w, min(cp_count(p.name), NAME_MAX))
		procs_w = max(procs_w, len(int_str(p.procs, context.temp_allocator)))
		mem_w = max(mem_w, len(format_kb(p.pss_kb, context.temp_allocator)))
		max_pss = max(max_pss, p.pss_kb)
	}
	pct_w := rows == 0 ? len("USE%") : 6
	fixed := name_w + procs_w + mem_w + 6 + pct_w + 4
	bar_w := rows == 0 ? len("SHARE") : clamp(width - fixed, BAR_MIN, BAR_MAX)

	fmt.sbprintf(&b, "%d program%s · %s used · %s total\n",
		len(rep.programs), len(rep.programs) == 1 ? "" : "s",
		format_kb(rep.used_kb, context.temp_allocator), format_kb(rep.total_kb, context.temp_allocator))
	fmt.sbprintf(&b, " %s  %s  %s  %s  %s \n",
		pad_str("PROGRAM", name_w), pad_left_num("PROCS", procs_w),
		pad_left_num("MEMORY", mem_w), pad_str("SHARE", bar_w), pad_left_num("USE%", pct_w))

	for idx := rows - 1; idx >= 0; idx -= 1 {
		p := rep.programs[idx]
		share := share_of(rep, p)
		filled := 0
		if max_pss != 0 && bar_w != 0 {
			filled = int(math.round(f64(p.pss_kb) / f64(max_pss) * f64(bar_w)))
			if p.pss_kb > 0 do filled = max(filled, 1)
		}
		strings.write_string(&b, " ")
		strings.write_string(&b, pad_str(cp_truncate(p.name, name_w, context.temp_allocator), name_w))
		strings.write_string(&b, "  ")
		strings.write_string(&b, pad_left_num(int_str(p.procs, context.temp_allocator), procs_w))
		strings.write_string(&b, "  ")
		strings.write_string(&b, pad_left_num(format_kb(p.pss_kb, context.temp_allocator), mem_w))
		strings.write_string(&b, "  ")
		// Bar colour wraps the filled and empty cells together.
		if pretty do strings.write_string(&b, level_color(share))
		strings.write_string(&b, strings.repeat("#", filled, context.temp_allocator))
		strings.write_string(&b, strings.repeat(" ", bar_w - filled, context.temp_allocator))
		if pretty do strings.write_string(&b, "\x1b[0m")
		strings.write_string(&b, "  ")
		if pretty do strings.write_string(&b, level_color(share))
		strings.write_string(&b, pad_left_num(fmt.tprintf("%.1f%%", share), pct_w))
		if pretty do strings.write_string(&b, "\x1b[0m")
		strings.write_string(&b, " \n")
	}
	return strings.to_string(b)
}

// --- args / main ------------------------------------------------------------

Flags :: struct {
	top:    int,
	needle: string,
	has_needle: bool,
	json:   bool,
}

main :: proc() {
	args := os.args
	argv := args[1:]
	flags := Flags{top = DEFAULT_TOP}
	bad_msg := ""
	action := 0 // 0 run, 1 help, 2 version, -1 bad
	i := 0
	for i < len(argv) {
		a := argv[i]
		if a == "-h" || a == "--help" {
			action = 1; break
		} else if a == "--version" {
			action = 2; break
		} else if a == "--json" {
			flags.json = true
		} else if strings.has_prefix(a, "-n") {
			value := ""
			if len(a) > 2 {
				value = a[2:]
			} else {
				i += 1
				if i >= len(argv) { bad_msg = "option -n requires a value"; action = -1; break }
				value = argv[i]
			}
			n, ok := strconv.parse_int(value)
			if !ok { bad_msg = strings.concatenate({"invalid value for -n: '", value, "'"}, context.temp_allocator); action = -1; break }
			flags.top = n <= 0 ? 0 : n
		} else if strings.has_prefix(a, "-p") {
			value := ""
			if len(a) > 2 {
				value = a[2:]
			} else {
				i += 1
				if i >= len(argv) { bad_msg = "option -p requires a value"; action = -1; break }
				value = argv[i]
			}
			flags.needle = value
			flags.has_needle = len(value) > 0
		} else {
			bad_msg = strings.concatenate({"unexpected argument '", a, "'"}, context.temp_allocator); action = -1; break
		}
		i += 1
	}

	if action == 1 {
		fmt.print(USAGE)
		return
	}
	if action == 2 {
		fmt.printf("psmem_odin %s\n", VERSION)
		return
	}
	if action == -1 {
		fmt.eprintf("psmem_odin: %s\nrun 'psmem_odin --help' for usage\n", bad_msg)
		os.exit(1)
	}

	rep, err_msg := scan(PROC_ROOT)
	if err_msg != "" {
		fmt.eprintf("psmem_odin: %s\n", err_msg)
		os.exit(1)
	}
	if flags.has_needle do filter_report(&rep, flags.needle)

	out := ""
	if flags.json {
		out = render_json(&rep, flags.top)
	} else {
		pretty := stdout_is_terminal() && !no_color()
		width := stdout_width()
		if width == 0 do width = FALLBACK_WIDTH
		out = render_table(&rep, flags.top, width, pretty)
		if rep.skipped > 0 && !is_root() {
			out = strings.concatenate({out, fmt.tprintf("note: skipped %d process(es) that vanished or were unreadable; run as root for full results\n", rep.skipped)}, context.temp_allocator)
		}
	}

	// A closed pipe is not an error for a reader that has stopped.
	_, werr := os.write(os.stdout, transmute([]byte)out)
	if werr != nil && posix.get_errno() != .EPIPE {
		fmt.eprintf("psmem_odin: %v\n", werr)
		os.exit(1)
	}
}
