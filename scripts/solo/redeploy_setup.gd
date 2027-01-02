extends RefCounted
## Re-Deployment with two humans (at one table or online) or a player against the computer (3.6.1 army books). The rules core names the sides still to answer
## (`redeploy_turns`) and judges what the side on turn moved (`redeploy_move`); this only asks, shows and hands over. The
## deployment gate keeps the start closed meanwhile; the new spot's zone gets the hand-placement warning of any deployment.

const CARD := "Re-Deployment"
const MOVED_M := 0.01   # a unit counts as moved beyond this: a click or a settle is no new placement

var _turns: Array = []   # player ids still to answer: the core's list minus the answers
var _answers: Array = []   # [player id, unit_id] per answer in order; unit_id "" = that side passed
var _asking := false
var _before: Dictionary = {}   # unit_id -> centre while the side on turn moves a unit
var _round := 0   # bumped by reset: a card answered for an older deployment is ignored
var _coop := {}   # online co-op question: {seat, ask, unit, start, passed, last}


## The table is sorted: the open card closes without an answer and a pending move is dropped; the answers
## already given and the turns stay.
func put_off(main: Node) -> void:
	_round += 1
	_asking = false
	_before.clear()
	for card in main.get_children():
		if card is PromptCard and (card as PromptCard).title == CARD:
			(card as PromptCard).resolve(false)


## A new deployment or a loaded table: the open card closes and nothing stays pending.
func reset(main: Node) -> void:
	put_off(main)
	_turns.clear()
	_answers.clear()
	_coop.clear()
	if main.solo_controller != null: main.solo_controller.redeploy_stays.clear()


## True = the start stays closed. `slot` is this machine's player online (-1 = both at one screen): the core lists the same
## turns on both machines, the side on turn gets the card here, the other waits.
func refuses_start(main: Node, slot: int = -1) -> bool:
	_build(main)
	if _asking or (not _before.is_empty() and not _settle(main)):
		return true
	_computer_turns(main)
	skip_gone(main)
	if _turns.is_empty():
		main.solo_controller._redeploy_done = true   # answered at this gate: no second pass at the start
		return false
	var my_side: int = main.side_for_slot(slot) if slot > 0 else slot
	if my_side > 0 and (int(_turns[0]) != my_side or not _all_down(main)):   # the books: after all units are deployed
		if main.is_coop_table() and int(_turns[0]) == my_side:
			main._solo_show_toast("%s: every unit must be on the table first." % CARD)
		else:
			var wait_side: int = int(_turns[0]) if int(_turns[0]) != my_side else 3 - my_side
			var who: String = TeamSides.word(wait_side) if main.is_coop_table() else ("P%d" % wait_side)
			main._solo_show_toast("%s: waiting for %s." % [CARD, who])
		return true
	_ask(main)
	return true


## The core lists the turns from the carriers on the table now (an army placed late counts too) and who opens;
## the answers given so far are taken off again.
func _build(main: Node) -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var sides := PackedInt64Array()
	var caps := PackedInt64Array()
	for gu: GameUnit in main.opr_army_manager.get_all_game_units():
		if gu == null or gu.get_alive_count() == 0 or (gu.has_method("is_attached") and gu.is_attached()):
			continue
		var facts: Dictionary = core.call("redeploy_unit_facts", BattleSim._unit_profile(gu), AiActRecorder.rules_epoch)
		if int(facts["hero_index"]) >= 0:
			sides.append(main.side_for_slot(int(gu.unit_properties.get("player_id", 0))))
			caps.append(int(facts["max_units"]))
	var first: int = main._hotseat_side_on_turn()   # two humans: who activates next opens
	if not main.solo_ai_slots.is_empty():   # against the computer: the deployment's roll-off winner, as the core says
		var solo: SoloController = main.solo_controller
		first = int(core.call("redeploy_first_side", main.side_for_slot(solo.ai_slot) if bool(main._solo_deploy_fsm.get("winner_is_ai", true)) else main.side_for_slot(solo.human_slot)))
	var used := PackedInt64Array()
	var passed := PackedInt64Array()
	for a in _answers:
		if str(a[1]).is_empty():
			passed.append(int(a[0]))
		else:
			used.append(int(a[0]))
	_turns = Array(core.call("redeploy_turns", sides, caps, first, used, passed))


func _take(main: Node, pid: int, unit_id: String) -> void:
	_answers.append([pid, unit_id])
	_build(main)


