class_name SecondWindPrompt
extends RefCounted
## Second Wind (Inquisitorial Agent / Martial Prowess) for a PLAYER. The book lets a unit activate again although it
## already activated this round, in place of another one, so a player has two doors: "Second Wind" on a spent carrier's
## ring on their own turn (`restart`), and a question at the point the round would close (`offer`), since the round
## would otherwise end by itself. The rules core judges both (`second_wind_pool`); the table only asks and shows.
## Online the host asks each seat in the same order (the guest's on the guest's screen), judges and books every spend;
## the guest asks, answers and mirrors what the host booked (`on_command`).

const USED_LINE := "%s: %s activates a SECOND time this round (once per game — fatigue cleared)"

const CARD_NAME := "SecondWindCard"
const RING := "ring"   # a card the ring opened, not the round's end
## The card was taken away (timeout, new round, cleared table, lost connection): nothing is answered.
const CLOSED := "closed"
## A question at a round's end was asked and answered, and nobody acts again for it: the table may have changed under it.
const ASKED := -2

## The table whose round's end waits for the ring's question or asks in ReinforcementPrompt: a second end of the round stops at it.
static var round_end: Array = []


## Asks the first seat of `seats` that has an open pool and has not declined yet, before the round closes. Returns the seat that
## took a second activation, ASKED when it took none, 0 when nobody is to be asked, -1 when the round must not close here (its
## end is asking already, or the table or the round is gone). An open question of the ring is waited for.
static func offer(main: Node, seats: Array) -> int:
	var table: Array = [main.get_instance_id(), main._table_generation]
	if round_end == table or main._solo_leaving or (_is_asking(main) and not _ring_asks(main)):
		return -1
	var round_no: int = main.opr_army_manager.current_round
	if _ring_asks(main):
		round_end = table
		while _ring_asks(main) and stands(main, table, round_no):
			await main.create_tween().tween_interval(0.1).finished
		return let_go(main, table, round_no)
	var sc: SoloController = main.solo_controller
	if sc == null or not main._turn_is_host():
		return 0
	var declined: Dictionary = sc.army_manager.rule_state.get_or_add("second_wind_declined", {})
	for seat: int in seats:
		if int(declined.get(str(seat), -1)) == round_no:
			continue
		var units := sc.second_wind_eligible(seat)
		if units.is_empty():
			continue
		var picked: String = await CoreActivation.followed_up(_ask.bind(main, seat, units, round_no))
		if picked == CLOSED or not stands(main, table, round_no):
			return -1
		var unit: GameUnit = sc.army_manager.game_units.get(picked)
		if units.has(unit) and _spend(main, unit):
			return seat
		declined[str(seat)] = round_no
		main._log_rule_event(BattleLog.Category.GENERAL,
			"P%d keeps Second Wind: no second activation this round" % seat, true)
		return ASKED
	return 0


## Is it still the table and the round the question was asked in? A table that is being left counts as gone.
static func stands(main: Node, table: Array, round_no: int) -> bool:
	return not main._solo_leaving and main._table_generation == table[1] and main.opr_army_manager.current_round == round_no


## The round's end has its answer. ASKED: it looks at the whole table again. -1: there is nothing left to close.
static func let_go(main: Node, table: Array, round_no: int) -> int:
	if round_end == table:
		round_end = []
	return ASKED if stands(main, table, round_no) else -1


static func _online_room(main: Node) -> bool:
	return main._online_turn_room() or main._online_ai_room()


## The seat's pick (a unit id, "" = none): the card here, or on the other screen when the seat sits there, bounded
## like the online Ambush ask.
static func _ask(main: Node, seat: int, units: Array[GameUnit], round_no: int) -> String:
	if not _online_room(main) or seat == main._local_slot():
		return await _card(main, seat, units)
	var peer: int = main._solo_peer_for_slot(seat)
	if peer == 0:
		return ""
	main.second_wind_wait = {"slot": seat, "round": round_no}
	main.network_manager.send_command("second_wind_request", {"slot": seat, "round": round_no,
		"units": units.map(func(u: GameUnit) -> String: return u.unit_id)}, peer)
	main._log_rule_event(BattleLog.Category.GENERAL, "Waiting for P%d — Second Wind" % seat, true)
	var waited := 0.0
	while not main.second_wind_wait.has("unit_id") and waited < main._ambush_turn_timeout_s \
			and main._solo_peer_for_slot(seat) == peer and main.opr_army_manager.current_round == round_no:
		await main.create_tween().tween_interval(0.1).finished   # bound to the table: a torn-down scene drops the wait
		waited += 0.1
	var reply: Dictionary = main.second_wind_wait
	main.second_wind_wait = {}
	if main._solo_leaving:
		return CLOSED   # the table goes before the answer has come: nobody declined
	if reply.has("unit_id"):
		return str(reply.unit_id)
	main.network_manager.send_command("second_wind_close", {}, peer)
	main._log_rule_event(BattleLog.Category.GENERAL, "P%d Second Wind: no answer — skipped" % seat, true)
	return ""


