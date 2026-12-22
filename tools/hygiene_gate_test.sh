#!/usr/bin/env bash
# hygiene_gate_test.sh -- proves tools/hygiene_gate.sh fails on every planted leak and passes the
# allowed cases. Each case is a throwaway git repo with a copy of real files and one planted string.
# GATE=<script> runs the cases against another gate (the old inline workflow steps let all 13 leaks through).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GATE="${GATE:-$ROOT/tools/hygiene_gate.sh}"
[ -f "$GATE" ] || { echo "hygiene_gate_test: no gate at $GATE"; exit 1; }
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
bad=0

# The planted strings are joined at runtime so this file never matches the gate's own patterns.
SECRET="plantedsecret""word"
OPS="Sheet: ~/nml""-mission/menu/x.png"
HOMEP="/ho""me/someone/notes.txt"
CACHE="\$HOME/.cac""he/nml-x/venv"
PLANID="PLAN_FIRST""_DELETION 3e"
CARD="nml-""6bqq"
CARD_DOTTED="nml-""yffw.14.2"
CARD_CORE="nml-""core-godot"
CARD_KITS="nml-""kits"
PLAN_TASK="plan ""task C5"
PLAN_ROW="Plan ""Row E2.1"
PLAN_SUB="plan ""task M2b"
PLAN_STEP="plan ""step E2.4"
PLAN_COLON="Plan ""task: Regiments C5."
PLAN_COLON_LIST="Plan ""task: Regiments Z3, E2.2."

new_repo() { # new_repo <case>: a small repo with real copies of a nested and the root README
  local d="$TMP/$1"
  mkdir -p "$d/tools" "$d/core/nml-core-py"
  cp "$ROOT/README.md" "$d/README.md"
  cp "$ROOT/core/nml-core-py/README.md" "$d/core/nml-core-py/README.md"
  printf 'plan_ids 0\nprivate_paths 0\n' >"$d/tools/hygiene_baseline.txt"
  git -C "$d" init -q -b main
}
plant() { # plant <case> <path> <text>
  mkdir -p "$(dirname "$TMP/$1/$2")"
  printf '%s\n' "$3" >>"$TMP/$1/$2"
}
run_gate() { # run_gate <fail|pass> <case> <why> <gate arg> [env assignments...]
  local want="$1" name="$2" d="$TMP/$2" why="$3" arg="$4" rc
  shift 4
  git -C "$d" add -A
  (cd "$d" && env -u GITHUB_ACTIONS -u FORK_PR FORBIDDEN="$SECRET" "$@" bash "$GATE" "$arg") >"$d.log" 2>&1
  rc=$?
  # A fail only counts with its own reason in the log: a crashed or missing gate exits non-zero too.
  if { [ "$want" = fail ] && [ "$rc" -ne 0 ] && grep -qiF -- "$why" "$d.log"; } || { [ "$want" = pass ] && [ "$rc" -eq 0 ]; }; then
    echo "ok    $name (gate rc=$rc, expected $want${why:+: $why})"
  else
    echo "FAIL  $name: expected the gate to $want${why:+ with \"$why\"}, it exited $rc"
    sed 's/^/        /' "$d.log"
    bad=1
  fi
}
expect() { # expect <fail|pass> <case> <why> [env...]: the tree checks over the case repo
  local want="$1" name="$2" why="$3"
  shift 3
  run_gate "$want" "$name" "$why" "$TMP/$name" "$@"
}
meta() { # meta <fail|pass> <case> <why> <title> <body>: the PR title/body check (they come in through env)
  new_repo "$2"
  run_gate "$1" "$2" "$3" --pr-meta PR_TITLE="$4" PR_BODY="$5"
}

