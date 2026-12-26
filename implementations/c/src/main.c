/* psmem_c: PSS memory per program, read from /proc. Read-only. */
#define _POSIX_C_SOURCE 200809L

#include <ctype.h>
#include <pthread.h>
#include <stdatomic.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include "format.h"
#include "parse.h"

#define VERSION "0.1.0"
#define PROC_ROOT "/proc"
#define DEFAULT_TOP 50
#define NAME_MAX 32
#define BAR_MIN 10
#define BAR_MAX 60
#define FALLBACK_WIDTH 80

/* --- growable string buffer ---------------------------------------------- */

typedef struct { char *buf; size_t len, cap; } Str;

static void str_grow(Str *s, size_t need) {
	if (s->len + need + 1 <= s->cap) return;
	size_t cap = s->cap ? s->cap : 256;
	while (cap < s->len + need + 1) cap *= 2;
	s->buf = realloc(s->buf, cap);
	s->cap = cap;
}

static void str_addn(Str *s, const char *text, size_t n) {
	str_grow(s, n);
	memcpy(s->buf + s->len, text, n);
	s->len += n;
	s->buf[s->len] = '\0';
}

static void str_add(Str *s, const char *text) { str_addn(s, text, strlen(text)); }

static void str_addf(Str *s, const char *fmt, ...) {
	char tmp[512];
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(tmp, sizeof tmp, fmt, ap);
	va_end(ap);
	str_add(s, tmp);
}

static void str_repeat(Str *s, char c, long n) {
	for (long i = 0; i < n; i++) str_addn(s, &c, 1);
}

/* --- report --------------------------------------------------------------- */

typedef struct { char *name; long procs; uint64_t pss_kb; } Program;

typedef struct {
	Program *programs;
	size_t len, cap;
	uint64_t used_kb, total_kb;
	int skipped;
} Report;

static size_t top_count(const Report *rep, long top) {
	if (top <= 0 || (size_t)top > rep->len) return rep->len;
	return (size_t)top;
}

static double share_of(const Report *rep, const Program *p) {
	if (rep->used_kb == 0) return 0.0;
	return (double)p->pss_kb * 100.0 / (double)rep->used_kb;
}

/* --- low-level procfs reads ----------------------------------------------- */

enum read_err { RD_OK, RD_NOT_FOUND, RD_OTHER };

/* Reads a procfs file to EOF (its reported size is 0). Over `max` bytes is
 * unreadable. Returns a malloc'd NUL-terminated copy, or NULL. */
static char *read_capped(const char *path, size_t max, enum read_err *err) {
	int fd = open(path, O_RDONLY);
	if (fd < 0) {
		*err = (errno == ENOENT) ? RD_NOT_FOUND : RD_OTHER;
		return NULL;
	}
	size_t cap = 4096, len = 0;
	char *buf = malloc(cap);
	if (!buf) { close(fd); *err = RD_OTHER; return NULL; }
	for (;;) {
		if (len == cap) { cap *= 2; buf = realloc(buf, cap); }
		size_t want = cap - len;
		if (want > max + 1 - len) want = max + 1 - len;
		if (want == 0) { free(buf); close(fd); *err = RD_OTHER; return NULL; }
		ssize_t n = read(fd, buf + len, want);
		if (n < 0) { free(buf); close(fd); *err = RD_OTHER; return NULL; }
		if (n == 0) break;
		len += (size_t)n;
	}
	close(fd);
	if (len > max) { free(buf); *err = RD_OTHER; return NULL; }
	buf = realloc(buf, len + 1);
	buf[len] = '\0';
	*err = RD_OK;
	return buf;
}

enum proc_kind { PK_COUNTED, PK_NO_ADDRESS_SPACE, PK_UNREADABLE };

static enum proc_kind proc_error(enum read_err e) {
	/* ENOENT is what procfs returns for ESRCH: a process that exited
	 * mid-scan. It counts as "no address space", not skipped. */
	return e == RD_NOT_FOUND ? PK_NO_ADDRESS_SPACE : PK_UNREADABLE;
}

