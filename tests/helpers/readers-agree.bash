# shellcheck shell=bash
# shellcheck disable=SC2154  # $PROJ, $STATEDIR are set by tests/loop-check.bats
# CCW-298: do the readers of config/thresholds.json agree on wip-limit?
# Loaded by tests/loop-check.bats (`load helpers/readers-agree`); it uses that
# file's own `issues`, `hook_json` and `bridge` helpers, $PROJ and $STATEDIR.
#
# The loop check and stop.sh do not print the limit, so it is read through
# three probes: n in-progress items plus one ready item (o/a#9). The ready
# item is listed only when the limit is above n. Triples (P1, P2, P3):
# limit 2 gives (yes, no, no); limit 3 gives (yes, yes, no).

# ra_probe <n>: n in-progress items plus one ready item.
ra_probe() {
  local args=() i
  for i in $(seq 1 "$1"); do args+=("$i:Busy $i:status:in-progress"); done
  args+=("9:Ready one:status:ready")
  issues o/a "${args[@]}"
}

# ra_observe <reader> <plugin-dir>: the refs the reader lists, one per line.
# A fresh state dir and session id each time (a stored state suppresses a
# second block on an unchanged signature).
ra_observe() {
  rm -rf "$STATEDIR"
  case "$1" in
    cli) (cd "$PROJ" && "$2/bin/alfred-loop-check" 2>/dev/null) | jq -r '.items[]? | "\(.repo)#\(.number)"' ;;
    hook) hook_json false "ra-$RANDOM" | (cd "$PROJ" && "$2/bin/alfred-loop-check" --hook 2>/dev/null) | jq -r 'select(.decision == "block") | .reason' ;;
    stop) bridge up; hook_json false "ra-$RANDOM" | (cd "$PROJ" && "$2/hooks/stop.sh" 2>/dev/null) | jq -r 'select(.decision == "block") | .reason' ;;
  esac
}

# ra_judge <n> <text>: positive control first (the n in-progress refs are
# present, so the check blocked), then prints yes or no for the ready item.
# Returns 1 when the control fails (a silent run is not "ready not listed").
ra_judge() {
  local n=$1 txt=$2 i
  for i in $(seq 1 "$n"); do
    [[ "$txt" == *"o/a#$i"* ]] || return 1
  done
  if [[ "$txt" == *"o/a#9"* ]]; then echo yes; else echo no; fi
}

# ra_triple <reader> <plugin-dir>: prints the triple (P1,P2,P3) of one reader.
# Returns 1 when a positive control fails.
ra_triple() {
  local n got="" v txt
  for n in 1 2 3; do
    ra_probe "$n"
    txt=$(ra_observe "$1" "$2")
    v=$(ra_judge "$n" "$txt") || return 1
    got="${got:+$got,}$v"
  done
  printf '%s\n' "$got"
}

# readers_agree <plugin-dir> <expected>: four observations on the plugin copy
# and the current $PROJ checkout. Returns 0 only when all four match.
readers_agree() {
  local plug=$1 want=$2 exp reader got
  case "$want" in
    2) exp="yes,no,no" ;;
    3) exp="yes,yes,no" ;;
    4) exp="yes,yes,yes" ;;
    *) exp="no,no,no" ;;
  esac
  [ "$(cd "$PROJ" && "$plug/bin/alfred-config" get wip-limit 2>/dev/null)" = "$want" ] || return 1
  for reader in cli hook stop; do
    got=$(ra_triple "$reader" "$plug") || return 1
    [ "$got" = "$exp" ] || return 1
  done
  return 0
}
