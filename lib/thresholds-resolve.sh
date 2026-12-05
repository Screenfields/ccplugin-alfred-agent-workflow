# shellcheck shell=bash
# Shared per-agent threshold resolver (CCW-298). Sourced by bin/alfred-config,
# bin/alfred-loop-check and hooks/stop.sh, so every reader of
# config/thresholds.json resolves a value the same way. Defines functions and
# the THR_PROG variable; sets nothing else, never exits, and holds no shell
# option, so it is safe under alfred-config's `set -u` and in the hook-mode
# scripts that must fail open.
#
# The file may carry an optional key `overrides`, keyed by agent_id:
#   {"overrides": {"<agent_id>": {"<threshold-name>": <value>}}}
# An override applies when the agent matches exactly. It replaces the global
# value (no merge). A key that fails a rule is malformed: the global value is
# used and one `<prefix>: ...` line goes to stderr. The rules are in README
# ("Thresholds"). `overrides` itself is never a threshold name.
#
#   thr_effective <file> <agent_id> <prefix>
#       stdout: the effective JSON object, without `overrides`. stderr: one
#       line per bad key or structural fault. Return 0 when it printed an
#       object; return 1 and print nothing when the file is not a JSON object.
#   thr_get <file> <agent_id> <name> <prefix>
#       stdout: one value (strings raw, others compact JSON). stderr: lines for
#       structural faults and for the requested key only. Return 1 and print
#       nothing for an unknown name (`overrides` is unknown) or an unusable file.
#
# Each call is one jq call.

# The jq program. Input: the thresholds file. Args: $a agent id, $p prefix,
# $n name, $m mode (eff or get). Output lines: "E:<text>" per stderr line,
# then "X" (unusable), "U" (unknown name) or "V<value>" last.
# shellcheck disable=SC2016  # a jq program, the $ are jq variables
THR_PROG='
def bad($b; $k; $v):
  if $k == "overrides" then "is not a threshold name"
  elif ($b | has($k) | not) then "names no threshold in the global file"
  elif ($v | type) != ($b[$k] | type) then "has a different type than the global value"
  elif ($v | type) == "number" then
    if (($v | floor | tostring) | test("^[0-9]+$") | not) then "is not a plain non-negative number"
    elif ($k == "loop-check-deadline-seconds" or $k == "loop-check-timeout-seconds")
         and (($v | floor) < 1 or $v > $b[$k]) then "is below 1 or above the global value"
    else null end
  elif ($v | type) == "string" then
    if ($v | length) == 0 and ($b[$k] | length) > 0 then "is an empty string" else null end
  elif ($v | type) == "array" then
    ($b[$k] | map(type) | unique) as $t
    | if ($t | length) > 0 and any($v[]; (type as $x | $t | index($x) | not)) then "has elements of a different type than the global value" else null end
  else null end;
def clean: gsub("[\n\r]"; " ");
if type != "object" then "X"
else
  . as $g
  | ($g | del(.overrides)) as $base
  | ($g.overrides) as $ov
  | (if ($g | has("overrides") | not) then {errs: [], e: {}}
     elif ($ov | type) != "object" then
       {errs: [{k: null, m: "overrides is not an object (agent \(if $a == "" then "unknown" else $a end)), ignored"}], e: {}}
     elif $a == "" or ($ov | has($a) | not) then {errs: [], e: {}}
     elif ($ov[$a] | type) != "object" then
       {errs: [{k: null, m: "overrides.\($a) is not an object, ignored"}], e: {}}
     else
       $ov[$a] as $ent
       | reduce ($ent | keys_unsorted[]) as $k ({errs: [], e: {}};
           $ent[$k] as $v | bad($base; $k; $v) as $why
           | if $why then .errs += [{k: $k, m: "overrides.\($a).\($k) \($why), using the global value"}]
             else .e[$k] = $v end)
     end) as $r
  | ($base + $r.e) as $eff
  | ($r.errs[] | select($m == "eff" or .k == null or .k == $n) | "E:\($p): \(.m | clean)"),
    (if $m == "eff" then "V\($eff | tojson)"
     elif ($base | has($n)) then "V\($eff[$n] | if type == "string" then . else tojson end)"
     else "U" end)
end'

# _thr_run <file> <agent> <name> <prefix> <mode>: run the program, send the
# E: lines to stderr, leave the last line in THR_LAST. Returns 1 on X, U or no output.
_thr_run() {
  local out line
  THR_LAST=""
  out=$(jq -r --arg a "$2" --arg n "$3" --arg p "$4" --arg m "$5" "$THR_PROG" "$1" 2>/dev/null) || return 1
  [ -n "$out" ] || return 1
  while [ "${out#E:}" != "$out" ]; do
    line=${out%%$'\n'*}
    printf '%s\n' "${line#E:}" >&2
    if [ "$line" = "$out" ]; then out=""; else out=${out#*$'\n'}; fi
  done
  THR_LAST=$out
  case "$out" in V*) return 0 ;; *) return 1 ;; esac
}

thr_effective() {
  _thr_run "$1" "$2" "" "$3" eff || return 1
  printf '%s\n' "${THR_LAST#V}"
}

thr_get() {
  _thr_run "$1" "$2" "$3" "$4" get || return 1
  printf '%s\n' "${THR_LAST#V}"
}