static func _card(main: Node, seat: int, units: Array[GameUnit]) -> String:
	var card := PromptCard.new("Second Wind — P%d" % seat, "The round is about to end. One unit may activate again "
		+ "(once per game; it stops being Fatigued).", "", "Not this round")
	card.cancel_value = ""
	for unit in units:
		card.add_action("Activate %s again" % unit.get_name(), unit.unit_id)
	return await _answer(main, card, CLOSED)


## The other machine's messages (`main._on_network_command`).
static func on_command(main: Node, type: String, p: Dictionary, from_peer: int) -> void:
	if not _online_room(main):
		return
	var unit: GameUnit = main.opr_army_manager.game_units.get(str(p.get("unit_id", "")))
	if not main._turn_is_host():
		if from_peer != 1:
			return
		if type == "second_wind_request":
			_answer_host(main, p)
		elif type == "second_wind_close":
			close(main)
		elif type == "second_wind_spent" and unit != null:
			_mirror(main, unit, p)
		return
	var slot: int = main._slot_for_peer(from_peer)
	if type == "second_wind_done":
		if int(main.second_wind_wait.get("slot", 0)) == slot and int(main.second_wind_wait.get("round", 0)) == int(p.get("round", -1)):
			main.second_wind_wait["unit_id"] = str(p.get("unit_id", ""))
		else:
			main._log_rule_event(BattleLog.Category.GENERAL, "P%d answered Second Wind too late — refused" % slot, true)
	elif type == "second_wind_ask" and unit != null and int(unit.unit_properties.get("player_id", 0)) == slot:
		main._ensure_solo_controller()
		var why := _refusal(main, unit, true)
		if why.is_empty():
			_spend(main, unit)
		else:
			main._log_rule_event(BattleLog.Category.GENERAL, why, true)


## Guest: the host asks this seat.
static func _answer_host(main: Node, p: Dictionary) -> void:
	var slot := int(p.get("slot", 0))
	var units: Array[GameUnit] = []
	units.assign(main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool: return u.unit_id in p.get("units", [])))
	if slot != main._local_slot() or units.is_empty():
		return
	close(main)   # the guest's own ring confirmation gives way to the host's question
	var picked := await _card(main, slot, units)
	if picked != CLOSED:
		main.network_manager.send_command("second_wind_done", {"round": int(p.get("round", 0)), "unit_id": picked}, 1)


## The table moved on: an open Second Wind card and ring go, unanswered.
static func close(main: Node) -> void:
	var card := main.get_node_or_null(CARD_NAME) as PromptCard
	if card != null:
		card.resolve(CLOSED)
		card.name = CARD_NAME + "Closed"   # it stays in the tree while it fades: free the name for a next card
	# A host still waiting for the guest gives up without closing the round: its table moved on.
	main.second_wind_wait = {"unit_id": CLOSED} if main.second_wind_wait.has("slot") else {}
	if main.radial_menu_controller != null and main.radial_menu_controller.radial_menu != null:
		main.radial_menu_controller.radial_menu.close()


## Whose rule the ring asks for: the unit's, or its living joined Hero's when that is all that is left (the core judges it so).
static func carrier(main: Node, unit: GameUnit) -> GameUnit:
	var host: GameUnit = main._solo_combat_unit(unit)
	if host != null and host.is_destroyed():
		for hero: GameUnit in host.get_attached_heroes():
			if not hero.is_destroyed():
				return hero
	return host


