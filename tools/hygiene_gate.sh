#!/usr/bin/env bash
# hygiene_gate.sh -- the public-repo hygiene gate (CI: the `hygiene` job of .github/workflows/hygiene.yml).
#
# Why a script: the inline workflow steps had blind spots. A basename exclude skipped every README.md,
# .github/ was never scanned, the path check saw only .gd/.py/.sh and never the private ops dir,
# `find -maxdepth 2` missed nested working docs, and a malformed secret regex passed (grep exit 2 was
# piped into wc). tools/hygiene_gate_test.sh plants each case in a throwaway repo and proves it fails.
#
# Usage:
#   tools/hygiene_gate.sh [ROOT]           tree checks over the tracked files of ROOT (default: this repo)
#   tools/hygiene_gate.sh --record [ROOT]  rewrite the ratchet baseline (deliberately, after a sweep)
#   tools/hygiene_gate.sh --pr-meta        check PR_TITLE and PR_BODY (CI passes them through env:)
# Env: FORBIDDEN = the private pattern list (CI secret). Unset: an error in CI, a warning on a fork PR
#      (FORK_PR=true: GitHub withholds secrets there), a note outside CI.
set -uo pipefail
MODE=check
case "${1:-}" in --record | --pr-meta) MODE="${1#--}"; shift ;; esac
ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
BASE="$ROOT/tools/hygiene_baseline.txt"
fail=0
err() { echo "::error::$*"; fail=1; }

# Each pattern is written so that its own source text never matches it ([-], [.], [/]).
PRIVATE_DIR='nml[-]mission'
HOME_PATH='/home/[a-z]+/'
WORKING_DOCS='(^|/)(CLAUDE|HANDOFF_|HANDOVER|[^/]*PLAYBOOK)[^/]*\.md$'
ATTRIBUTION='(^|[[:space:]])co-authored-by:|/code/session_[a-z0-9]|^[a-z]+-session:'
CARD_ID='\bnml[-][a-z0-9]{3,4}(\.[0-9]+)*\b'
CARD_OK=':nml[-](core|kits|load)$'
PLAN_REF='\bplan[[:space:]]+(task|row|step)s?[[:space:]]*:?[[:space:]]+([A-Za-z]+[[:space:]]+)?[A-Za-z][0-9]+(\.[0-9]+)*[A-Za-z]?\b'
# Exempt from the private patterns by EXACT path: the imprint and privacy files name the responsible
# person by decision (14.09.2026). A basename exclude here once skipped every README.md in the tree.
EXEMPT=(':!README.md' ':!docs/PRIVACY_DATA_SHARING.md' ':!scripts/privacy/privacy_menu.gd' ':!scripts/startup_menu.gd')
# Ratchet: matching lines may only fall. plan_ids = private plan ids and agent lane names (readers
# cannot look them up); private_paths = local cache and box work dirs. The sweeps replace them with
# the one-line reason, then re-record. A rise fails; replace the new hit, never raise the baseline.
RATCHET_NAMES=(plan_ids private_paths)
declare -A RATCHET=(
  [plan_ids]='\bPLAN_(FIRST_DELETION|GAME_SYSTEM_SWITCH|RUINTOWN_[A-Z_]+|DOOR_ACTIVATION_START|COVER_36|REVIVE_SPOT)\b|\bP4\.D-[0-9]+|\bplan [A-Z][0-9]+[a-z]?\b|\(lane [A-Za-z0-9_-]+'
  [private_paths]='[.]cache/nml-|/root[/]work'
)

# hits <git grep args>: the matches over the tracked files; status 2 when git grep itself failed
# (a malformed pattern exits 128 -- the old step piped that into wc and passed).
hits() {
  local out rc
  out=$(git grep -I "$@")
  rc=$?
  [ "$rc" -le 1 ] || return 2
  printf '%s' "$out"
}
count_lines() { printf '%s' "$1" | grep -c ''; }

no_secret() {
  if [ "${FORK_PR:-}" = "true" ]; then
    echo "::warning::FORBIDDEN_PATTERNS is withheld on fork PRs; the push run after the merge checks it"
  elif [ -n "${GITHUB_ACTIONS:-}" ]; then
    err "the FORBIDDEN_PATTERNS secret is not set: the private-pattern check cannot run"
  else
    echo "hygiene_gate: FORBIDDEN not set, private-pattern check skipped (CI runs it)"
  fi
}

check_text() { # check_text <what> <pattern>: one rule over the PR title and body
  printf '%s\n' "$PR_TEXT" | grep -qiE -e "$2"
  case $? in
    0) err "PR title/body: $1. Edit the PR text: it becomes the squash commit message on main." ;;
    1) ;;
    *) err "PR title/body: the pattern for '$1' is malformed" ;;
  esac
}

check_text_case() { # check_text_case <what> <pattern>: one case-sensitive rule over the PR title and body
  printf '%s\n' "$PR_TEXT" | grep -qE -e "$2"
  case $? in
    0) err "PR title/body: $1. Edit the PR text: it becomes the squash commit message on main." ;;
    1) ;;
    *) err "PR title/body: the pattern for '$1' is malformed" ;;
  esac
}

