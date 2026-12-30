#!/bin/sh
# Installs or removes the psmem launcher and its implementations (go, rust, zig, nim, blood, c, odin, d, mojo, asm, cpp, fortran, ada).
set -eu

IMPLS="go rust zig nim blood c odin d mojo asm cpp fortran ada"
PREFIX=${PREFIX:-$HOME/.local}
bindir=$PREFIX/bin
config_file=${XDG_CONFIG_HOME:-$HOME/.config}/psmem/impl
repo=$(dirname -- "$(readlink -f -- "$0")")

# Colour only when stderr is a terminal (choose() prints its menu there while
# stdout is captured); NO_COLOR disables it, as in the implementations.
if [ -z "${NO_COLOR+x}" ] && [ -t 2 ] && [ "${TERM:-dumb}" != dumb ]; then
	esc=$(printf '\033')
	c_bold="$esc[1m"
	c_dim="$esc[2m"
	c_green="$esc[32m"
	c_yellow="$esc[33m"
	c_red="$esc[31m"
	c_reset="$esc[0m"
else
	c_bold=
	c_dim=
	c_green=
	c_yellow=
	c_red=
	c_reset=
fi

usage() {
	cat <<'EOF'
usage: install.sh [install|uninstall] [go|rust|zig|nim|blood|c|odin|d|mojo|asm|cpp|fortran|ada|all ...]

Installs into $PREFIX/bin (default ~/.local/bin). The default implementation
is stored in ${XDG_CONFIG_HOME:-~/.config}/psmem/impl.
Without arguments, asks interactively (requires a terminal).
EOF
}

die() {
	printf '%sinstall.sh:%s %s\n' "$c_red" "$c_reset" "$*" >&2
	exit 1
}

ok() {
	printf '%s✓%s %s\n' "$c_green" "$c_reset" "$*"
}

warn() {
	printf '%s!%s %s\n' "$c_yellow" "$c_reset" "$*"
}

# Shown only on a terminal, so piped or CI runs stay plain.
header() {
	if [ -t 0 ] || [ -t 1 ] || [ -t 2 ]; then
		printf '%spsmem installer%s\n' "$c_bold" "$c_reset"
		printf '%s  bin:    %s\n  prefix: %s%s\n' "$c_dim" "$bindir" "$PREFIX" "$c_reset"
	fi
}

tool_for() {
	case $1 in
	go) printf 'go\n' ;;
	rust) printf 'cargo\n' ;;
	zig) printf 'zig\n' ;;
	nim) printf 'nim\n' ;;
	blood) printf 'blood\n' ;;
	c) printf 'cc\n' ;;
	odin) printf 'odin\n' ;;
	d) printf 'ldc2\n' ;;
	mojo) printf 'mojo\n' ;;
	asm) printf 'cc\n' ;;
	cpp) printf 'c++\n' ;;
	fortran) printf 'gfortran\n' ;;
	ada) printf 'gnatmake\n' ;;
	esac
}

# Extra annotation for a menu option; empty for non-implementation options.
menu_note() {
	case $1 in
	go | rust | zig | nim | blood | c | odin | d | mojo | asm | cpp | fortran | ada)
		tool=$(tool_for "$1")
		if command -v "$tool" >/dev/null 2>&1; then
			avail="$tool ok"
		else
			avail="$tool missing"
		fi
		if [ -x "$bindir/psmem_$1" ]; then
			inst=installed
		else
			inst='not installed'
		fi
		printf '%s, %s' "$avail" "$inst"
		;;
	esac
}

# --- Interactive prompts -------------------------------------------------
# Raw mode (arrow keys, redraw in place) when stdin/stderr are TTYs and
# stty/dd/od exist; otherwise numbered prompts. Menus go to stderr because
# callers capture the result from stdout via $(...).

menu_raw_ok() {
	[ -t 0 ] && [ -t 2 ] && [ "${TERM:-dumb}" != dumb ] &&
		command -v stty >/dev/null 2>&1 && command -v dd >/dev/null 2>&1 &&
		command -v od >/dev/null 2>&1 && command -v mktemp >/dev/null 2>&1
}