static enum proc_kind read_process(const char *root, const char *pid,
                                   char **name_out, uint64_t *pss_out) {
	char path[4096];
	enum read_err err;
	/* smaps_rollup first: a skipped process then costs one failed read. */
	snprintf(path, sizeof path, "%s/%s/smaps_rollup", root, pid);
	char *rollup = read_capped(path, 1u << 16, &err);
	if (!rollup) return proc_error(err);
	snprintf(path, sizeof path, "%s/%s/comm", root, pid);
	char *comm = read_capped(path, 1u << 16, &err);
	if (!comm) { free(rollup); return proc_error(err); }

	uint64_t pss;
	enum parse_err pe = smaps_rollup_pss(rollup, &pss);
	free(rollup);
	if (pe == PE_MISSING) { free(comm); return PK_NO_ADDRESS_SPACE; }
	if (pe != PE_OK) { free(comm); return PK_UNREADABLE; }
	strip_comm(comm);
	*name_out = lossy_utf8(comm);
	free(comm);
	if (!*name_out) return PK_UNREADABLE;
	*pss_out = pss;
	return PK_COUNTED;
}

typedef struct {
	const char *root;
	char **pids;
	size_t count;
	_Atomic size_t *next;
	Report rep; /* programs/len/cap/skipped only */
} Worker;

static void worker_add(Report *rep, char *name, uint64_t pss) {
	size_t i;
	for (i = 0; i < rep->len; i++) {
		if (strcmp(rep->programs[i].name, name) == 0) break;
	}
	if (i == rep->len) {
		if (rep->len == rep->cap) {
			rep->cap = rep->cap ? rep->cap * 2 : 64;
			rep->programs = realloc(rep->programs,
			                        rep->cap * sizeof *rep->programs);
		}
		rep->programs[rep->len].name = name;
		rep->programs[rep->len].procs = 1;
		rep->programs[rep->len].pss_kb = pss;
		rep->len++;
	} else {
		free(name);
		rep->programs[i].procs++;
		rep->programs[i].pss_kb += pss;
	}
}

/* Dynamic counter over the pid list, like the Go/Rust scans: pids vary
 * wildly in cost, so static chunks would leave threads idle. */
static void *scan_worker(void *arg) {
	Worker *w = arg;
	for (;;) {
		size_t i = atomic_fetch_add_explicit(w->next, 1, memory_order_relaxed);
		if (i >= w->count) break;
		char *name = NULL;
		uint64_t pss = 0;
		enum proc_kind kind = read_process(w->root, w->pids[i], &name, &pss);
		if (kind == PK_UNREADABLE) { w->rep.skipped++; continue; }
		if (kind != PK_COUNTED) continue;
		worker_add(&w->rep, name, pss);
	}
	return NULL;
}

static int program_cmp(const void *a, const void *b) {
	const Program *pa = a, *pb = b;
	if (pa->pss_kb != pb->pss_kb) return pa->pss_kb < pb->pss_kb ? 1 : -1;
	return strcmp(pa->name, pb->name);
}

/* Returns 0 on success, else a static error message. */
static const char *scan(const char *root, Report *rep) {
	char path[4096];
	snprintf(path, sizeof path, "%s/meminfo", root);
	enum read_err err;
	char *text = read_capped(path, 1u << 20, &err);
	if (!text) return "cannot read /proc/meminfo";
	uint64_t total;
	if (mem_total(text, &total) != PE_OK) {
		free(text);
		return "cannot parse MemTotal in /proc/meminfo";
	}
	free(text);
	rep->total_kb = total;

	DIR *dir = opendir(root);
	if (!dir) return "cannot read /proc";
	char **pids = NULL;
	size_t npids = 0, pidcap = 0;
	struct dirent *entry;
	while ((entry = readdir(dir)) != NULL) {
		if (!is_pid_name(entry->d_name)) continue;
		if (npids == pidcap) {
			pidcap = pidcap ? pidcap * 2 : 128;
			pids = realloc(pids, pidcap * sizeof *pids);
		}
		pids[npids++] = strdup(entry->d_name);
	}
	closedir(dir);

	if (npids > 0) {
		long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
		size_t nworkers = ncpu > 0 ? (size_t)ncpu : 1;
		if (nworkers > npids) nworkers = npids;
		_Atomic size_t next = 0;
		Worker *workers = calloc(nworkers, sizeof *workers);
		pthread_t *threads = calloc(nworkers, sizeof *threads);
		size_t created = 0;
		for (size_t k = 0; k < nworkers; k++) {
			workers[k].root = root;
			workers[k].pids = pids;
			workers[k].count = npids;
			workers[k].next = &next;
			if (pthread_create(&threads[k], NULL, scan_worker, &workers[k]) == 0)
				created++;
			else
				threads[k] = 0;
		}
		if (created == 0) scan_worker(&workers[0]);
		for (size_t k = 0; k < nworkers; k++)
			if (threads[k]) pthread_join(threads[k], NULL);

		for (size_t k = 0; k < nworkers; k++) {
			rep->skipped += workers[k].rep.skipped;
			for (size_t i = 0; i < workers[k].rep.len; i++) {
				Program *p = &workers[k].rep.programs[i];
				size_t j;
				for (j = 0; j < rep->len; j++) {
					if (strcmp(rep->programs[j].name, p->name) == 0) break;
				}
				if (j == rep->len) {
					if (rep->len == rep->cap) {
						rep->cap = rep->cap ? rep->cap * 2 : 64;
						rep->programs = realloc(rep->programs,
						                        rep->cap * sizeof *rep->programs);
					}
					rep->programs[rep->len++] = *p;
				} else {
					free(p->name);
					rep->programs[j].procs += p->procs;
					rep->programs[j].pss_kb += p->pss_kb;
				}
			}
			free(workers[k].rep.programs);
		}
		free(workers);
		free(threads);
	}
	for (size_t i = 0; i < npids; i++) free(pids[i]);
	free(pids);

	qsort(rep->programs, rep->len, sizeof *rep->programs, program_cmp);
	for (size_t i = 0; i < rep->len; i++) rep->used_kb += rep->programs[i].pss_kb;
	return NULL;
}

