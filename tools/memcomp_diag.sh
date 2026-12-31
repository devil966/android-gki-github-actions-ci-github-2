#!/bin/sh
set -eu

BASE=/sys/kernel/mm/memcomp
SDDC="$BASE/sddc"

die() {
	echo "ERROR: $*" >&2
	exit 1
}

need_root() {
	[ "$(id -u)" = 0 ] || die "run as root"
	[ -d "$BASE" ] || die "$BASE is missing; memcomp is not active"
}

show_status() {
	need_root
	for file in compressor exec_mode async_enabled sddc \
		proactive_enabled proactive_owner proactive_state \
		proactive_target_pid proactive_stats; do
		if [ -r "$BASE/$file" ]; then
			echo "== $file =="
			cat "$BASE/$file"
		fi
	done
}

sample_sddc() {
	seconds="${1:-10}"
	case "$seconds" in
	''|*[!0-9]*) die "seconds must be a positive integer" ;;
	esac
	[ "$seconds" -gt 0 ] || die "seconds must be a positive integer"
	need_root
	[ -r "$SDDC" ] || die "$SDDC is missing"

	before="/data/local/tmp/memcomp-sddc-before.$$"
	after="/data/local/tmp/memcomp-sddc-after.$$"
	trap 'rm -f "$before" "$after"' EXIT HUP INT TERM
	cat "$SDDC" > "$before"
	sleep "$seconds"
	cat "$SDDC" > "$after"
	echo "== sddc deltas (${seconds}s) =="
	awk '
		NR == FNR { old[$1] = $2; next }
		{ printf "%-24s %16.0f\n", $1, $2 - old[$1] }
	' "$before" "$after"
}

require_proactive() {
	[ -e "$BASE/proactive_enabled" ] \
		|| die "proactive controller is not built into this kernel"
}

proactive_on_auto() {
	need_root
	require_proactive
	printf 'kernel\n' > "$BASE/proactive_owner"
	printf '0\n' > "$BASE/proactive_target_pid"
	printf '1\n' > "$BASE/proactive_enabled"
	echo "proactive auto mode enabled"
}

proactive_on_pid() {
	pid="${1:-}"
	case "$pid" in
	''|*[!0-9]*) die "usage: proactive-on-pid PID" ;;
	esac
	[ "$pid" -gt 0 ] || die "PID must be positive"
	need_root
	require_proactive
	printf 'kernel\n' > "$BASE/proactive_owner"
	printf '%s\n' "$pid" > "$BASE/proactive_target_pid"
	printf '1\n' > "$BASE/proactive_enabled"
	echo "proactive explicit target enabled: pid=$pid"
}

proactive_kick() {
	need_root
	require_proactive
	printf '1\n' > "$BASE/proactive_kick"
	echo "proactive kick requested"
}

proactive_off() {
	need_root
	require_proactive
	printf '0\n' > "$BASE/proactive_enabled"
	printf '0\n' > "$BASE/proactive_target_pid"
	printf 'none\n' > "$BASE/proactive_owner"
	echo "proactive controller disabled"
}

case "${1:-status}" in
status)
	show_status
	;;
sddc-sample)
	sample_sddc "${2:-10}"
	;;
sample)
	show_status
	echo
	sample_sddc "${2:-10}"
	;;
proactive-on-auto)
	proactive_on_auto
	;;
proactive-on-pid)
	proactive_on_pid "${2:-}"
	;;
proactive-kick)
	proactive_kick
	;;
proactive-off)
	proactive_off
	;;
*)
	echo "usage: $0 {status|sddc-sample [seconds]|sample [seconds]|proactive-on-auto|proactive-on-pid PID|proactive-kick|proactive-off}" >&2
	exit 2
	;;
esac