tty_leave() {
	trap - INT TERM 2>/dev/null || true
	if [ -n "${m_saved:-}" ]; then
		stty "$m_saved" 2>/dev/null
	fi
	if [ -n "${m_keyfile:-}" ]; then
		rm -f -- "$m_keyfile"
	fi
	m_saved=
	m_keyfile=
}

tty_abort() {
	tty_leave
	printf '\n' >&2
	exit 130
}

tty_enter() {
	m_saved=$(stty -g 2>/dev/null) || return 1
	m_keyfile=$(mktemp) || {
		stty "$m_saved" 2>/dev/null
		return 1
	}
	stty -echo -icanon min 1 time 0 2>/dev/null || {
		tty_leave
		return 1
	}
	trap tty_abort INT TERM
}

# One byte from the terminal -> m_byte (decimal), or failure at EOF.
read_byte() {
	dd bs=1 count=1 of="$m_keyfile" 2>/dev/null || true
	[ -s "$m_keyfile" ] || return 1
	m_byte=$(od -An -tu1 "$m_keyfile" | tr -d ' ')
	return 0
}

# Sets m_key: up|down|enter|space|allkey|digit|abort|eof|ignore, m_digit if digit.
read_key() {
	m_key=ignore
	m_digit=
	read_byte || {
		m_key=eof
		return 0
	}
	case $m_byte in
	27)
		read_byte || return 0
		case $m_byte in
		91 | 79)
			read_byte || return 0
			case $m_byte in
			65) m_key=up ;;
			66) m_key=down ;;
			esac
			;;
		esac
		;;
	13 | 10) m_key=enter ;;
	32) m_key=space ;;
	3 | 4 | 113) m_key=abort ;;
	106) m_key=down ;;
	107) m_key=up ;;
	97) m_key=allkey ;;
	*)
		if [ "$m_byte" -ge 49 ] && [ "$m_byte" -le 57 ]; then
			m_key=digit
			m_digit=$((m_byte - 48))
		fi
		;;
	esac
}

# Redraws the menu in place on stderr. Cursor rests at the end of the hint line.
draw_menu() {
	if [ -n "${m_drawn:-}" ]; then
		printf '\033[%dA' "$(($# + 1))" >&2
	fi
	printf '\r\033[K%s%s%s\n' "$c_bold" "$m_prompt" "$c_reset" >&2
	i=1
	for opt in "$@"; do
		printf '\r\033[K' >&2
		if [ "$i" -eq "$m_cur" ]; then
			printf '%s  ❯ ' "$c_bold" >&2
		else
			printf '    ' >&2
		fi
		if [ "$m_mode" = many ]; then
			if [ "$opt" = all ]; then
				# [all] is checked when every real option is selected.
				nsel=0
				for s in $m_sel; do
					nsel=$((nsel + 1))
				done
				if [ "$nsel" -eq $(($# - 1)) ]; then
					printf '%s[x]%s ' "$c_green" "$c_reset" >&2
				else
					printf '[ ] ' >&2
				fi
			else
				case " $m_sel " in
				*" $opt "*) printf '%s[x]%s ' "$c_green" "$c_reset" >&2 ;;
				*) printf '[ ] ' >&2 ;;
				esac
			fi
		fi
		printf '%-12s' "$opt" >&2
		note=$(menu_note "$opt")
		if [ -n "$note" ]; then
			printf '  %s%s%s' "$c_dim" "$note" "$c_reset" >&2
		fi
		if [ "$i" -eq "$m_cur" ]; then
			printf '%s' "$c_reset" >&2
		fi
		printf '\n' >&2
		i=$((i + 1))
	done
	printf '\r\033[K' >&2
	if [ "$m_mode" = many ]; then
		hint='space toggle · [all] toggles all · enter confirm · q quits'
	else
		hint='↑↓/jk move · enter select · digit picks · q quits'
	fi
	if [ -n "${m_hint_bad:-}" ]; then
		printf '%s%s (nothing selected)%s' "$c_red" "$hint" "$c_reset" >&2
	else
		printf '%s%s%s' "$c_dim" "$hint" "$c_reset" >&2
	fi
	m_drawn=1
}

nth_opt() {
	i=1
	for opt in "$@"; do
		if [ "$i" -eq "$m_cur" ]; then
			printf '%s\n' "$opt"
			return 0
		fi
		i=$((i + 1))
	done
}

toggle_opt() {
	if [ "$1" = all ]; then
		# Toggle every real option (m_opts minus the all row itself).
		total=0
		for o in $m_opts; do
			if [ "$o" != all ]; then
				total=$((total + 1))
			fi
		done
		nsel=0
		for s in $m_sel; do
			nsel=$((nsel + 1))
		done
		m_sel=
		if [ "$nsel" -ne "$total" ]; then
			for o in $m_opts; do
				if [ "$o" != all ]; then
					m_sel="$m_sel $o"
				fi
			done
		fi
		return 0
	fi
	case " $m_sel " in
	*" $1 "*)
		newsel=
		for s in $m_sel; do
			if [ "$s" != "$1" ]; then
				newsel="$newsel $s"
			fi
		done
		m_sel=$newsel
		;;
	*) m_sel="$m_sel $1" ;;
	esac
}