# --- leaks the gate must catch ---
new_repo nested_readme && plant nested_readme core/nml-core-py/README.md "$SECRET"
expect fail nested_readme "match private forbidden patterns"
new_repo spec_ops_path && plant spec_ops_path docs/specs/x.md "$OPS"
expect fail spec_ops_path "private ops dir paths"
new_repo nested_handoff && plant nested_handoff docs/a/b/HANDOFF_x.md "notes"
expect fail nested_handoff "internal working docs"
new_repo workflow_secret && plant workflow_secret .github/workflows/x.yml "# $SECRET"
expect fail workflow_secret "match private forbidden patterns"
new_repo md_home_path && plant md_home_path docs/x.md "see $HOMEP"
expect fail md_home_path "hardcoded /home/<user> paths"
new_repo cache_path_ratchet && plant cache_path_ratchet tools/x.py "VENV = \"$CACHE\""
expect fail cache_path_ratchet "private_paths: 1 matching lines"
new_repo plan_id_ratchet && plant plan_id_ratchet scripts/x.gd "# $PLANID: drop the old path"
expect fail plan_id_ratchet "plan_ids: 1 matching lines"
new_repo card_id_comment && plant card_id_comment scripts/x.gd "# $CARD: drop the old path"
expect fail card_id_comment "private card ids (replace with a PR number or a plain phrase)"
new_repo plan_task_comment && plant plan_task_comment core/x.rs "// $PLAN_TASK: drop the old path"
expect fail plan_task_comment "private plan task, row or step ids"
new_repo plan_row_comment && plant plan_row_comment scripts/x.gd "# $PLAN_ROW: drop the old path"
expect fail plan_row_comment "private plan task, row or step ids"
new_repo plan_sub_comment && plant plan_sub_comment docs/x.md "$PLAN_SUB"
expect fail plan_sub_comment "private plan task, row or step ids"
new_repo plan_step_comment && plant plan_step_comment core/y.rs "// ($PLAN_STEP)"
expect fail plan_step_comment "private plan task, row or step ids"
new_repo plan_colon_comment && plant plan_colon_comment docs/y.md "$PLAN_COLON"
expect fail plan_colon_comment "private plan task, row or step ids"
new_repo malformed_secret
expect fail malformed_secret "pattern list is malformed" FORBIDDEN='('
new_repo ci_without_secret
expect fail ci_without_secret "secret is not set" GITHUB_ACTIONS=true FORBIDDEN=
# --- allowed cases the gate must pass ---
new_repo clean
expect pass clean ""
new_repo root_readme_exempt && plant root_readme_exempt README.md "$SECRET"
expect pass root_readme_exempt ""
new_repo fake_homes && plant fake_homes test/x_test.gd "var p := \"$HOMEP\""
plant fake_homes .github/workflows/y.yml "REMAP: --remap-path-prefix=/home/runner/work=/workspace"
expect pass fake_homes ""
new_repo card_id_allowed && plant card_id_allowed scripts/x.gd "# Uses $CARD_CORE and $CARD_KITS."
expect pass card_id_allowed ""
new_repo fork_pr_without_secret
expect pass fork_pr_without_secret "" GITHUB_ACTIONS=true FORK_PR=true FORBIDDEN=
# --- PR title and body (they become the squash commit message) ---
meta fail pr_body_ops_path "private ops, cache or home path" "docs(menu): new sheet" "$OPS"
meta fail pr_body_trailer "attribution trailer" "fix(ui): x" "Body."$'\n\n'"Co-Authored-By: Someone <bot@example.com>"
meta fail pr_body_session_link "attribution trailer or session link" "fix(ui): x" "Body."$'\n\n'"https://example.com/code/session_01ABC"
meta fail pr_title_secret "private forbidden pattern" "fix(ui): $SECRET" "Body."
meta fail pr_body_card_id "private card id" "fix(ui): x" "Body mentions $CARD_DOTTED."
meta fail pr_body_plan_task "private plan task, row or step id" "fix(core): x" "Implements $PLAN_TASK."
meta fail pr_title_plan_row "private plan task, row or step id" "fix(core): $PLAN_ROW" "Body."
meta fail pr_body_plan_colon "private plan task, row or step id" "fix(core): x" "$PLAN_COLON"
meta fail pr_body_plan_colon_list "private plan task, row or step id" "fix(core): x" "$PLAN_COLON_LIST"
meta fail pr_body_plan_step "private plan task, row or step id" "fix(core): x" "Added ($PLAN_STEP) rows."
meta pass pr_clean "" "fix(ui): the dice window keeps its size" "Red before, green after: test/x_test.gd."
meta pass pr_plain_plan_words "" "docs: update plan task notes" "This plan row describes the layout."
meta pass pr_ci_log "" "fix(ui): x" "CI said: /home/runner/work/x/x/test/x_test.gd:12: assert failed"
meta pass pr_card_id_allowed "" "chore(core): $CARD_CORE and $CARD_KITS" "Body."

[ "$bad" -eq 0 ] && echo "hygiene_gate_test: all cases behave" || echo "hygiene_gate_test: FAILED"
exit "$bad"
