extends RefCounted
## Test facade: what a replaced table drops (load, Clear Table, lost link), reached through main.gd.

const ROOM := "a room"   # the identity of the host's room in a planted table number


## The HUD menu's Clear Table, confirmed.
static func clear_table(main: Node) -> void:
	await main._do_clear_all()


## The HUD menu's Clear Table is pressed: the question opens.
static func open_clear_question(main: Node) -> void:
	main._on_clear_all()


## The open Clear Table question, or null when none stands.
static func clear_question(main: Node) -> PromptCard:
	var card: Variant = main._action_confirm_card
	if card is PromptCard and is_instance_valid(card) and not card.is_queued_for_deletion():
		return card as PromptCard
	return null


## The HUD menu's Sort Table is pressed: the question opens.
static func open_sort_question(main: Node) -> void:
	main._on_sort_table()


## The HUD menu's Sort Table, confirmed.
static func sort_table(main: Node) -> void:
	main._do_sort_table()


## The throws the dice window lists.
static func dice_log_lines(main: Node) -> int:
	return main._dice_log_vbox.get_children().filter(func(line: Node) -> bool: return not line.is_queued_for_deletion()).size()


static func match_is_over(main: Node) -> bool:
	return main._solo_game_finished


static func end_the_match(main: Node) -> void:
	main._solo_game_finished = true


## The board that was proposed and that not everybody has answered yet.
static func new_board_asked(main: Node) -> Dictionary:
	return main._board_vote._open.get("board", {})


static func set_new_board_asked(main: Node, record: Dictionary) -> void:
	main._board_vote._open = {"id": 1, "board": record, "by": 1, "asked": [2]}


static func board_command(main: Node, type: String, payload: Dictionary, from_peer: int) -> void:
	main._on_network_command(type, payload, from_peer)


## This table shows the room's "Turn on automatic rules?" card.
static func rules_proposal_pending(main: Node) -> bool:
	return main._room_rules_card != null and is_instance_valid(main._room_rules_card)


## A room card open on this table while it clears.
static func room_rules_card(main: Node) -> PromptCard:
	return main._room_rules_card if main._room_rules_card != null and is_instance_valid(main._room_rules_card) else null


## The link is lost for good, the table stays: the failed rejoin, or leaving the online session.
static func lose_the_link(main: Node, how: String) -> void:
	if how == "rejoin fails":
		main._on_relay_reconnect_failed("room gone")
	else:
		main._end_online_session(false)


## At a guest: the host is lost, or its table has come again since.
static func set_host_away(main: Node, away: bool) -> void:
	main._host_lost_after = 0 if away else -1


## The records whose rule grant was revoked (noted beside the spell list, never on the record).
static func note_ended_record(main: Node, record: Dictionary) -> void:
	main._solo_ended_records.append(record)


static func ended_records(main: Node) -> Array:
	return main._solo_ended_records


## The round-1 Rapid Ambush beat, as the battle's start runs it.
static func rapid_ambush_round_one(main: Node) -> void:
	main._solo_begin_rapid_ambush_round_one()   # it takes the computer's busy flag, as at the battle's start


static func set_growth_owed(main: Node) -> void:
	main._solo_growth_one_owed = true


## The player's free placement after deploying (Vanguard): its ring and what it remembers.
static func vanguard(main: Node) -> RefCounted:
	return main._vanguard


## True while the computer's side is taken: by an activation or by the Rapid Ambush beat.
static func computer_busy(main: Node) -> bool:
	return main._solo_ai_busy


## The other table wants Rules automation on, so this table shows the room card.
static func receive_rules_proposal(main: Node, from_peer: int) -> void:
	var net: Node = main.network_manager
	if net.is_host:
		if not net.human_slots.has(2):
			net.human_slots = [2]
			net.token_to_slot = {"tok-1": 1, "tok-2": 2}
			net.peer_to_slot = {1: 1, from_peer: 2}
			net.slot_to_peer = {1: 1, 2: from_peer}
			net.connected_peers.assign([from_peer])
		net.validated_peers[from_peer] = true
		var seat := int(net.slot_for_peer(from_peer))
		var token: String = net.token_for_slot(seat)
		if not token.is_empty():
			main._rules_room.yes[token] = true
		main._settle_rules_room()
	else:
		main._on_network_command("rules_state", {"level": RulesAutomation.Level.MANUAL,
			"wants": [from_peer], "line": ""}, 1)