# choose_raw MODE PROMPT OPTION...: MODE is one (single select) or many
# (checkboxes; result is the selected options, space-separated, one line).
choose_raw() {
	m_mode=$1
	shift
	m_prompt=$1
	shift
	m_cur=1
	m_opts=$*
	m_sel=
	m_hint_bad=
	m_drawn=
	tty_enter || return 1
	result=
	while :; do
		draw_menu "$@"
		read_key
		case $m_key in
		eof)
			tty_leave
			printf '\n' >&2
			die "no input"
			;;
		abort)
			tty_leave
			printf '\n' >&2
			exit 130
			;;
		up)
			m_hint_bad=
			if [ "$m_cur" -gt 1 ]; then
				m_cur=$((m_cur - 1))
			else
				m_cur=$#
			fi
			;;
		down)
			m_hint_bad=
			if [ "$m_cur" -lt "$#" ]; then
				m_cur=$((m_cur + 1))
			else
				m_cur=1
			fi
			;;
		digit)
			if [ "$m_digit" -ge 1 ] && [ "$m_digit" -le "$#" ]; then
				m_cur=$m_digit
				m_hint_bad=
				if [ "$m_mode" = one ]; then
					result=$(nth_opt "$@")
					break
				fi
				toggle_opt "$(nth_opt "$@")"
			fi
			;;
		space)
			if [ "$m_mode" = many ]; then
				m_hint_bad=
				toggle_opt "$(nth_opt "$@")"
			fi
			;;
		allkey)
			if [ "$m_mode" = many ]; then
				m_hint_bad=
				toggle_opt all
			fi
			;;
		enter)
			if [ "$m_mode" = one ]; then
				result=$(nth_opt "$@")
				break
			fi
			if [ "$(nth_opt "$@")" = all ]; then
				# Enter on the [all] row confirms everything at once.
				for opt in "$@"; do
					if [ "$opt" != all ]; then
						result="$result $opt"
					fi
				done
				break
			fi
			if [ -z "$m_sel" ]; then
				m_hint_bad=1
			else
				for opt in "$@"; do
					case " $m_sel " in
					*" $opt "*) result="$result $opt" ;;
					esac
				done
				break
			fi
			;;
		esac
	done
	draw_menu "$@"
	tty_leave
	printf '\n' >&2
	printf '%s\n' "$result"
}

# choose_numbered PROMPT OPTION...: prints the chosen option on stdout; menu goes to stderr.
choose_numbered() {
	prompt=$1
	shift
	i=1
	for opt in "$@"; do
		note=$(menu_note "$opt")
		printf '  %2d) %-12s' "$i" "$opt" >&2
		if [ -n "$note" ]; then
			printf ' %s%s%s' "$c_dim" "$note" "$c_reset" >&2
		fi
		printf '\n' >&2
		i=$((i + 1))
	done
	while :; do
		printf '%s%s%s [%s1-%d%s]: ' "$c_bold" "$prompt" "$c_reset" "$c_dim" "$#" "$c_reset" >&2
		IFS= read -r ans || die "no input"
		case $ans in
		'' | *[!0-9]*)
			printf '%senter a number 1-%d%s\n' "$c_dim" "$#" "$c_reset" >&2
			continue
			;;
		esac
		i=1
		for opt in "$@"; do
			if [ "$i" -eq "$ans" ]; then
				printf '%s\n' "$opt"
				return 0
			fi
			i=$((i + 1))
		done
	done
}