static void filter_report(Report *rep, const char *needle) {
	size_t w = 0;
	uint64_t used = 0;
	for (size_t i = 0; i < rep->len; i++) {
		/* ASCII case-insensitive substring. */
		int found = 0;
		size_t nlen = strlen(needle);
		for (const char *p = rep->programs[i].name; *p && !found; p++) {
			size_t j = 0;
			while (needle[j] && p[j] &&
			       tolower((unsigned char)p[j]) == tolower((unsigned char)needle[j]))
				j++;
			if (j == nlen) found = 1;
		}
		if (!found) { free(rep->programs[i].name); continue; }
		rep->programs[w++] = rep->programs[i];
		used += rep->programs[i].pss_kb;
	}
	rep->len = w;
	rep->used_kb = used;
}

/* --- JSON ----------------------------------------------------------------- */

static void json_write_string(Str *s, const char *text) {
	str_add(s, "\"");
	for (const unsigned char *p = (const unsigned char *)text; *p; p++) {
		switch (*p) {
		case '"': str_add(s, "\\\""); break;
		case '\\': str_add(s, "\\\\"); break;
		case '\n': str_add(s, "\\n"); break;
		case '\r': str_add(s, "\\r"); break;
		case '\t': str_add(s, "\\t"); break;
		case '\b': str_add(s, "\\b"); break;
		case '\f': str_add(s, "\\f"); break;
		default:
			if (*p < ' ') str_addf(s, "\\u%04x", *p);
			else str_addn(s, (const char *)p, 1);
		}
	}
	str_add(s, "\"");
}

static void render_json(Str *s, const Report *rep, long top) {
	size_t shown = top_count(rep, top);
	str_addf(s, "{\n  \"total_kb\": %llu,\n  \"used_kb\": %llu,\n"
	            "  \"program_count\": %zu,\n  \"skipped\": %d,\n  \"programs\": ",
	         (unsigned long long)rep->total_kb,
	         (unsigned long long)rep->used_kb, rep->len, rep->skipped);
	if (shown == 0) { str_add(s, "[]\n}\n"); return; }
	str_add(s, "[\n");
	for (size_t i = 0; i < shown; i++) {
		const Program *p = &rep->programs[i];
		char sharebuf[64];
		share_text(sharebuf, sizeof sharebuf, share_of(rep, p));
		str_add(s, "    {\n      \"name\": ");
		json_write_string(s, p->name);
		str_addf(s, ",\n      \"procs\": %ld,\n      \"pss_kb\": %llu,\n"
		            "      \"share_percent\": %s\n    }%s",
		         p->procs, (unsigned long long)p->pss_kb, sharebuf,
		         i + 1 < shown ? "," : "");
		str_add(s, "\n");
	}
	str_add(s, "  ]\n}\n");
}

/* --- table ---------------------------------------------------------------- */

static void pad_left(Str *s, const char *text, size_t cp_width) {
	str_add(s, text);
	size_t n = cp_count(text);
	if (cp_width > n) str_repeat(s, ' ', (long)(cp_width - n));
}