## The round-start recovery rolls of every Shaken unit that has such a rule.
static func battleborn_recovery(main: Node) -> void:
	await main._solo_battleborn_recovery()


## The other table's Clear Table arriving here: the receiving method of the network manager, then the removal it asks
## for (under test the main scene is not at the path the method removes from).
static func remote_clear(table: SkirmishTable, count := 1) -> void:
	remote_clear_on(table.main, count, table.real_net())


## The same live clear at a main scene; `count` is the host's after the clear (negative sends no number).
static func remote_clear_on(main: Node, count := -1, net: Node = null) -> void:
	var n: Node = net if net != null else main.network_manager
	n.callv("clear_objects_networked", [[] if count < 0 else [ROOM, count], true])
	main.object_manager.clear_all_objects(false)


## The host's table arriving at a guest: `replaced` as after the host's load, else as on its join or rejoin.
## `count` is the host's; negative sends no number. `room` is the identity of the room it is sent from. `roll_off` = its finished roll-off.
static func receive_table(main: Node, replaced: bool, count := -1, room := ROOM, roll_off := {}) -> void:
	var state := {"_host_version": main.network_manager.get_game_version(), "table": {}}
	if not roll_off.is_empty():
		state["roll_off"] = roll_off
	if replaced:
		state["table_replaced"] = true
	if count >= 0:
		state["table_number"] = [room, count]
	await main._rpc_sync_game_state(state)


## The link closes without a word; the way back starts.
static func link_drops(main: Node) -> void:
	main._on_relay_connection_lost()


## The host's link closes; the room waits for the host.
static func host_pauses(main: Node) -> void:
	main._on_host_paused()


## A fresh Join is on its way; the host's first table has not come yet.
static func join_begins(main: Node) -> void:
	main.network_manager.is_host = false
	main._join_a_new_table()


## The table's own terrain shelf, as a cleared table has left it.
static func terrain_shelf(main: Node) -> SandboxTerrainShelf:
	return main._sandbox_shelf


## The connection to the host is over and no way back is tried.
static func server_gone(main: Node) -> void:
	main.network_manager._on_server_disconnected()


## A full table of the host as it arrives; `ended` grows when its build is over, finished or not.
static func build_full_table(main: Node, state: Dictionary, ended: Array = []) -> void:
	await main._rpc_sync_game_state(state)
	ended.append(state.get("attempt", 0))


## A guest's fresh Join from a table of its own: the host's first state replaces that table.
static func join_from_own_table(main: Node) -> void:
	if main.has_method("_join_a_new_table"):
		main._join_a_new_table()
	await receive_table(main, false)


## The two ways a host sends its table: after its load to all, or to one peer that joins or rejoins.
static func send_table(main: Node, after_load: bool) -> void:
	if after_load:
		main._sync_loaded_state_to_clients()
	else:
		main._sync_state_to_peer(2)


## The computer's turns, as after the player's own activation.
static func computer_turns(main: Node, restart: GameUnit = null) -> void:
	await main._solo_pump(restart)


## Only the end of play of a replaced table, the units stay.
static func replace_table(main: Node) -> void:
	main._end_play_on_replaced_table()


static func computer_activation(main: Node, ended: Array = []) -> void:
	await main._solo_activate_one_ai()
	ended.append(true)


static func on_activation_done(main: Node, told: Callable) -> void:
	main.solo_activation_done = told


## The banner or the thinking overlay of a running computer turn is on screen.
static func turn_view_shows(main: Node) -> bool:
	return is_instance_valid(main._solo_ai_banner) or is_instance_valid(main._solo_dream_overlay)


static func queue_decision(main: Node) -> void:
	main.solo_controller.decision_log.append({"unit": "queued"})


