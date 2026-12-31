extends RefCounted
## Test facade for the cast show on the table (nml-yffw.572): the human cast's live announce nodes, the action toast and the
## dice tray's last result, read without direct accesses to main.gd privates from the suites.


## The nodes of the human cast's current announce (two rings and the line); empty once swept.
static func human_announce(main: Node) -> Array:
	return main._solo_live_announce_human


## True while the action toast is on screen.
static func toast_showing(main: Node) -> bool:
	return is_instance_valid(main._solo_toast) and (main._solo_toast as Label).visible


## The text of the action toast ("" when none exists).
static func toast_text(main: Node) -> String:
	return str(main._solo_toast.text) if is_instance_valid(main._solo_toast) else ""


## How many dice the tray shows from its last roll (0 = nothing rolled yet).
static func dice_shown(main: Node) -> int:
	return main.dice_roller_control.per_dice_result().size()


## A plain table notice on the shared action-toast label (as the load's save-model notice shows it).
static func notice(main: Node, text: String) -> void:
	main._solo_show_toast(text)


## True while the combat stage holds a phase card.
static func stage_holding(main: Node) -> bool:
	return int(main.combat_stage._holding) != 0


## True while the combat stage's card is on screen.
static func stage_showing(main: Node) -> bool:
	var panel: Variant = main.combat_stage._panel
	return panel != null and is_instance_valid(panel) and (panel as PanelContainer).visible


## The rule lines the stage collected since its last phase card.
static func stage_pending(main: Node) -> Array:
	return main.combat_stage._pending


## True while the stage collects COMBAT lines into its next card.
static func stage_collecting(main: Node) -> bool:
	return main.combat_stage._collecting


## True while the stage's card is fading out.
static func stage_fading(main: Node) -> bool:
	var fade: Variant = main.combat_stage._fade
	return fade != null and (fade as Tween).is_valid()


## A COMBAT rule line on the battle log (the stage's own stream).
static func line(main: Node, text: String) -> void:
	main.battle_log.log_event(BattleLog.Category.COMBAT, text, true)


## Pause / resume the stage's hold (SPACE).
static func stage_pause(main: Node) -> void:
	main.combat_stage.toggle_pause()


## True while the stage's hold is paused.
static func stage_paused(main: Node) -> bool:
	return main.combat_stage._paused


## Advance the stage's hold (a click on the card).
static func stage_skip(main: Node) -> void:
	main.combat_stage.skip()


## The stage seams a cast uses, called the way the core calls them (the run is 0 on a stage seam that hands none out).
static func stage_begin(main: Node, headline: String) -> int:
	var run: Variant = main.call("_solo_stage_begin", headline)
	return int(run) if run is int else 0


static func stage_phase(main: Node, title: String) -> void:
	await main._solo_stage_phase(title)


static func stage_end(main: Node, run := -1) -> void:
	if run > 0:
		main.call("_solo_stage_end", run)
	else:
		main.call("_solo_stage_end")