## unit_id -> true of every unit deployed again.
func _done() -> Dictionary:
	var out := {}
	for a in _answers:
		if not str(a[1]).is_empty():
			out[str(a[1])] = true
	return out


## Both armies are on the table: two sides have units and none waits on a tray.
func _all_down(main: Node) -> bool:
	var sides := {}
	for gu: GameUnit in main.opr_army_manager.get_all_game_units():
		sides[main.side_for_slot(int(gu.unit_properties.get("player_id", 0)))] = true
	return sides.size() > 1 and main._units_still_on_tray(-1).is_empty()


## The answers ride the host's table push, so a player who joins again asks the same questions as the host.
func snapshot() -> Array:
	return _answers.duplicate(true)


func restore(answers: Array) -> void:
	_answers = answers.duplicate(true)


## One answer of the side on turn (a pass, or a unit deployed again): applied, logged and told to the other machine.
func _answer(main: Node, pid: int, unit_id: String) -> void:
	main.answer_stands()
	_apply(main, pid, unit_id)
	if main.network_manager != null and main.network_manager.is_multiplayer_active():
		main.network_manager.send_command("redeploy_step", {"pid": pid, "unit": unit_id})
		if main.has_method("_broadcast_coop_room_state"): main._broadcast_coop_room_state()


func skip_gone(main: Node) -> void:
	var net: Node = main.network_manager
	if net == null or not net.is_multiplayer_active() or not net.is_host: return
	var live: Array = net.peer_to_slot.values() + net.seats_away.keys()
	while not _turns.is_empty() and not live.any(func(s: Variant) -> bool: return not main.solo_ai_slots.has(int(s)) and main.side_for_slot(int(s)) == int(_turns[0])):
		var gone: int = _turns[0]
		_apply(main, gone, "")
		net.send_command("redeploy_step", {"pid": gone, "unit": ""})
		_computer_turns(main)


## The other machine's answer: only from that player's own peer and only about his own unit. The waiting side is told.
func apply_remote(main: Node, payload: Dictionary, from_peer: int) -> void:
	var pid := int(payload.get("pid", 0))
	var unit_id := str(payload.get("unit", ""))
	var sender := int(main.network_manager.peer_to_slot.get(from_peer, 1 if from_peer == 1 else 0))
	var unit := main.opr_army_manager.game_units.get(unit_id) as GameUnit
	if (not (from_peer == 1 and unit_id.is_empty() and pid != main.side_for_slot(int(main.network_manager.get_my_player_slot()))) and main.side_for_slot(sender) != pid) or (not unit_id.is_empty() and (unit == null or main.side_for_slot(int(unit.unit_properties.get("player_id", 0))) != pid)):
		push_warning("[Network] Dropped a Re-Deployment answer from peer %d for player %d" % [from_peer, pid])
		return
	if _answers.has([pid, unit_id]): return   # delivered twice: a unit is deployed again once, a side passes once
	_build(main)
	_apply(main, pid, unit_id)
	if not main.network_manager.is_local_ready():
		if _turns.is_empty():
			main._solo_show_toast("%s is done, press Ready." % CARD)
		elif int(_turns[0]) == main.side_for_slot(int(main.network_manager.get_my_player_slot())):
			main._solo_show_toast("%s: your turn, press Ready." % CARD)


func _apply(main: Node, pid: int, unit_id: String) -> void:
	_take(main, pid, unit_id)
	var unit := main.opr_army_manager.game_units.get(unit_id) as GameUnit
	var who: String = TeamSides.word(pid) if main.is_coop_table() else ("P%d" % pid)
	var seat: int = int(unit.unit_properties.get("player_id", pid)) if unit != null else pid
	var line := "%s: %s passes" % [CARD, who] if unit == null else "%s: P%d removes %s and deploys it again — %s" % [CARD, seat,
		unit.get_name(), OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))]
	main.battle_log.log_event(BattleLog.Category.GENERAL, line, false)


## The battle began while the computer still had units queued: a player holding the rule is told, never skipped in silence.
func skipped(main: Node) -> void:
	_build(main)
	if _turns.any(func(p: int) -> bool: return not main.solo_ai_slots.keys().any(func(s: Variant) -> bool: return main.side_for_slot(int(s)) == p)):
		main.battle_log.log_event(BattleLog.Category.GENERAL, "%s was not offered: the battle has started" % CARD, false)