## The ring's "Second Wind" on a spent carrier: on its side's own turn, after a confirmation. A guest's is judged by
## the host.
static func restart(main: Node, unit: GameUnit) -> void:
	if main.solo_controller == null or unit == null or _is_asking(main) or not main.second_wind_offered(unit):
		return
	var host := carrier(main, unit)
	var guest: bool = _online_room(main) and not main._turn_is_host()
	var why := _refusal(main, host, not guest)
	if not why.is_empty():
		main._log_rule_event(BattleLog.Category.GENERAL, why, true)
		main._solo_show_toast(why)
		return
	var card := PromptCard.new("Second Wind", "Activate %s again? This is its once-per-game Second Wind: it stops being "
		% host.get_name() + "Fatigued.", "Activate again", "Cancel")
	card.set_meta(RING, true)
	var yes: Variant = await _answer(main, card, false)
	if not (yes is bool and yes):
		return
	if guest:
		main.network_manager.send_command("second_wind_ask", {"unit_id": host.unit_id}, 1)
	else:
		_spend(main, host)


## Why `unit` may not use Second Wind now ("" = it may). `judge_pool`: the core's pool, which only the host holds online.
static func _refusal(main: Node, unit: GameUnit, judge_pool: bool) -> String:
	var seat := int(unit.unit_properties.get("player_id", 0))
	var why: String = main.hotseat_turn_refusal(seat)
	if why.is_empty() and (main._solo_ai_busy or CoreActivation.open_unit_name(main, null) != ""):
		why = "%s cannot use Second Wind right now — finish the running activation first" % unit.get_name()
	if why.is_empty() and judge_pool and not main.solo_controller.second_wind_eligible(seat).has(unit):
		why = "%s cannot use Second Wind now (once per game, at most a third of the carriers per round)" % unit.get_name()
	return why


## Is a Second Wind question already open — a card on this table, or one the host waits for? The card is read off the
## table itself, so a scene that goes away with it takes the answer with it.
static func _is_asking(main: Node) -> bool:
	var card := main.get_node_or_null(CARD_NAME)
	return (card != null and not card.is_queued_for_deletion()) or not main.second_wind_wait.is_empty()


static func _ring_asks(main: Node) -> bool:
	var card := main.get_node_or_null(CARD_NAME)
	return card != null and not card.is_queued_for_deletion() and card.has_meta(RING)


static func _answer(main: Node, card: PromptCard, unanswered: Variant) -> Variant:
	var before := main.get_node_or_null(CARD_NAME)
	if before != null:
		before.name = CARD_NAME + "Closed"   # answered, and in the tree until this frame ends: the next card needs the name
	card.name = CARD_NAME
	main.add_child(card)
	return await card.answer(unanswered)


## Books the once-per-game use (`SoloController.spend_second_wind`), opens the unit again, names the rule in the battle
## log and, online, sends the guest what was booked.
static func _spend(main: Node, unit: GameUnit) -> bool:
	var rule: String = main.solo_controller.spend_second_wind(unit)
	if rule.is_empty():
		return false
	reopen(main, unit)
	main._log_rule_event(BattleLog.Category.GENERAL, USED_LINE % [rule, unit.get_name()], true)
	if _online_room(main):
		main.network_manager.send_command("second_wind_spent", {"unit_id": unit.unit_id,
			"uses": main.opr_army_manager.rule_state.get("second_wind_round_uses", {})}, 0)
	return true


## Guest: book what the host booked. Only an increase for the current round's acting seat reopens, so a duplicate
## or late frame is harmless and a single-seat AI update merges without dropping another seat's count.
static func _mirror(main: Node, unit: GameUnit, p: Dictionary) -> void:
	var incoming: Dictionary = p.get("uses", {}) as Dictionary
	var key := "%d:%d" % [main.opr_army_manager.current_round, int(unit.unit_properties.get("player_id", 0))]
	var uses: Dictionary = main.opr_army_manager.rule_state.get_or_add("second_wind_round_uses", {})
	if int(incoming.get(key, 0)) <= int(uses.get(key, 0)):
		return
	uses.merge(incoming, true)
	unit.unit_properties["second_wind_used"] = true
	unit.is_fatigued = false
	reopen(main, unit)


## The unit and its joined heroes stand open and rested again, a player's and the computer's. An activation of a Hero alone starts its
## empty unit.
static func reopen(main: Node, unit: GameUnit) -> void:
	unit = main._solo_combat_unit(unit)
	unit.deactivate()
	CoreActivation.forget_activation(main, unit)
	for hero in unit.get_attached_heroes():
		hero.is_fatigued = false
	if main.radial_menu_controller != null:
		for member: GameUnit in [unit] + unit.get_attached_heroes():   # a Hero alone carries the unit's tokens
			main.radial_menu_controller._update_activated_markers(member)
			main.radial_menu_controller._update_fatigued_markers(member)