static func queued_decisions(main: Node) -> int:
	return main.solo_controller.decision_log.filter(func(r: Dictionary) -> bool: return str(r.get("unit", "")) == "queued").size()


static func camera_follows(main: Node) -> bool:
	return main.camera_pivot._away_home != null


## The round's opener, as after the round start; an online room sends the turn when it is done.
static func open_round(main: Node, ended: Array = []) -> void:
	await TableLeaving.counted(main, main._solo_start_round_and_open)
	ended.append(true)


## The end of the round, as after its last activation.
static func end_round(main: Node) -> void:
	await TableLeaving.counted(main, main._solo_end_round)


static func arrival_prompt_open(main: Node) -> bool:
	return main._solo_deploy_ui != null and is_instance_valid(main._solo_deploy_ui) and main._solo_deploy_ui.visible


## Whether the standing table still holds its note of open Ambush arrivals, which a save carries.
static func arrivals_noted(main: Node) -> bool:
	return main._rule_state().has("open_arrivals")


## The table's own pacing switches, which a waiting replacement borrows: [batch, auto saves].
static func pacing(main: Node) -> Array:
	return [main._solo_batch, main._solo_auto_saves]


static func round_flow(main: Node) -> int:
	return main._solo_round_flow


## The combat stage's card, if one was built.
static func stage_card(main: Node) -> Control:
	var found: Array = main.combat_stage.find_children("CombatStageCard", "PanelContainer", true, false)
	return null if found.is_empty() else found[0]


## A new unit's ghost, as Split opens it, while a computer turn runs (the turn itself is stood in for by its flag).
static func split_ghost_under_a_turn(main: Node, chosen: Array) -> void:
	main._solo_ai_busy = true
	var shape := SoloController.reinforcement_shape([0.016], OPRArmyManager.BASE_EDGE_GAP_M)
	chosen.append(await main._solo_rule_unit_ghost(shape, PlacementGhost.edge_strip_zone(0.3), [], Rect2(-1.0, -1.0, 2.0, 2.0)))
	main._solo_ai_busy = false


## The Interference choice as it would open while the table is leaving.
static func interference_while_leaving(main: Node, unit: GameUnit, answers: Array) -> void:
	main._solo_leaving = true
	answers.append(await main._solo_choice_local(unit, "interference:1", ["0", "1"], 0, {"caster": "Foe", "spell": "Bolt"}))
	main._solo_leaving = false


static func busy(main: Node) -> bool:
	return main._solo_ai_busy


## A load picked while the computer's turn holds the table, so it has to wait for that turn.
static func load_while_computer_plays(main: Node, path: String) -> void:
	main._solo_ai_busy = true
	main._solo_batch = false
	await main._on_load_file_selected(path)


## Whether a load has begun waiting for the computer to finish its turn.
static func leaving(main: Node) -> bool:
	return main._solo_leaving


## Show the deployment/action strip the way the game does; it is a plain CanvasLayer created on first use.
static func show_strip(main: Node, text := "Ambush — round 2: place a reserve unit") -> void:
	main._solo_deploy_ui_show(text, "Place", Callable())


## Hide the deployment/action strip without freeing its layer.
static func hide_strip(main: Node) -> void:
	main._solo_deploy_ui_hide()


static func strip_visible(main: Node) -> bool:
	return main._solo_deploy_ui != null and is_instance_valid(main._solo_deploy_ui) and main._solo_deploy_ui.visible


## A plain toast line in the status lane (harmless while the photo view is on).
static func toast(main: Node, text: String) -> void:
	main._show_toast(text)


## The real End Battle question and its Yes, Exit answer.
static func end_battle(main: Node) -> void:
	main._on_end_battle_pressed()


static func answer_end_battle(main: Node) -> bool:
	for card: Node in main.get_children():
		if card is PromptCard and card.title == "End Battle":
			for button: Button in card.find_children("*", "Button", true, false):
				if button.text == "Yes, Exit":
					button.pressed.emit()
					return true
	return false


## End Battle confirmed: the table starts its wait for the deferred scene change.
static func end_battle_confirmed(main: Node) -> void:
	main._on_end_battle_confirmed()