static void pad_right(Str *s, const char *text, size_t cp_width) {
	size_t n = cp_count(text);
	if (cp_width > n) str_repeat(s, ' ', (long)(cp_width - n));
	str_add(s, text);
}

static const char *level_color(double share) {
	if (share < 10) return "\x1b[32m";
	if (share <= 25) return "\x1b[33m";
	return "\x1b[31m";
}

static void render_table(Str *s, const Report *rep, long top, long width, int pretty) {
	size_t rows = top_count(rep, top);
	size_t name_w = strlen("PROGRAM");
	size_t procs_w = strlen("PROCS");
	size_t mem_w = strlen("MEMORY");
	uint64_t max_pss = 1;
	char membuf[64], numbuf[32];
	for (size_t i = 0; i < rows; i++) {
		const Program *p = &rep->programs[i];
		size_t nw = cp_count(p->name);
		if (nw > NAME_MAX) nw = NAME_MAX;
		if (nw > name_w) name_w = nw;
		snprintf(numbuf, sizeof numbuf, "%ld", p->procs);
		size_t pw = strlen(numbuf);
		if (pw > procs_w) procs_w = pw;
		format_kb(membuf, sizeof membuf, p->pss_kb);
		size_t mw = strlen(membuf);
		if (mw > mem_w) mem_w = mw;
		if (p->pss_kb > max_pss) max_pss = p->pss_kb;
	}
	size_t pct_w = rows == 0 ? strlen("USE%") : 6;
	long fixed = (long)(name_w + procs_w + mem_w + 6 + pct_w + 4);
	long bar_w = rows == 0 ? (long)strlen("SHARE")
	                       : width - fixed;
	if (rows != 0) {
		if (bar_w < BAR_MIN) bar_w = BAR_MIN;
		if (bar_w > BAR_MAX) bar_w = BAR_MAX;
	}

	char usedbuf[64], totalbuf[64];
	format_kb(usedbuf, sizeof usedbuf, rep->used_kb);
	format_kb(totalbuf, sizeof totalbuf, rep->total_kb);
	str_addf(s, "%zu program%s \xC2\xB7 %s used \xC2\xB7 %s total\n",
	         rep->len, rep->len == 1 ? "" : "s", usedbuf, totalbuf);

	str_add(s, " ");
	pad_left(s, "PROGRAM", name_w);
	str_add(s, "  ");
	pad_right(s, "PROCS", procs_w);
	str_add(s, "  ");
	pad_right(s, "MEMORY", mem_w);
	str_add(s, "  ");
	pad_left(s, "SHARE", (size_t)bar_w);
	str_add(s, "  ");
	pad_right(s, "USE%", pct_w);
	str_add(s, " \n");

	for (size_t idx = rows; idx-- > 0;) {
		const Program *p = &rep->programs[idx];
		double share = share_of(rep, p);
		long filled = 0;
		if (max_pss != 0 && bar_w != 0) {
			filled = lround((double)p->pss_kb / (double)max_pss * (double)bar_w);
			if (p->pss_kb > 0 && filled < 1) filled = 1;
		}
		char *disp = cp_truncate(p->name, name_w);
		format_kb(membuf, sizeof membuf, p->pss_kb);
		snprintf(numbuf, sizeof numbuf, "%ld", p->procs);
		char pctbuf[64];
		snprintf(pctbuf, sizeof pctbuf, "%.1f%%", share);

		str_add(s, " ");
		pad_left(s, disp, name_w);
		free(disp);
		str_add(s, "  ");
		pad_right(s, numbuf, procs_w);
		str_add(s, "  ");
		pad_right(s, membuf, mem_w);
		str_add(s, "  ");
		if (pretty) str_add(s, level_color(share));
		str_repeat(s, '#', filled);
		str_repeat(s, ' ', bar_w - filled);
		if (pretty) str_add(s, "\x1b[0m");
		str_add(s, "  ");
		if (pretty) str_add(s, level_color(share));
		pad_right(s, pctbuf, pct_w);
		if (pretty) str_add(s, "\x1b[0m");
		str_add(s, " \n");
	}
}

/* --- terminal ------------------------------------------------------------- */

static int stdout_is_terminal(void) { return isatty(STDOUT_FILENO) == 1; }

