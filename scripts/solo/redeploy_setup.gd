extends RefCounted
## Re-Deployment with two humans at one table (3.6.1 army books: "After all other units are deployed (excluding units that
## were set aside), you may remove up to two friendly units from the table and deploy them again. Players alternate in
## placing Re-Deployment units, starting with the player that activates next."). The deployment gate keeps the start closed
## while sides still answer: a card asks the side on turn to redeploy one unit or pass, the player moves it on the table and
## presses Start again. The zone of the new spot is judged by the hand-placement warning every deployment gets.

const CARD := "Re-Deployment"
## A unit counts as moved beyond this (metres): a click or a settle is no new placement.
const MOVED_M := 0.01

var _turns: Array = []   # player ids still to answer, one entry per unit they may move
var _built := false
var _asking := false   # the card is on screen
var _before: Dictionary = {}   # unit_id -> centre while the side on turn moves its unit; empty = nobody is moving
var _moved: Dictionary = {}   # unit_id -> true: already deployed again


func reset() -> void:
	_turns.clear()
	_built = false
	_before.clear()
	_moved.clear()


## True = the start stays closed.
func refuses_start(main: Node) -> bool:
	if not _built:
		_build(main)
	if _asking:
		return true
	if not _before.is_empty() and not _settle(main):
		return true
	if _turns.is_empty():
		return false
	_ask(main)
	return true


## The carriers go to the core, which names the sides still to answer (player 1 opens, the hot-seat opener).
func _build(main: Node) -> void:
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
	_turns = Array(core.call("redeploy_turns", sides, caps, 1))


func _side_units(main: Node, pid: int) -> Array:
	return main.opr_army_manager.get_game_units_for_player(pid).filter(func(u: Variant) -> bool:
		var gu := u as GameUnit
		return gu != null and gu.get_alive_count() > 0 and not SoloController.unit_in_reserve(gu) \
			and not (gu.has_method("is_attached") and gu.is_attached()))


func _ask(main: Node) -> void:
	_asking = true
	var pid: int = _turns[0]
	var yes: bool = await main._solo_ask(CARD, "P%d: you may remove one unit from the table and deploy it again (%d left for you)." % [
		pid, _turns.count(pid)], "Redeploy a unit", "Pass")
	_asking = false
	if yes:
		for gu in _side_units(main, pid):
			_before[(gu as GameUnit).unit_id] = main.solo_controller.unit_centre(gu)
		main._solo_show_toast("P%d: move one unit, then press Start." % pid)
	else:
		_turns = _turns.filter(func(p: int) -> bool: return p != pid)   # a side that passes is done
		_log(main, "%s: P%d passes" % [CARD, pid])
		if _turns.is_empty():
			main._solo_show_toast("Press Start again.")
		else:
			_ask(main)   # the next side answers right away


## The core's verdict on what the side on turn moved (false = refused, the start stays closed).
func _settle(main: Node) -> bool:
	var pid: int = _turns[0]
	var moved := {}
	for gu: GameUnit in _side_units(main, pid):
		var was: Variant = _before.get(gu.unit_id)
		if was != null and (main.solo_controller.unit_centre(gu) as Vector3).distance_to(was) > MOVED_M:
			moved[gu.unit_id] = gu
	var verdict: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("redeploy_move",
		PackedStringArray(moved.keys()), PackedStringArray(_moved.keys()))
	if not bool(verdict["ok"]):
		main._solo_show_toast("%s: %s, then press Start." % [CARD, verdict["reason"]])
		return false
	_before.clear()
	if str(verdict["unit"]).is_empty():
		return true   # nothing moved: ask again (the side may pass)
	var unit := moved[str(verdict["unit"])] as GameUnit
	_moved[unit.unit_id] = true
	_turns.pop_front()
	_log(main, "%s: P%d removes %s and deploys it again — %s" % [CARD, pid, unit.get_name(),
		OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))])
	return true


func _log(main: Node, line: String) -> void:
	if main.battle_log != null:
		main.battle_log.log_event(BattleLog.Category.GENERAL, line, false)
