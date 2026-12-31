extends RefCounted
## What a save keeps of a running guided deployment, and how a load puts it back. The picture is the one the co-op room
## state already sends a partner (`main._build_coop_room_state`), plus what only the table that runs the computer needs.

const _OWN := ["human_placed", "human_scouts", "phases", "phase_done", "phase_placed"]
const _RESUMABLE := ["main", "scout"]   # the placing stages; a roll-off or side question is asked again

var lost := false   # the loaded file cannot say where the guide stood: Start Game makes the roll-off again


## The save's entry: {} while no guided deployment runs.
func capture(main: Node) -> Dictionary:
	if not main._deploy_guide_runs() or main.solo_controller == null:
		return {}
	var room: Dictionary = main._build_coop_room_state()
	var guide: Dictionary = room["deploy_fsm"]
	for key: String in _OWN:
		if main._solo_deploy_fsm.has(key):
			guide[key] = main._solo_deploy_fsm[key]
	return {"deploy_fsm": guide, "redeploy": room["redeploy"], "redeploy_done": room["redeploy_done"],
		"computer_left": main.solo_controller.deploy_pending() + main.solo_controller.deploy_scouts_pending()}


## `saved` = the loaded file's entry: null = the file is older than the entry, {} = no guide was running.
func restore(main: Node, saved: Variant) -> void:
	lost = false
	if main.solo_ai_slots.is_empty() or not main.opr_army_manager.is_deployment_phase() or not main._turn_is_host():
		return
	if saved is Dictionary and (saved as Dictionary).is_empty():
		return
	var entry: Dictionary = saved if saved is Dictionary else {}
	var guide: Dictionary = (entry.get("deploy_fsm", {}) as Dictionary).duplicate(true)
	# The computer's queue of units still to place is not saved: with units left the set-up is started again.
	if not str(guide.get("phase", "")) in _RESUMABLE or int(entry.get("computer_left", 1)) > 0:
		lost = true
		return
	main._ensure_solo_controller()
	for key: String in ["human_scout_ids", "human_scouts"]:   # JSON gives plain arrays back
		guide[key] = PackedStringArray(guide.get(key, []) as Array)
	var placed := {}   # and text for the seat numbers
	for slot: String in (guide.get("phase_placed", {}) as Dictionary):
		placed[int(slot)] = int(guide["phase_placed"][slot])
	guide["phase_placed"] = placed
	guide["human_placed"] = guide.get("human_placed", {})
	main._solo_deploy_fsm = guide
	main._redeploy_setup.restore(entry.get("redeploy", []) as Array)
	main.solo_controller._redeploy_done = bool(entry.get("redeploy_done", false))
	main._coop_bump_deploy_step(true)
	main._solo_deploy_show_human_turn()


## True when Start Game has nothing to resume on a loaded deployment: the roll-off is made again, never a guessed winner.
func roll_again(main: Node) -> bool:
	if not lost or main._deploy_guide_runs() or not main.opr_army_manager.is_deployment_phase() \
			or main.solo_ai_slots.is_empty() or not main._turn_is_host():
		return false
	lost = false
	main._log_rule_event(BattleLog.Category.GENERAL,
		"This save does not say where the deployment stood, so the deployment roll-off is made again", true)
	main._on_solo_deploy_pressed()
	return true