## While the computer's side is up, it places one unit through the rules core, or is done when nothing is worth moving.
func _computer_turns(main: Node) -> void:
	while not _turns.is_empty() and main.solo_ai_slots.keys().any(func(s: Variant) -> bool: return main.side_for_slot(int(s)) == int(_turns[0])):
		var pid: int = _turns[0]
		var moved: Array = main.solo_controller.redeployment_pass(pid, 1, _done())
		if moved.is_empty():
			_take(main, pid, "")
		else:
			var unit := moved[0]["unit"] as GameUnit
			_take(main, pid, unit.unit_id)
			main._log_rule_event(BattleLog.Category.MOVEMENT, "%s: %s is removed and deployed again (%.1f\" nearer a marker) — %s" % [CARD,
				unit.get_name(), float(moved[0]["gain_in"]), OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))], true)
		if not _turns.has(pid):   # its last word (a Pass, or its turns used up): nothing stays pending for a save to lose
			while not main.solo_controller.redeploy_stays.is_empty(): main.solo_controller.record_decision(main.solo_controller.redeploy_stays.pop_front())


## The button that goes on: "Ready" in a room, "Start" (Start Game) at one screen or against the computer.
func _button(main: Node) -> String:
	return "Ready" if main.network_manager != null and main.network_manager.is_multiplayer_active() else "Start"


## unit_id -> [unit, centre] of the side's units on the table (a joined Hero rides its unit). A unit
## standing on the table counts even while a guest's copy still carries the host's Ambush mark; a mission
## reserve keeps its mark and is no candidate.
func _units(main: Node, pid: int, seat := 0) -> Dictionary:
	var out := {}
	for gu: GameUnit in main.opr_army_manager.get_all_game_units():
		if gu != null and main.side_for_slot(int(gu.unit_properties.get("player_id", 0))) == pid \
				and (seat <= 0 or int(gu.unit_properties.get("player_id", 0)) == seat) \
				and gu.get_alive_count() > 0 and not bool(gu.unit_properties.get("mission_reserve", false)) \
				and not (gu.has_method("is_attached") and gu.is_attached()) and not main._unit_is_off_table(gu, main._table_rect()):
			out[gu.unit_id] = [gu, main.solo_controller.unit_centre(gu)]
	return out


func _ask(main: Node) -> void:
	_asking = true
	var at := _round
	var pid: int = _turns[0]
	var who: String = ("NACHTMAHR" if pid == 2 else "Your side") if main.is_coop_table() else ("P%d" % pid)
	var yes: bool = await main._solo_ask(CARD, "%s: you may remove one unit from the table and deploy it again (%d left for you)." % [
		who, _turns.count(pid)], "Redeploy a unit", "Pass")
	if at != _round:
		return
	_asking = false
	if yes:
		_before = _units(main, pid)
		main._solo_show_toast("%s: drag one unit to its new place, then press %s." % [who, _button(main)])
		return
	_answer(main, pid, "")
	_computer_turns(main)
	if not _turns.is_empty() and (main.network_manager == null or not main.network_manager.is_multiplayer_active()):
		_ask(main)
	else:
		main._solo_show_toast("Press %s again." % _button(main))


## The core's verdict on what the side on turn moved (false = refused, the start stays closed).
func _settle(main: Node) -> bool:
	var pid: int = _turns[0]
	var now := _units(main, pid)
	var moved: Array = _before.keys().filter(func(id: String) -> bool:   # on the plane: a figure still falling stands where it lands
		return now.has(id) and ((now[id][1] - _before[id][1]) * Vector3(1, 0, 1)).length() > MOVED_M)
	var verdict: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("redeploy_move",
		PackedStringArray(moved), PackedStringArray(_done().keys()))
	if not bool(verdict["ok"]):
		main._solo_show_toast("%s: %s, then press %s." % [CARD, verdict["reason"], _button(main)])
		return false
	_before = {}
	if str(verdict["unit"]).is_empty():
		return true   # nothing moved: ask again, the side may pass
	var unit := now[str(verdict["unit"])][0] as GameUnit
	_answer(main, pid, unit.unit_id)
	return true


## The host's question as the room hears it ({} = none).
func coop_state() -> Dictionary:
	return _coop.duplicate(true)


## The question as the host's room state carries it; no dictionary is no question. A start that does not fit the unit's
## pieces is no start.
func restore_coop(main: Node, state: Variant) -> void:
	var prev := [int(_coop.get("seat", 0)), int(_coop.get("ask", 0)), str(_coop.get("unit", ""))]
	_coop = (state as Dictionary).duplicate(true) if state is Dictionary else {}
	_coop_sound(main)
	if prev != [int(_coop.get("seat", 0)), int(_coop.get("ask", 0)), str(_coop.get("unit", ""))]:
		_coop_changed(main, str(prev[2]))