# choose PROMPT OPTION...: arrow-key menu on a TTY, numbered prompt otherwise.
choose() {
	if menu_raw_ok; then
		choose_raw one "$@" && return 0
	fi
	choose_numbered "$@"
}

# choose_impls: prints the chosen implementation(s), space-separated.
# Arrow-key mode is a checkbox list with the [all] row first; numbered
# fallback keeps the single-choice menu, also with 'all' first.
choose_impls() {
	if menu_raw_ok; then
		# shellcheck disable=SC2086 # word splitting of $IMPLS is intended
		choose_raw many Implementation all $IMPLS && return 0
	fi
	pick=$(choose_numbered Implementation all $IMPLS)
	if [ "$pick" = all ]; then
		printf '%s\n' "$IMPLS"
	else
		printf '%s\n' "$pick"
	fi
}

installed_impls() {
	for i in $IMPLS; do
		if [ -x "$bindir/psmem_$i" ]; then
			printf '%s\n' "$i"
		fi
	done
}

# preflight: checks the build tool of every selected implementation before any build starts.
preflight() {
	for i in $sel; do
		if [ "$i" = asm ] && [ "$(uname -m)" != x86_64 ]; then
			die "psmem_asm is x86-64 only; this host is $(uname -m)"
		fi
	done
	missing=
	found=
	for i in $sel; do
		tool=$(tool_for "$i")
		if command -v "$tool" >/dev/null 2>&1; then
			found="$found $tool"
		else
			missing="$missing
  $tool (needed for $i) ✗"
		fi
	done
	if [ -n "$missing" ]; then
		die "missing build tools; install them and retry:$missing"
	fi
	ok "build tools found:$found"
}

