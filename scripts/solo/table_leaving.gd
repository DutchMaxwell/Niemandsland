class_name TableLeaving
extends RefCounted
## Before a load or Clear Table takes the table: the computer's running unit, round end or round start comes to rest on
## ITS table, unpaced and with nobody asked, so nothing of it wakes on the next one.

const WAIT_MS := 5000   # real time; a turn that hangs is left behind and the table generation stops it


## A round end or round start counts as running for as long as `step` runs. A table replaced meanwhile starts at zero.
## Returns what `step` returns.
static func counted(main: Node, step: Callable) -> Variant:
	var table: int = main._table_generation
	main._solo_round_flow += 1
	var result: Variant = await step.call()
	if table == main._table_generation:
		main._solo_round_flow -= 1
	return result


## A model's glide: over after `seconds`, or at once when the table is leaving.
static func glide(main: Node, seconds: float) -> void:
	var tree := main.get_tree()
	var timer := tree.create_timer(seconds)
	while timer.time_left > 0.0 and is_instance_valid(main) and not main._solo_leaving:   # the scene may be torn down mid-glide
		await tree.process_frame


static func finish(main: Node) -> void:
	var tree := main.get_tree()
	while is_instance_valid(main) and main._solo_leaving:   # one wait is running (Clear Table pressed again): only it borrows the pacing
		await tree.process_frame
	if not is_instance_valid(main) or (not main._solo_ai_busy and main._solo_round_flow == 0):
		return
	var batch: bool = main._solo_batch
	var saves: bool = main._solo_auto_saves
	main._solo_leaving = true
	if main._solo_round_flow > 0:
		main._cancel_ambush()   # a round start stops after its current beat; no arrival waits for a click
	main._solo_batch = true
	main._solo_auto_saves = true   # the save prompt has its own switch
	main._close_own_questions()   # an open card is answered as unanswered
	main._solo_model_pick = {}
	main._owner_requests_instance().release(0)   # the other table's answer is not waited for: the automatic one finishes
	var until := Time.get_ticks_msec() + WAIT_MS
	while is_instance_valid(main) and (main._solo_ai_busy or main._solo_round_flow > 0) and Time.get_ticks_msec() < until:
		_let_go(main)
		await tree.process_frame
	if not is_instance_valid(main):
		return   # the battle was ended during the wait
	main._solo_batch = batch
	main._solo_auto_saves = saves
	main._solo_leaving = false
	if main.combat_stage != null:
		main.combat_stage.activation_end()   # the borrowed batch switch kept the action from closing its card


## What would still wait for the player, also when it opens during the wait: a drag falls back to the automatic answer,
## a placing ghost is cancelled, a held combat card moves on.
static func _let_go(main: Node) -> void:
	CoreActivation.finish_replace_pick(false)
	for child in main.get_children():
		if child is PlacementGhost:
			(child as PlacementGhost).cancel()
	if main.combat_stage != null:
		main.combat_stage.skip()
