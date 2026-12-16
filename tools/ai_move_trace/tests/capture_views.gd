extends "res://tools/arena_match.gd"
## Test-only capture for tools/ai_move_trace/move_trace_test.py: the unchanged arena match plus a
## views channel. A plain arena capture records what the AI did (decisions.json, moves.json) but not
## the hidden-information view it decided on, so a leaked secret marker would pass unseen.
##
## After each activation it stores the acting seat and the seat's own board capture
## (SoloController.capture_board, the planner's pre-pick capture call, masked by
## BattleSim.mask_secret_for). Only the fog-of-war fields are kept: "attacker" and "markers_meta".
## The capture reads the board and draws nothing: with and without this script the same seed
## writes byte-identical decisions.json and moves.json (checked when the reference was frozen).
## The arena arms no mission roles and no secret markers (smash_and_grab included), so its views
## stay empty; the leak rule is exercised by the planted fixtures until a harness arms them.
##
## Run like tools/arena_match.gd with NML_CAPTURE_ACTS=1 and NML_AI_CAPTURE set (both required):
##   godot --headless --path . -s res://tools/ai_move_trace/tests/capture_views.gd
## Output: <capture>/views.json next to decisions.json and moves.json.

var _views: Array = []
var _viewed_act := 0


## Runs after every activation (and at every round end). The arena's own activation counter tells the two apart.
func _note_eliminations(main: Node, round_no: int) -> void:
	super(main, round_no)
	if _act_started <= _viewed_act:
		return
	_viewed_act = _act_started
	var solo: Node = main.get("solo_controller")
	if solo == null:
		push_error("[MOVE_TRACE] no solo controller at activation %d" % _act_started)
		return
	var state: Dictionary = solo.capture_board()
	var seen := {}
	for key in ["attacker", "markers_meta"]:
		if state.has(key):
			seen[key] = state[key]
	_views.append({"act": _act_started, "round": round_no, "side": int(solo.get("ai_slot")), "state": seen})


func _write_capture_outputs() -> void:
	super()
	if _capture_dir.is_empty() or _act_started < 0:
		push_error("[MOVE_TRACE] views need NML_AI_CAPTURE and NML_CAPTURE_ACTS=1")
		return
	var path := _capture_dir.path_join("views.json")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("[MOVE_TRACE] cannot write %s" % path)
		return
	f.store_string(JSON.stringify(_views, " "))
	f.close()
	printerr("[MOVE_TRACE] views (%d activations) -> %s" % [_views.size(), path])
