class_name SecondWindPrompt
extends RefCounted
## Second Wind (Inquisitorial Agent / Martial Prowess) for a PLAYER. The book lets a unit activate again although it
## already activated this round, in place of another one, so a player has two doors: "Second Wind" on a spent carrier's
## ring on their own turn (`restart`), and a question at the point the round would close (`offer`), since the round
## would otherwise end by itself. The rules core judges both (`second_wind_pool`); the table only asks and shows.
## Online rooms are not asked yet (the other table cannot answer).

const USED_LINE := "%s: %s activates a SECOND time this round (once per game — fatigue cleared)"

const CARD_NAME := "SecondWindCard"


## Asks each seat of `seats` that has an open pool, before the round closes. Returns the seat that took a second
## activation, 0 when none did, -1 when a question is already open (the round must not close under it).
static func offer(main: Node, seats: Array) -> int:
	if _is_asking(main):
		return -1
	var sc: SoloController = main.solo_controller
	if sc == null or main._online_turn_room():
		return 0
	var round_no: int = sc.army_manager.current_round
	var declined: Dictionary = sc.army_manager.rule_state.get_or_add("second_wind_declined", {})
	for seat: int in seats:
		if int(declined.get(str(seat), -1)) == round_no:
			continue
		var units := sc.second_wind_eligible(seat)
		if units.is_empty():
			continue
		var card := PromptCard.new("Second Wind — P%d" % seat, "The round is about to end. One unit may activate again "
			+ "(once per game; it stops being Fatigued).", "", "Not this round")
		card.cancel_value = -1
		for i in units.size():
			card.add_action("Activate %s again" % units[i].get_name(), i)
		var picked: int = await _answer(main, card, -1)
		if picked >= 0 and picked < units.size() and _spend(main, units[picked]):
			return seat
		declined[str(seat)] = round_no
		main._log_rule_event(BattleLog.Category.GENERAL,
			"P%d keeps Second Wind: no second activation this round" % seat, true)
	return 0


## The ring's "Second Wind" on a spent carrier: on its side's own turn, after a confirmation.
static func restart(main: Node, unit: GameUnit) -> void:
	var sc: SoloController = main.solo_controller
	if sc == null or unit == null or _is_asking(main) or not main.second_wind_offered(unit):
		return
	var host: GameUnit = main._solo_combat_unit(unit)
	var seat := int(host.unit_properties.get("player_id", 0))
	var why: String = main.hotseat_turn_refusal(seat)
	if why.is_empty() and (main._solo_ai_busy or CoreActivation.open_unit_name(main, null) != ""):
		why = "%s cannot use Second Wind right now — finish the running activation first" % host.get_name()
	if why.is_empty() and not sc.second_wind_eligible(seat).has(host):
		why = "%s cannot use Second Wind now (once per game, at most a third of the carriers per round)" % host.get_name()
	if not why.is_empty():
		main._log_rule_event(BattleLog.Category.GENERAL, why, true)
		main._solo_show_toast(why)
		return
	var card := PromptCard.new("Second Wind", "Activate %s again? This is its once-per-game Second Wind: it stops being "
		% host.get_name() + "Fatigued.", "Activate again", "Cancel")
	if bool(await _answer(main, card, false)):
		_spend(main, host)


## Is a Second Wind question already on this table? Read off the table itself, so a scene that goes away with its
## card takes the answer with it.
static func _is_asking(main: Node) -> bool:
	var card := main.get_node_or_null(CARD_NAME)
	return card != null and not card.is_queued_for_deletion()


static func _answer(main: Node, card: PromptCard, unanswered: Variant) -> Variant:
	card.name = CARD_NAME
	main.add_child(card)
	return await card.answer(unanswered)


## Books the once-per-game use (`SoloController.spend_second_wind`), opens the unit and its joined heroes again, and names
## the rule in the battle log.
static func _spend(main: Node, unit: GameUnit) -> bool:
	var rule: String = main.solo_controller.spend_second_wind(unit)
	if rule.is_empty():
		return false
	unit.deactivate()
	CoreActivation.forget_activation(main, unit)
	for hero in unit.get_attached_heroes():
		hero.is_fatigued = false
	if main.radial_menu_controller != null:
		main.radial_menu_controller._update_activated_markers(unit)
	main._log_rule_event(BattleLog.Category.GENERAL, USED_LINE % [rule, unit.get_name()], true)
	return true