## The question changed: a hand that is already moving what it now refuses puts it back, and no Undo reaches behind it.
func _coop_changed(main: Node, prev_unit: String) -> void:
	var om: Node = main.object_manager
	if not str(coop_refusal(main, om.held_pieces(), true)).is_empty():
		om.put_down(true)
	_coop_expire_undo(main, prev_unit)


## The question's line for the guided strip: `text` for a table that waits, `own_text` for the seat on turn.
func coop_prompt(main: Node) -> Dictionary:
	var seat := int(_coop.get("seat", 0))
	if seat <= 0:
		return {}
	var gu := main.opr_army_manager.game_units.get(str(_coop.get("unit", ""))) as GameUnit
	var own := ("%s is chosen. Move it now, then press Ready." % gu.get_name()) if gu != null \
		else "%s: your turn — drag one unit and press Ready, or Pass." % CARD
	return {"redeploy_seat": seat, "text": "%s: waiting for P%d." % [CARD, seat], "own_text": own}


## True = a drag of `objs` has to choose the unit first: a question is open and they are not this seat's unit in hand.
func coop_needs_pick(main: Node, objs: Array) -> bool:
	var seat := int(_coop.get("seat", 0))
	if seat <= 0 or not main._online_ai_room():
		return false
	var units := _coop_units_in(main, objs)
	if units.is_empty():
		return false
	return not (units.size() == 1 and (units[0] as GameUnit).unit_id == str(_coop.get("unit", "")) and seat == main._deploy_local_press_seat())


## The drag that chooses: the host keeps where the unit stood, and a unit chosen before goes back there first. False = no drag.
func coop_pick(main: Node, objs: Array) -> bool:
	var why := coop_refusal(main, objs)
	if not why.is_empty():
		main._solo_show_toast(why)
		return false
	if int(_coop.get("seat", 0)) <= 0 or not main._turn_is_host():   # the press outlived its question: nothing to choose
		return false
	var gu: GameUnit = _coop_units_in(main, objs)[0]
	var om: Node = main.object_manager
	var ps := _coop_pieces(gu)
	if ps.is_empty() or is_instance_valid(RegimentTray.walking_charge) or ps.values().any(om.piece_in_motion):
		return false
	var prev_uid := str(_coop.get("unit", ""))
	if not prev_uid.is_empty():
		var prev_ps := _coop_pieces(main.opr_army_manager.game_units.get(prev_uid) as GameUnit)
		for n in prev_ps.values():
			om.finish_lowering(n)
		if prev_ps.values().any(om.piece_in_motion):
			return false
		if not _coop_back(main):
			var held := main.opr_army_manager.game_units.get(prev_uid) as GameUnit
			main._solo_show_toast("%s: %s cannot go back, its old place is taken. Press Ready or Pass." % [CARD, held.get_name()])
			return false
	var start := {}
	for k: String in ps:
		var n: Node3D = ps[k]
		var r: Array = om.read_at_rest(func() -> Array: return [n.global_position, n.rotation.y])
		start[k] = [r[0].x, r[0].y, r[0].z, r[1]]
	_coop["unit"] = gu.unit_id
	_coop["start"] = start
	_coop["from"] = (gu.unit_properties.get(main._vanguard.FROM, []) as Array).duplicate(true)   # a drop moves its Vanguard origin
	_coop_expire_undo(main, prev_uid, gu.unit_id)
	main._sync_coop_redeploy_panel()
	main._broadcast_coop_room_state()
	return true


## Online co-op with a question open: only the seat asked moves, and only the unit in its hand ("" = nothing against it).
func coop_refusal(main: Node, objs: Array, need_chosen := false) -> String:
	var seat := int(_coop.get("seat", 0))
	if seat <= 0 or not main._online_ai_room():
		return ""
	var units := _coop_units_in(main, objs)
	if units.is_empty():
		return ""
	if int(main._deploy_local_press_seat()) != seat:
		return "%s: waiting for P%d." % [CARD, seat]
	if units.size() > 1:
		return "%s: move only one unit at a time." % CARD
	var gu: GameUnit = units[0]
	if int(gu.unit_properties.get("player_id", 0)) != seat:
		return "%s: move only P%d's own unit." % [CARD, seat]
	var in_hand := gu.unit_id == str(_coop.get("unit", ""))   # it stays in the hand wherever it was put down
	if not in_hand and (_done().has(gu.unit_id) or not _units(main, 1, seat).has(gu.unit_id)):
		return "%s: %s cannot be redeployed." % [CARD, gu.get_name()]
	if need_chosen and not in_hand:
		return "%s: drag one unit first." % CARD
	return ""


