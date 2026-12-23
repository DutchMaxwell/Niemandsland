extends RefCounted
## Re-Deployment with two humans at one table or a player against the computer (3.6.1 army books). The rules core names the sides still to answer
## (`redeploy_turns`) and judges what the side on turn moved (`redeploy_move`); this only asks, shows and hands over. The
## deployment gate keeps the start closed meanwhile; the new spot's zone gets the hand-placement warning of any deployment.

const CARD := "Re-Deployment"
const MOVED_M := 0.01   # a unit counts as moved beyond this: a click or a settle is no new placement

var _turns: Array = []   # player ids still to answer, as the core listed them
var _built := false
var _asking := false
var _before: Dictionary = {}   # unit_id -> centre while the side on turn moves a unit
var _done: Dictionary = {}   # unit_id -> true: deployed again
var _round := 0   # bumped by reset: a card answered for an older deployment is ignored


## A new deployment or a loaded table: the open card closes and nothing stays pending.
func reset(main: Node) -> void:
	_round += 1
	_built = false
	_asking = false
	_turns.clear()
	_before.clear()
	_done.clear()
	for card in main.get_children():
		if card is PromptCard and (card as PromptCard).title == CARD:
			(card as PromptCard).resolve(false)


## True = the start stays closed.
func refuses_start(main: Node) -> bool:
	_build(main)
	if _asking or (not _before.is_empty() and not _settle(main)):
		return true
	_computer_turns(main)
	if _turns.is_empty():
		main.solo_controller._redeploy_done = true   # answered at this gate: no second pass at the start
		return false
	_ask(main)
	return true


## The carriers go to the core once per deployment; it lists the turns and who opens.
func _build(main: Node) -> void:
	if _built:
		return
	_built = true
	var core: Object = ClassDB.instantiate("NmlCore")
	var sides := PackedInt64Array()
	var caps := PackedInt64Array()
	for gu: GameUnit in main.opr_army_manager.get_all_game_units():
		if gu == null or gu.get_alive_count() == 0 or (gu.has_method("is_attached") and gu.is_attached()):
			continue
		var facts: Dictionary = core.call("redeploy_unit_facts", BattleSim._unit_profile(gu), AiActRecorder.rules_epoch)
		if int(facts["hero_index"]) >= 0:
			sides.append(int(gu.unit_properties.get("player_id", 0)))
			caps.append(int(facts["max_units"]))
	var first: int = main._hotseat_side_on_turn()   # two humans: who activates next opens
	if not main.solo_ai_slots.is_empty():   # against the computer: the deployment's roll-off winner, as the core says
		var solo: SoloController = main.solo_controller
		first = int(core.call("redeploy_first_side", solo.ai_slot if bool(main._solo_deploy_fsm.get("winner_is_ai", true)) else solo.human_slot))
	_turns = Array(core.call("redeploy_turns", sides, caps, first))


## The battle began while the computer still had units queued: a player holding the rule is told, never skipped in silence.
func skipped(main: Node) -> void:
	_build(main)
	if _turns.any(func(p: int) -> bool: return not main.solo_ai_slots.has(p)):
		main.battle_log.log_event(BattleLog.Category.GENERAL, "%s was not offered: the battle has started" % CARD, false)


## While the computer's side is up, it places one unit through the rules core, or is done when nothing is worth moving.
func _computer_turns(main: Node) -> void:
	while not _turns.is_empty() and main.solo_ai_slots.has(int(_turns[0])):
		var pid: int = _turns[0]
		var moved: Array = main.solo_controller.redeployment_pass(pid, 1, _done)
		if moved.is_empty():
			_turns = _turns.filter(func(p: int) -> bool: return p != pid)
			continue
		var unit := moved[0]["unit"] as GameUnit
		_done[unit.unit_id] = true
		_turns.pop_front()
		main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: %s is removed and deployed again (%.1f\" nearer a marker) — %s" % [CARD,
			unit.get_name(), float(moved[0]["gain_in"]), OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))], true)


## unit_id -> [unit, centre] of the side's units on the table (a joined Hero rides its unit).
func _units(main: Node, pid: int) -> Dictionary:
	var out := {}
	for gu: GameUnit in main.opr_army_manager.get_game_units_for_player(pid):
		if gu != null and gu.get_alive_count() > 0 and not SoloController.unit_in_reserve(gu) \
				and not (gu.has_method("is_attached") and gu.is_attached()):
			out[gu.unit_id] = [gu, main.solo_controller.unit_centre(gu)]
	return out


func _ask(main: Node) -> void:
	_asking = true
	var at := _round
	var pid: int = _turns[0]
	var yes: bool = await main._solo_ask(CARD, "P%d: you may remove one unit from the table and deploy it again (%d left for you)." % [
		pid, _turns.count(pid)], "Redeploy a unit", "Pass")
	if at != _round:
		return
	_asking = false
	if yes:
		_before = _units(main, pid)
		main._solo_show_toast("P%d: drag one unit to its new place, then press Start." % pid)
		return
	_turns = _turns.filter(func(p: int) -> bool: return p != pid)   # a side that passes is done
	main.battle_log.log_event(BattleLog.Category.GENERAL, "%s: P%d passes" % [CARD, pid], false)
	_computer_turns(main)
	if _turns.is_empty():
		main._solo_show_toast("Press Start again.")
	else:
		_ask(main)


## The core's verdict on what the side on turn moved (false = refused, the start stays closed).
func _settle(main: Node) -> bool:
	var pid: int = _turns[0]
	var now := _units(main, pid)
	var moved: Array = _before.keys().filter(func(id: String) -> bool:   # on the plane: a figure still falling stands where it lands
		return now.has(id) and ((now[id][1] - _before[id][1]) * Vector3(1, 0, 1)).length() > MOVED_M)
	var verdict: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("redeploy_move",
		PackedStringArray(moved), PackedStringArray(_done.keys()))
	if not bool(verdict["ok"]):
		main._solo_show_toast("%s: %s, then press Start." % [CARD, verdict["reason"]])
		return false
	_before = {}
	if str(verdict["unit"]).is_empty():
		return true   # nothing moved: ask again, the side may pass
	var unit := now[str(verdict["unit"])][0] as GameUnit
	_done[unit.unit_id] = true
	_turns.pop_front()
	main.battle_log.log_event(BattleLog.Category.GENERAL, "%s: P%d removes %s and deploys it again — %s" % [CARD, pid,
		unit.get_name(), OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))], false)
	return true