build() {
	case $1 in
	go)
		go build -C "$repo/implementations/go" -trimpath -o "$bindir/psmem_go" .
		;;
	rust)
		cargo build --release --locked --manifest-path "$repo/implementations/rust/Cargo.toml"
		install -m 755 "$repo/implementations/rust/target/release/psmem_rust" "$bindir/psmem_rust"
		;;
	zig)
		(cd "$repo/implementations/zig" && zig build -Doptimize=ReleaseSafe --prefix "$PREFIX")
		;;
	nim)
		nim c -d:release --threads:on --hints:off --nimcache:"$repo/implementations/nim/build/nimcache" --out:"$bindir/psmem_nim" "$repo/implementations/nim/src/main.nim" >/dev/null
		;;
	blood)
		(cd "$repo/implementations/blood" && blood build --release --opt 3 -o "$bindir/psmem_blood")
		;;
	c)
		cc -O2 -std=c11 -pthread -o "$bindir/psmem_c" "$repo/implementations/c/src/main.c" "$repo/implementations/c/src/parse.c" "$repo/implementations/c/src/format.c" -lm
		;;
	odin)
		(cd "$repo/implementations/odin" && odin build . -out:"$bindir/psmem_odin" -o:speed)
		;;
	cpp)
		c++ -O2 -std=c++17 -Wall -Wextra -pthread -o "$bindir/psmem_cpp" "$repo/implementations/cpp/src/main.cpp" "$repo/implementations/cpp/src/parse.cpp" "$repo/implementations/cpp/src/format.cpp"
		;;
	asm)
		(cd "$repo/implementations/asm/src" && cc -O2 -pthread -o "$bindir/psmem_asm" ./*.s -lm)
		;;
	ada)
		(
			tmp=$(mktemp -d) || exit 1
			trap 'rm -rf -- "$tmp"' 0
			cd "$repo/implementations/ada" && gnatmake -O2 -gnat2022 -gnatwa -gnatyg -aIsrc -D "$tmp" -o "$bindir/psmem_ada" main.adb
		)
		;;
	fortran)
		(
			src="$repo/implementations/fortran/src"
			tmp=$(mktemp -d) || exit 1
			trap 'rm -rf -- "$tmp"' 0
			gfortran -O2 -std=f2008 -Wall -Wextra -pthread -J "$tmp" -o "$bindir/psmem_fortran" "$src/psmem_libc.f90" "$src/psmem_parse.f90" "$src/psmem_format.f90" "$src/psmem_report.f90" "$src/psmem_scan.f90" "$src/psmem_render.f90" "$src/psmem_args.f90" "$src/psmem.f90"
		)
		;;
	d)
		mkdir -p "$repo/implementations/d/build"
		ldc2 -O -of="$repo/implementations/d/build/psmem_d" "$repo/implementations/d/main.d"
		install -m 755 "$repo/implementations/d/build/psmem_d" "$bindir/psmem_d"
		;;
	mojo)
		(cd "$repo/implementations/mojo" && mojo build main.mojo -o "$bindir/psmem_mojo")
		;;
	esac
}

# Build output goes to a log shown only on failure, so a successful run
# stays one line per implementation.
build_one() {
	printf '  building psmem_%s (%s) ...\n' "$1" "$(tool_for "$1")"
	if build "$1" >"$build_log" 2>&1; then
		ok "installed psmem_$1"
		return 0
	fi
	cat "$build_log" >&2
	die "failed to build psmem_$1 (build output above)"
}

# Keeps the configured default when it is installed; otherwise picks one and writes the config.
pick_default() {
	installed=$(installed_impls)
	current=
	if [ -r "$config_file" ]; then
		IFS= read -r current <"$config_file" || true
	fi
	chosen=
	for i in $installed; do
		if [ "$i" = "$current" ]; then
			chosen=$current
		fi
	done
	if [ -z "$chosen" ]; then
		set -- $installed
		if [ $# -gt 1 ] && [ -t 0 ]; then
			chosen=$(choose "Default implementation" "$@")
		else
			chosen=$1
		fi
	fi
	mkdir -p -- "${config_file%/*}"
	printf '%s\n' "$chosen" >"$config_file"
	ok "default implementation: $chosen"
}

do_install() {
	preflight
	mkdir -p -- "$bindir"
	build_log=$(mktemp)
	trap 'rm -f -- "$build_log"' 0
	for i in $sel; do
		build_one "$i"
	done
	install -m 755 "$repo/psmem" "$bindir/psmem"
	ok "installed launcher $bindir/psmem"
	pick_default
	case ":$PATH:" in
	*":$bindir:"*)
		ok "ready: run 'psmem' (options: psmem --help)"
		;;
	*) warn "$bindir is not on PATH; add it to your shell profile, then run 'psmem'" ;;
	esac
}

do_uninstall() {
	for i in $sel; do
		rm -f -- "$bindir/psmem_$i"
		ok "removed psmem_$i"
	done
	if [ -z "$(installed_impls)" ]; then
		rm -f -- "$bindir/psmem" "$config_file"
		rmdir -- "${config_file%/*}" 2>/dev/null || true
		ok 'removed launcher and config'
		return 0
	fi
	pick_default
}

action=
sel=
for a in "$@"; do
	case $a in
	install | uninstall) action=$a ;;
	go | rust | zig | nim | blood | c | odin | d | mojo | asm | cpp | fortran | ada) sel="$sel $a" ;;
	all) sel="$sel $IMPLS" ;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		usage >&2
		die "unknown argument: $a"
		;;
	esac
done

header

if [ -z "$action" ]; then
	[ -t 0 ] || die "no action given; use install or uninstall"
	action=$(choose "Action" install uninstall)
fi

if [ -z "$sel" ]; then
	[ -t 0 ] || die "no implementation given; use go, rust, zig, nim, blood, c, odin, d, mojo, asm, cpp, fortran, ada or all"
	sel=$(choose_impls)
fi

# Normalize to IMPLS order without duplicates.
normalized=
for i in $IMPLS; do
	case " $sel " in
	*" $i "*) normalized="$normalized $i" ;;
	esac
done
sel=$normalized

case $action in
install) do_install ;;
uninstall) do_uninstall ;;
esac
