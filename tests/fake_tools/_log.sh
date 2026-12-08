# Sourced by the fake tools: record "<tool> <first argument>" for tests/check_storedir.sh.
[[ -n "${FORM_FAKE_CALLS:-}" ]] && echo "$(basename "$0") ${1:-}" >> "$FORM_FAKE_CALLS"
# Pull the value after a flag out of "$@": arg --output-prefix "$@"
arg() { local want="$1"; shift; while (($#)); do [[ "$1" == "$want" ]] && { echo "$2"; return; }; shift; done; }