func _coop_units_in(main: Node, objs: Array) -> Array:
	var out: Array = []
	for o in objs:
		var gu := UnitUtils.get_game_unit(o) if o is Node3D else (o as GameUnit)
		var host: GameUnit = main._solo_combat_unit(gu) if gu != null else null
		if host != null and not out.has(host):
			out.append(host)
	return out


## The pieces a start place is kept for: the block's tray, else each model by its network id.
func _coop_pieces(gu: GameUnit) -> Dictionary:
	var out := {}
	if gu == null or gu.get_alive_count() <= 0:
		return out
	var ms := gu.get_alive_models_with_attached()
	for t in RegimentTray.trays_of(ms):
		out["tray"] = t
	for m: ModelInstance in ms:
		if is_instance_valid(m.node) and not m.node.get_parent() is RegimentTray and m.node.has_meta("network_id"):
			out[str(int(m.node.get_meta("network_id")))] = m.node
	return out


## A table loaded without its room: the unit in hand goes back and the question is dropped.
func coop_drop(main: Node) -> void:
	_coop_back(main)
	_coop.clear()


## The unit in hand goes back to where it stood, on every table. False = that place is taken now, and nothing moves.
func _coop_back(main: Node) -> bool:
	if not _coop_sound(main):
		return true
	var gu := main.opr_army_manager.game_units.get(str(_coop.get("unit", ""))) as GameUnit
	var ps := _coop_pieces(gu)
	var stood := {}
	for k: String in ps:
		var r: Array = _coop["start"][k]
		stood[ps[k]] = [Vector3(r[0], r[1], r[2]), float(r[3])]
	if _coop_place_taken(main, gu, stood):
		return false
	main.object_manager.put_back(stood, true, true)
	var from: Array = _coop.get("from", [])
	main._sync_unit_property(gu, main._vanguard.FROM, null if from.is_empty() else from.duplicate(true))
	return true


## The judge of a drop (`DeployRest`), asked while the unit stands on its old place for a moment.
func _coop_place_taken(main: Node, gu: GameUnit, stood: Dictionary) -> bool:
	var now := {}
	for n: Node3D in stood:
		now[n] = [n.global_position, n.rotation.y]
		n.global_position = stood[n][0]
		n.rotation.y = stood[n][1]
	var models := gu.get_alive_models_with_attached()
	var bad := DeployRest.breaks(main, models)
	for n: Node3D in now:
		n.global_position = now[n][0]
		n.rotation.y = now[n][1]
	return models.any(bad.has)


## True = the stored start fits every piece of the unit in hand; else the hand is empty and nothing is put back.
func _coop_sound(main: Node) -> bool:
	if _coop.is_empty():
		return false
	var uid := str(_coop.get("unit", ""))
	var gu := main.opr_army_manager.game_units.get(uid) as GameUnit
	var ps := _coop_pieces(gu)
	var from: Variant = _coop.get("from", [])
	var st: Variant = _coop.get("start")
	var ok: bool = not uid.is_empty() and st is Dictionary and not ps.is_empty() and (st as Dictionary).size() == ps.size() \
		and ps.keys().all(func(k: String) -> bool:
			var r: Variant = (st as Dictionary).get(k)
			return r is Array and (r as Array).size() == 4 and (r as Array).all(func(v: Variant) -> bool: return v is float or v is int)) \
		and int(gu.unit_properties.get("player_id", 0)) == int(_coop.get("seat", 0)) \
		and from is Array and (from as Array).all(func(p: Variant) -> bool:   # the spots as the Vanguard setter writes them
			return p is Array and (p as Array).size() == 2 and (p as Array).all(func(v: Variant) -> bool: return v is float or v is int))
	if not ok:
		_coop["unit"] = ""
		_coop["start"] = {}
	return ok


func _coop_expire_undo(main: Node, uid1 := "", uid2 := "") -> void:
	var asked := {}
	for uid: String in [uid1, uid2]:
		if not uid.is_empty():
			for n in _coop_pieces(main.opr_army_manager.game_units.get(uid) as GameUnit).values():
				asked[n] = true
	main.answer_stands(asked, 0)
