class_name TableLeaving
extends RefCounted
## Before a load or Clear Table takes the table: the computer's running unit, round end or round start comes to rest on
## ITS table, unpaced and with nobody asked, so nothing of it wakes on the next one.

const WAIT_MS := 5000   # real time; a turn that hangs is left behind and the table generation stops it


static func finish(main: Node) -> void:
	if not main._solo_ai_busy and main._solo_round_flow == 0:
		return
	if main._solo_round_flow > 0:
		main._cancel_ambush()   # a round start stops after its current beat; no arrival waits for a click
	var batch: bool = main._solo_batch
	var saves: bool = main._solo_auto_saves
	main._solo_leaving = true
	main._solo_batch = true
	main._solo_auto_saves = true   # the save prompt has its own switch
	main._close_own_questions()   # an open card is answered as unanswered
	main._solo_model_pick = {}
	main._owner_requests_instance().release(0, true)
	var until := Time.get_ticks_msec() + WAIT_MS
	while (main._solo_ai_busy or main._solo_round_flow > 0) and Time.get_ticks_msec() < until:
		await main.get_tree().process_frame
	main._solo_batch = batch
	main._solo_auto_saves = saves
	main._solo_leaving = false
