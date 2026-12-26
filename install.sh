#!/bin/sh
# Installs or removes the psmem launcher and its implementations (go, rust, zig, nim, blood).
set -eu

IMPLS="go rust zig nim blood"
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
usage: install.sh [install|uninstall] [go|rust|zig|nim|blood|all ...]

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
	esac
}

# Extra annotation for a menu option; empty for non-implementation options.
menu_note() {
	case $1 in
	go | rust | zig | nim | blood)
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

# choose PROMPT OPTION...: prints the chosen option on stdout; menu goes to stderr.
choose() {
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

installed_impls() {
	for i in $IMPLS; do
		if [ -x "$bindir/psmem_$i" ]; then
			printf '%s\n' "$i"
		fi
	done
}

# preflight: checks the build tool of every selected implementation before any build starts.
preflight() {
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
		nim c -d:release --hints:off --nimcache:"$repo/implementations/nim/build/nimcache" --out:"$bindir/psmem_nim" "$repo/implementations/nim/src/main.nim" >/dev/null
		;;
	blood)
		(cd "$repo/implementations/blood" && blood build -o "$bindir/psmem_blood")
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
	go | rust | zig | nim | blood) sel="$sel $a" ;;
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
	[ -t 0 ] || die "no implementation given; use go, rust, zig, nim, blood or all"
	pick=$(choose "Implementation" go rust zig nim blood all)
	if [ "$pick" = all ]; then
		sel=$IMPLS
	else
		sel=$pick
	fi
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