static long stdout_width(void) {
	struct winsize ws;
	if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) != 0 || ws.ws_col == 0) return 0;
	return ws.ws_col;
}

/* --- args / main ---------------------------------------------------------- */

static const char usage_text[] =
	"usage: psmem_c [-n N] [-p NAME] [--json]\n"
	"\n"
	"  -n N        show the top N programs (default 50, 0 = all)\n"
	"  -p NAME     only programs whose name contains NAME (case-insensitive)\n"
	"  --json      print JSON instead of a table\n"
	"  --version   print the version and exit\n"
	"  -h, --help  print this help and exit\n";

typedef struct {
	long top;
	const char *needle;
	int json;
} Flags;

static int parse_args(int argc, char **argv, Flags *flags, const char **bad_msg,
                      int *action) {
	/* action: 0 run, 1 help, 2 version, -1 bad */
	flags->top = DEFAULT_TOP;
	flags->needle = NULL;
	flags->json = 0;
	for (int i = 1; i < argc; i++) {
		const char *a = argv[i];
		if (strcmp(a, "-h") == 0 || strcmp(a, "--help") == 0) {
			*action = 1; return 0;
		} else if (strcmp(a, "--version") == 0) {
			*action = 2; return 0;
		} else if (strcmp(a, "--json") == 0) {
			flags->json = 1;
		} else if (strncmp(a, "-n", 2) == 0) {
			const char *value;
			char valuebuf[64];
			if (a[2]) {
				value = a + 2;
			} else {
				if (++i >= argc) { *bad_msg = "option -n requires a value"; *action = -1; return -1; }
				value = argv[i];
			}
			snprintf(valuebuf, sizeof valuebuf, "%s", value);
			char *end = NULL;
			errno = 0;
			long n = strtol(value, &end, 10);
			if (errno || end == value || *end != '\0') {
				static char msg[128];
				snprintf(msg, sizeof msg, "invalid value for -n: '%s'", valuebuf);
				*bad_msg = msg; *action = -1; return -1;
			}
			flags->top = n <= 0 ? 0 : n;
		} else if (strncmp(a, "-p", 2) == 0) {
			const char *value = a[2] ? a + 2 : NULL;
			if (!value) {
				if (++i >= argc) { *bad_msg = "option -p requires a value"; *action = -1; return -1; }
				value = argv[i];
			}
			flags->needle = value;
		} else {
			static char msg[256];
			snprintf(msg, sizeof msg, "unexpected argument '%s'", a);
			*bad_msg = msg; *action = -1; return -1;
		}
	}
	*action = 0;
	return 0;
}

int main(int argc, char **argv) {
	signal(SIGPIPE, SIG_IGN);

	Flags flags;
	const char *bad = NULL;
	int action = 0;
	if (parse_args(argc, argv, &flags, &bad, &action) != 0) {
		fprintf(stderr, "psmem_c: %s\nrun 'psmem_c --help' for usage\n", bad);
		return 1;
	}
	if (action == 1) { fputs(usage_text, stdout); return 0; }
	if (action == 2) { printf("psmem_c %s\n", VERSION); return 0; }

	Report rep = {0};
	const char *err = scan(PROC_ROOT, &rep);
	if (err) {
		fprintf(stderr, "psmem_c: %s\n", err);
		return 1;
	}
	if (flags.needle && flags.needle[0]) filter_report(&rep, flags.needle);

	Str out = {0};
	if (flags.json) {
		render_json(&out, &rep, flags.top);
	} else {
		const char *no_color = getenv("NO_COLOR");
		int pretty = stdout_is_terminal() && !(no_color && no_color[0]);
		long width = stdout_width();
		if (width == 0) width = FALLBACK_WIDTH;
		render_table(&out, &rep, flags.top, width, pretty);
		if (rep.skipped > 0 && geteuid() != 0) {
			str_addf(&out, "note: skipped %d process(es) that vanished or were unreadable; run as root for full results\n",
			         rep.skipped);
		}
	}

	int rc = 0;
	if (out.len > 0 && fwrite(out.buf, 1, out.len, stdout) != out.len) {
		if (errno != EPIPE) {
			fprintf(stderr, "psmem_c: %s\n", strerror(errno));
			rc = 1;
		}
	}
	if (fflush(stdout) != 0 && errno != EPIPE && rc == 0) {
		fprintf(stderr, "psmem_c: %s\n", strerror(errno));
		rc = 1;
	}
	return rc;
}