if [ "$MODE" = pr-meta ]; then
  PR_TEXT="${PR_TITLE:-}"$'\n'"${PR_BODY:-}"
  PR_TEXT="${PR_TEXT//\/home\/runner\//}" # quoted CI logs name the runner's own home
  check_text "private ops, cache or home path" "$PRIVATE_DIR|${RATCHET[private_paths]}|$HOME_PATH"
  check_text "attribution trailer or session link" "$ATTRIBUTION"
  if [ -n "${FORBIDDEN:-}" ]; then check_text "private forbidden pattern (names withheld)" "$FORBIDDEN"; else no_secret; fi
  PR_TEXT=$(printf '%s' "$PR_TEXT" | sed -E 's/nml[-](core|kits|load)//g')
  check_text_case "private card id" "$CARD_ID"
  check_text "private plan task, row or step id" "$PLAN_REF"
  exit "$fail"
fi

cd "$ROOT" || { echo "::error::hygiene_gate: cannot enter $ROOT"; exit 1; }
if [ "$(git ls-files | grep -c '')" -eq 0 ]; then
  echo "::error::hygiene_gate: no tracked files under $ROOT; the instrument is broken, not the tree"
  exit 1
fi

if [ "$MODE" = record ]; then
  rows=""
  for name in "${RATCHET_NAMES[@]}"; do
    out=$(hits -n -E -e "${RATCHET[$name]}") || { echo "::error::git grep failed on the $name pattern"; exit 1; }
    rows+="$name $(count_lines "$out")"$'\n'
  done
  {
    echo "# Ratchet baseline of tools/hygiene_gate.sh: one \"name count\" per line; counts may only fall."
    echo "# Re-record deliberately after a sweep lowers them: tools/hygiene_gate.sh --record"
    printf '%s' "$rows"
  } >"$BASE"
  cat "$BASE"
  exit 0
fi

out=$(git ls-files | grep -iE "$WORKING_DOCS")
[ -z "$out" ] || err "internal working docs must not be committed:" $out
out=$(hits -l -E -e "$PRIVATE_DIR") || err "git grep failed on the private ops dir pattern"
[ -z "$out" ] || err "private ops dir paths (keep them out of the public repo):" $out
# Test files name fake homes on purpose; /home/runner/ is the CI runner's own home.
out=$(hits -n -E -e "$HOME_PATH" -- . ':!test/') || err "git grep failed on the home path pattern"
out=$(printf '%s\n' "$out" | grep -v '/home/runner/' | cut -d: -f1 | sort -u)
[ -z "$out" ] || err "hardcoded /home/<user> paths (derive from env or user:// instead):" $out
if [ -n "${FORBIDDEN:-}" ]; then
  out=$(hits -l -i -E -e "$FORBIDDEN" -- . "${EXEMPT[@]}") || err "the FORBIDDEN pattern list is malformed (git grep failed)"
  [ -z "$out" ] || err "$(count_lines "$out") file(s) match private forbidden patterns (names withheld)"
else
  no_secret
fi

# Private work-queue card ids are not public; the project's own nml- names are allowed.
out=$(hits -n -o -E -e "$CARD_ID") || err "git grep failed on the private card id pattern"
out=$(printf '%s\n' "$out" | grep -vE -e "$CARD_OK" | cut -d: -f1,2 | sort -u)
[ -z "$out" ] || err "private card ids (replace with a PR number or a plain phrase):" $out

out=$(hits -n -i -E -e "$PLAN_REF") || err "git grep failed on the private plan reference pattern"
out=$(printf '%s\n' "$out" | cut -d: -f1,2 | sort -u)
[ -z "$out" ] || err "private plan task, row or step ids (replace with a plain phrase):" $out

[ -f "$BASE" ] || err "no ratchet baseline at $BASE: run tools/hygiene_gate.sh --record"
for name in "${RATCHET_NAMES[@]}"; do
  [ -f "$BASE" ] || break
  out=$(hits -n -E -e "${RATCHET[$name]}") || { err "git grep failed on the $name pattern"; continue; }
  now=$(count_lines "$out")
  was=$(awk -v k="$name" '$1 == k { print $2 }' "$BASE")
  if [ -z "$was" ]; then
    err "$name: no baseline line in $BASE"
  elif [ "$now" -gt "$was" ]; then
    err "$name: $now matching lines, baseline $was. Replace the new hit with its one-line reason; never raise the baseline."
  else
    [ "$now" -lt "$was" ] && echo "hygiene_gate: $name fell from $was to $now; tighten with --record"
    [ "$now" -eq 0 ] || echo "::warning::$name: $now line(s) still to sweep (ratchet: may only fall)"
  fi
done
[ "$fail" -eq 0 ] && echo "hygiene_gate: clean"
exit "$fail"
