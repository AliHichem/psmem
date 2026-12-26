#!/bin/sh
# Installs or removes the psmem launcher and its implementations (go, rust, zig, nim, blood).
set -eu

IMPLS="go rust zig nim blood"
PREFIX=${PREFIX:-$HOME/.local}
bindir=$PREFIX/bin
config_file=${XDG_CONFIG_HOME:-$HOME/.config}/psmem/impl
repo=$(dirname -- "$(readlink -f -- "$0")")

usage() {
	cat <<'EOF'
usage: install.sh [install|uninstall] [go|rust|zig|nim|blood|all ...]

Installs into $PREFIX/bin (default ~/.local/bin). The default implementation
is stored in ${XDG_CONFIG_HOME:-~/.config}/psmem/impl.
Without arguments, asks interactively (requires a terminal).
EOF
}

die() {
	printf 'install.sh: %s\n' "$*" >&2
	exit 1
}

# choose PROMPT OPTION...: prints the chosen option on stdout; menu goes to stderr.
choose() {
	prompt=$1
	shift
	i=1
	for opt in "$@"; do
		printf '  %d) %s\n' "$i" "$opt" >&2
		i=$((i + 1))
	done
	while :; do
		printf '%s [1-%d]: ' "$prompt" "$#" >&2
		IFS= read -r ans || die "no input"
		case $ans in
		'' | *[!0-9]*) continue ;;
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
	for i in $sel; do
		case $i in
		go) tool=go ;;
		rust) tool=cargo ;;
		zig) tool=zig ;;
		nim) tool=nim ;;
		blood) tool=blood ;;
		esac
		command -v "$tool" >/dev/null 2>&1 || missing="$missing
  $tool (needed for $i)"
	done
	if [ -n "$missing" ]; then
		die "missing build tools; install them and retry:$missing"
	fi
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
	printf 'installed psmem_%s\n' "$1"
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
	printf 'default implementation: %s\n' "$chosen"
}

do_install() {
	preflight
	mkdir -p -- "$bindir"
	for i in $sel; do
		build "$i"
	done
	install -m 755 "$repo/psmem" "$bindir/psmem"
	printf 'installed launcher %s/psmem\n' "$bindir"
	pick_default
	case ":$PATH:" in
	*":$bindir:"*) ;;
	*) printf 'note: %s is not on PATH\n' "$bindir" ;;
	esac
}

do_uninstall() {
	for i in $sel; do
		rm -f -- "$bindir/psmem_$i"
		printf 'removed psmem_%s\n' "$i"
	done
	if [ -z "$(installed_impls)" ]; then
		rm -f -- "$bindir/psmem" "$config_file"
		rmdir -- "${config_file%/*}" 2>/dev/null || true
		printf 'removed launcher and config\n'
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
