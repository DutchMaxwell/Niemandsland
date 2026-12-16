extends SceneTree
## Replay only the recorded inputs. The signature is a script-provided input
## to arbitration. Neither the recorded unit nor its action goes to the core.


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var source := FileAccess.open(args[0], FileAccess.READ)
	var results := FileAccess.open(args[1], FileAccess.WRITE)
	var header: Dictionary = JSON.parse_string(source.get_line())
	var knobs: Dictionary = header.knobs
	# Request the existing phases 0-3 timer. Reject partial work in the driver.
	knobs.deadline_us = 60000000
	knobs.deadline_after_preselect = true
	var core: Variant = ClassDB.instantiate("NmlCore")
	core.set_repo_root(ProjectSettings.globalize_path("res://"))
	core.set_seams(knobs.get("seam_spacing", false), knobs.get("seam_cast", false))
	if not core.set_game_header(header):
		printerr(core.last_error())
		quit(1)
		return
	var line_number := 1
	while not source.eof_reached():
		var line := source.get_line()
		line_number += 1
		if line.is_empty():
			continue
		var act: Dictionary = JSON.parse_string(line)
		if act.kind != "act":
			continue
		var arb: Variant = act.trace.get("arbitration")
		var signature := int(arb.sig) if arb != null else 0
		var start := Time.get_ticks_usec()
		var answer: Dictionary = core.plan_with_rollout(
			act.state, int(act.player), act.get("statics", {}), signature
		)
		var wall := Time.get_ticks_usec() - start
		answer.erase("leaf_state")
		var row := {"line": line_number, "wall_us": wall, "answer": answer}
		results.store_line(JSON.stringify(row, "", true, true))
	results.close()
	quit(0)
