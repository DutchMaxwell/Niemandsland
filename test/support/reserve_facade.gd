extends RefCounted
## Test facade for the mission reserve round-start beat (the private-access gate counts `_main._...` outside
## test/support/ only): tests ask here instead of calling main.gd's privates.


static func reserves_lost(main: Node, round_number: int) -> void:
	main._solo_recycle_reserves_lost(round_number)


## Opens the human's round-start Ambush prompt for `pool` (not awaited: it waits on the buttons).
static func open_human_ambush_prompt(main: Node, round_number: int, pool: Array) -> void:
	main._solo_ambush_human_turn(round_number, pool)


static func prompt_text(main: Node) -> String:
	return main._solo_deploy_ui_label.text if main._solo_deploy_ui_label != null else ""


## "None this round - keep waiting": closes the prompt and releases the placement lock.
static func keep_waiting(main: Node) -> void:
	main._solo_deploy_ui_btn2.pressed.emit()
