extends GdUnitTestSuite
## Who takes the first turn of a game of two people, through the real start: the roll-off button, then Start Game.
## GF and AoF Core Rules v3.6.1 p. 1, Playing the Game: in the first round the winner of the deployment roll-off goes
## first. A side with nobody on the table cannot, so the other one does.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const TRAY_P1 := Vector3(-5.0, 0.0, 0.0)
const TRAY_P2 := Vector3(5.0, 0.0, 0.0)

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _f: RollOffFacade
var _real_net: Node
var _net: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.no_autosave(_main)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_f = RollOffFacade.new(_main)
	_real_net = _main.network_manager


func after_test() -> void:
	_main.network_manager = _real_net
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_f = null
	_net = null


## A deployed unit, or one with Ambush that stays on its tray.
func _reg(pid: int, unit_name: String, deployed: bool) -> GameUnit:
	var at := Vector3(0.0, 0.0, 0.45 if pid == 1 else -0.45) if deployed else (TRAY_P1 if pid == 1 else TRAY_P2)
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at, at + Vector3(0.04, 0.0, 0.0)])
	if not deployed:
		u.unit_properties["special_rules"] = ["Ambush"]
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## The room of two people seen from the seat `me`; every frame it sends lands in `sent`.
func _room(me: int) -> void:
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\nvar sent: Array = []\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func get_my_player_slot() -> int:\n\treturn %d\n" % me \
		+ "func disconnect_game() -> void:\n\tpass\n" \
		+ "func _validate_rpc_ready(_context: String = \"\") -> bool:\n\treturn true\n" \
		+ "func _remote_call(method: String, args: Array, _target_peer: int = 0) -> void:\n\tsent.append([method, args])\n" \
		+ "func send_command(type: String, payload: Variant = {}, _target_peer: int = 0) -> bool:\n" \
		+ "\tsent.append([type, payload])\n\treturn true\n"
	assert_int(src.reload()).is_equal(OK)
	_net = auto_free(src.new())
	_net.is_host = me == 1
	_net.army_manager = _main.opr_army_manager
	_net.peer_to_slot = {1: 1, 42: 2}
	_net.slot_to_peer = {1: 1, 2: 42}
	_net.token_to_slot = {"tok-1": 1, "tok-2": 2}
	_net.connected_peers.assign([42] if me == 1 else [1])
	if me == 1:
		_net.validated_peers[42] = true
	_main.network_manager = _net


func _frames(method: String) -> Array:
	return _net.sent.filter(func(f: Array) -> bool: return f[0] == method).map(func(f: Array) -> Variant: return f[1])


func _log_text() -> String:
	return "\n".join(_main.battle_log.entries().map(func(e: Dictionary) -> String: return str(e["text"])))


## Both players press the button until the die decides for `winner`.
func _roll_off_won_by(winner: int) -> void:
	for seed_value in 500:
		if int(DeploymentRollOff.from_seed(seed_value)["winner"]) == winner:
			assert_bool(_f.seed_roll_off(seed_value)).is_true()
			break
	for press in 40:
		if not _f.online_result().is_empty():
			break
		_main.press_roll_off()
		if _net != null:
			_f.deliver(DeploymentRollOff.CMD_REQUEST, {"side": 2}, 42)
		await _runner.simulate_frames(2)
	assert_int(int(_f.online_result().get("winner", 0))).is_equal(winner)


func _next_round_goes_on() -> void:
	var bar := _main.get_node("UI/HUD/TopBar") as TopBar
	var button: Button = bar.items()["next"]
	assert_bool(button.disabled).is_false()
	button.pressed.emit()
	await _runner.simulate_frames(2)
	SoloHarness.action_confirm(_main).resolve(true)
	await _runner.simulate_frames(10)
	assert_int(_main.opr_army_manager.current_round).is_equal(2)


@warning_ignore("unused_parameter")
func test_who_opens_round_one(winner: int, p1_deployed: bool, p2_deployed: bool, opener: int, test_parameters := [
		[1, true, true, 1], [2, true, true, 2], [0, true, true, 1],
		[1, false, true, 2], [2, true, false, 1], [0, false, true, 2], [2, false, true, 2], [2, false, false, 2]]) -> void:
	var p1 := _reg(1, "Rifles", p1_deployed)
	var p2 := _reg(2, "Raiders", p2_deployed)
	_f.refresh_phase_ui()
	if winner != 0:
		await _roll_off_won_by(winner)
	_f.press_start_game()
	await _runner.simulate_frames(10)
	assert_bool(_main.opr_army_manager.is_deployment_phase()).override_failure_message("the game did not start").is_false()
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).override_failure_message("%s %s\n%s" % [
		p1.unit_properties, p2.unit_properties, _log_text()]).is_equal(opener)
	assert_int(_log_text().count("Round 1: P")).override_failure_message(_log_text()).is_equal(int(p1_deployed or p2_deployed))
	if not p1_deployed and not p2_deployed:   # nobody can act: the round is spent
		await _next_round_goes_on()
		return
	assert_int(_log_text().count("Round 1: P%d goes first" % opener)).override_failure_message(_log_text()).is_equal(1)
	var first := p1 if opener == 1 else p2
	await _main.radial_menu_controller._toggle_activation({"game_unit": first})
	await _runner.simulate_frames(4)
	assert_bool(first.is_activated or CoreActivation.session_open(first.unit_id)) \
		.override_failure_message("%s cannot open the game" % first.get_name()).is_true()
	await E2EBoot.settle(get_tree())


## The host names the first side to the guest, whose own table takes it from the roll-off already (Re-Deployment asks it there).
@warning_ignore("unused_parameter")
func test_a_guest_sees_the_same_first_turn(winner: int, p1_deployed: bool, p2_deployed: bool, opener: int, test_parameters := [
		[1, true, true, 1], [2, true, true, 2], [1, false, true, 2], [2, true, false, 1]]) -> void:
	_reg(1, "Rifles", p1_deployed)
	_reg(2, "Raiders", p2_deployed)
	_room(1)
	RoundHarness.set_online_wait_bound(_main, 0.3)
	await _roll_off_won_by(winner)
	var result: Dictionary = _f.online_result().duplicate(true)
	_f.host_starts_the_game()
	await _runner.simulate_frames(10)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(opener)
	assert_array(_frames("sync_turn_state")).override_failure_message(str(_net.sent)).is_not_empty()
	var token: Array = [] if _frames("sync_turn_state").is_empty() else _frames("sync_turn_state").back()
	_room(2)   # the guest's table
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_f.forget_roll_off()
	RoundHarness.reset_round_state(_main)
	_f.deliver(DeploymentRollOff.CMD_RESULT, result, 1)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(winner)
	RoundHarness.turn_token(_main, int(token[0]) if not token.is_empty() else 0)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(opener)
	_main.opr_army_manager.start_game()   # the guest's own phase change may come after the host's word: it names nobody
	await _runner.simulate_frames(6)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(opener)


## Everything of both sides in reserve, online: the host's Next Round goes on for both tables.
func test_with_nobody_on_the_table_the_host_goes_on() -> void:
	_reg(1, "Rifles", false)
	_reg(2, "Raiders", false)
	_room(1)
	RoundHarness.set_online_wait_bound(_main, 0.3)
	await _roll_off_won_by(2)
	_f.host_starts_the_game()
	await _runner.simulate_frames(10)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(2)
	await _next_round_goes_on()
	assert_int(_frames("sync_round_advance").size()).is_equal(1)
	await E2EBoot.settle(get_tree())


## A guest who joins or comes back before the first activation takes the turn from the host's state.
func test_a_late_guest_takes_the_first_turn_from_the_host() -> void:
	_reg(1, "Rifles", true)
	_reg(2, "Raiders", true)
	_room(1)
	await _roll_off_won_by(2)
	_f.host_starts_the_game()
	await _runner.simulate_frames(10)
	_f.sync_state_to_peer(42)
	var pushes := _frames("sync_game_state")
	assert_int(pushes.size()).is_equal(1)
	assert_int(int(pushes[0]["state"].get("turn_state", 0))).is_equal(2)


## During the deployment: a guest who joins or comes back, with the dice still on its table or in a new game, knows the winner and
## gets no second roll-off. After the host loaded another table the old dice are gone here too.
@warning_ignore("unused_parameter")
func test_a_guest_knows_the_dice_of_this_table_only(came_back: bool, replaced: bool, winner: int,
		test_parameters := [[false, false, 2], [true, false, 2], [true, true, 0]]) -> void:
	_reg(1, "Rifles", true)
	_reg(2, "Raiders", true)
	_room(1)
	await _roll_off_won_by(2)
	_f.sync_state_to_peer(42)
	var state: Dictionary = _frames("sync_game_state")[0]["state"]
	assert_bool(state.has("roll_off")).is_true()
	if replaced:   # what the host sends after a load
		state.merge({"table_replaced": true, "turn_state": 1, "roll_off": {}}, true)
		state.erase("roll_off_dice")
	_room(2)   # the guest's table
	if not came_back:
		_f.forget_roll_off()
	await _f.adopt_state(state)
	await E2EBoot.settle(get_tree())
	assert_int(int(_f.online_result().get("winner", 0))).is_equal(winner)
	assert_int(_f.deploy_first_slot()).is_equal(winner)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(1 if replaced else 2)
	var button := _main.find_child("RollOffButton", true, false) as Button
	assert_bool(button.disabled).override_failure_message("the guest throws first").is_true()
	assert_str(button.text).is_equal("Roll-off: waiting for Player 1" if replaced else "Roll-off: P2 won")


## A guest joins in the middle of the roll-off. The host's die is on its table and the next one is its own; a die it threw alone
## before does not count, and without a die of the host player 1 throws first.
@warning_ignore("unused_parameter")
func test_a_guest_joins_in_the_middle_of_the_roll_off(host_threw: bool, own_die: bool, test_parameters := [[true, false], [false, true], [true, true]]) -> void:
	_reg(1, "Rifles", true)
	_reg(2, "Raiders", true)
	_room(1)
	if host_threw:
		_main.press_roll_off()
		await _runner.simulate_frames(2)
	var hosts: Array = _f.roll_off_shown().duplicate(true)
	assert_int(hosts.size()).is_equal(int(host_threw))
	_f.sync_state_to_peer(42)
	var state: Dictionary = _frames("sync_game_state")[0]["state"].duplicate(true)
	_f.forget_roll_off()
	if own_die:   # at its own table, before it joins
		_main.network_manager = _real_net
		_main.press_roll_off()
		await _runner.simulate_frames(2)
		assert_int(_f.roll_off_shown().size()).is_equal(1)
	_room(2)
	await _f.adopt_state(state)
	await E2EBoot.settle(get_tree())
	assert_array(_f.roll_off_shown()).is_equal(hosts)
	var button := _main.find_child("RollOffButton", true, false) as Button
	assert_bool(button.disabled).override_failure_message(button.text).is_equal(not host_threw)
	_main.press_roll_off()
	assert_int(_frames(DeploymentRollOff.CMD_REQUEST).size()).is_equal(int(host_threw))


## A guest comes back after a tie. The host throws again while the guest still builds the table: that die waits for the two before
## it, and so does the end of the roll-off.
@warning_ignore("unused_parameter")
func test_a_die_thrown_while_the_guest_loads_counts(decided: bool, test_parameters := [[false], [true]]) -> void:
	_reg(1, "Rifles", true)
	_reg(2, "Raiders", true)
	_room(1)
	for seed_value in 5000:
		if (DeploymentRollOff.from_seed(seed_value)["pairs"] as Array).size() == 2:
			assert_bool(_f.seed_roll_off(seed_value)).is_true()
			break
	_main.press_roll_off()
	_f.deliver(DeploymentRollOff.CMD_REQUEST, {"side": 2}, 42)
	await _runner.simulate_frames(2)
	assert_int(_f.roll_off_shown().size()).is_equal(2)
	_f.sync_state_to_peer(42)
	var state: Dictionary = _frames("sync_game_state")[0]["state"].duplicate(true)
	var before: int = _net.sent.size()
	_main.press_roll_off()
	if decided:
		_f.deliver(DeploymentRollOff.CMD_REQUEST, {"side": 2}, 42)
	await _runner.simulate_frames(2)
	var live: Array = _net.sent.slice(before).filter(func(f: Array) -> bool: return f[0] in [DeploymentRollOff.CMD_DIE, DeploymentRollOff.CMD_RESULT])
	assert_int(live.size()).is_equal(3 if decided else 1)
	var hosts: Array = _f.roll_off_shown().duplicate(true)
	var winner := int(_f.online_result().get("winner", 0))
	_f.forget_roll_off()
	_room(2)
	var lock: int = await _main.save_manager.begin_restore()   # an army is still being built on the guest's table
	_f.adopt_state(state)   # waits for it
	await _runner.simulate_frames(2)
	for f: Array in live:
		_f.deliver(f[0], f[1], 1)
	_main.save_manager.end_restore(lock)
	for i in 200:
		await _runner.simulate_frames(2)
		if _f.roll_off_shown().size() >= hosts.size():
			break
	await E2EBoot.settle(get_tree())
	assert_array(_f.roll_off_shown()).is_equal(hosts)
	assert_int(int(_f.online_result().get("winner", 0))).is_equal(winner)
	var button := _main.find_child("RollOffButton", true, false) as Button
	assert_bool(button.disabled).override_failure_message(button.text).is_equal(decided)


## The host's dice count, not older ones this guest threw at its own table or kept from the game before.
func test_a_guest_with_old_dice_takes_the_hosts() -> void:
	_reg(1, "Rifles", true)
	_reg(2, "Raiders", true)
	_room(1)
	await _roll_off_won_by(2)
	var hosts: Dictionary = _f.online_result().duplicate(true)
	_f.sync_state_to_peer(42)
	var pushed: Dictionary = _frames("sync_game_state")[0]["state"]
	for rolled_before: bool in [true, false]:   # the host rolled before the guest came, or after it
		_room(1)
		_f.forget_roll_off()
		await _roll_off_won_by(1)   # the old dice
		_room(2)   # the guest's table
		var state := pushed.duplicate(true)
		if not rolled_before:
			state.erase("roll_off")
			state["turn_state"] = 1
		await _f.adopt_state(state)
		await E2EBoot.settle(get_tree())
		if not rolled_before:
			assert_dict(_f.online_result()).override_failure_message("the old dice stay").is_empty()
			_f.deliver(DeploymentRollOff.CMD_RESULT, hosts, 1)
		assert_int(int(_f.online_result().get("winner", 0))).is_equal(2)
		assert_int(_f.deploy_first_slot()).is_equal(2)
		assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(2)


## Clear Table in a room: the host starts anew and says so, or the guest would keep the turn of the old game.
func test_the_host_names_the_turn_after_clear_table() -> void:
	_reg(1, "Rifles", true)
	_reg(2, "Raiders", true)
	_room(1)
	await _roll_off_won_by(2)
	_net.sent.clear()
	await _f.clear_table()
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(1)
	assert_array(_frames("sync_turn_state")).override_failure_message(str(_net.sent)).is_equal([[1]])


## A room that plays by hand sends no turn: after Clear Table both tables start with player 1 again (Re-Deployment asks by it).
@warning_ignore("unused_parameter")
func test_a_room_by_hand_forgets_the_turn_with_the_table(me: int, test_parameters := [[1], [2]]) -> void:
	_reg(1, "Rifles", true)
	_reg(2, "Raiders", true)
	_room(1)
	await _roll_off_won_by(2)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_room(me)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(2)
	await _f.clear_table()
	if me == 2:   # a guest does not clear the table: nothing is sent and the turn stays until the host's clear
		assert_array(_frames("clear_objects_networked")).override_failure_message("the guest cleared its own table").is_empty()
		assert_int(RoundHarness.hotseat_side_on_turn(_main)).override_failure_message("the guest cleared its own table").is_equal(2)
		ReplacedTable.remote_clear_on(_main, 1, _real_net)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(1)


## Clear Table, then another game: it opens by its own roll-off, not where the old game stopped.
@warning_ignore("unused_parameter")
func test_the_next_game_on_the_table_opens_anew(started: bool, winner: int, opener: int,
		test_parameters := [[true, 0, 1], [true, 2, 2], [false, 0, 1]]) -> void:
	_reg(1, "Rifles", true)
	_reg(2, "Raiders", true)
	await _roll_off_won_by(3 - opener)
	if started:
		_f.press_start_game()
		await _runner.simulate_frames(10)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(3 - opener)
	await _f.clear_table()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_reg(1, "Guards", true)
	_reg(2, "Beasts", true)
	_f.refresh_phase_ui()
	assert_dict(_f.online_result()).override_failure_message("the old dice stay").is_empty()
	var lines := _log_text().length()
	if winner != 0:
		await _roll_off_won_by(winner)
	_f.press_start_game()
	await _runner.simulate_frames(10)
	assert_bool(_main.opr_army_manager.is_deployment_phase()).is_false()
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(opener)
	var said := _log_text().substr(lines)
	assert_int(said.count("Round 1: P%d goes first" % opener)).override_failure_message(said).is_equal(1)
	assert_bool(said.contains("it won the deployment roll-off")).override_failure_message(said).is_equal(winner != 0)


## Against the computer: a player with everything in reserve has nobody to start, so the computer plays and round 2 begins.
## With a unit on the table the player is waited for.
@warning_ignore("unused_parameter")
func test_against_the_computer_a_side_in_reserve_does_not_block(player_won: bool, p1_deployed: bool, p2_deployed: bool, opens: String, round_no: int,
		test_parameters := [[true, false, true, "Round 1: NACHTMAHR goes first, the player has no unit on the table", 2],
		[false, false, true, "NACHTMAHR won the roll-off", 2], [true, false, false, "Deployment complete", 2], [false, true, false, "NACHTMAHR won the roll-off", 1],
		[true, true, true, "Deployment complete", 1]]) -> void:
	_reg(1, "Rifles", p1_deployed)
	var foe := _reg(2, "Raiders", p2_deployed)
	foe.unit_properties["ambush_reserve"] = not p2_deployed
	SoloHarness.start(_main, [2])
	SoloHarness.fast(_main)
	_f.set_solo_fsm({"phase": "main", "winner_is_ai": not player_won, "human_turn": true})
	_f.show_human_turn()
	_f.press_strip()
	for i in 200:
		await _runner.simulate_frames(2)
		if _main.opr_army_manager.current_round > 1:
			break
	assert_bool(_main.opr_army_manager.is_deployment_phase()).override_failure_message(_log_text()).is_false()
	assert_int(_main.opr_army_manager.current_round).override_failure_message(_log_text()).is_equal(round_no)
	assert_str(_log_text()).contains(opens)
	assert_int(_log_text().count("NACHTMAHR goes first")).is_equal(int(opens.contains("goes first")))
	assert_bool(foe.is_activated).is_false()
	await E2EBoot.settle(get_tree())


## The computer's seat goes to a guest while the player is asked about Rapid Ambush: nobody is left to open for.
func test_a_seat_released_at_the_question_opens_for_nobody() -> void:
	var reserve := _reg(1, "Rifles", false)
	reserve.unit_properties["special_rules"] = ["Ambush", "Rapid Ambush"]
	reserve.unit_properties["ambush_reserve"] = true
	_reg(2, "Raiders", true)
	SoloHarness.start(_main, [2])
	SoloHarness.fast(_main)
	_f.set_solo_fsm({"phase": "main", "winner_is_ai": false, "human_turn": true})
	_f.show_human_turn()
	_f.press_strip()
	for i in 200:
		await _runner.simulate_frames(2)
		if Reserve.prompt_open(_main):
			break
	assert_bool(Reserve.prompt_open(_main)).override_failure_message(_log_text()).is_true()
	Reserve.release_seat(_main, 2)
	await _runner.simulate_frames(20)
	assert_object(_main.solo_controller).is_null()
	assert_int(_log_text().count("goes first")).override_failure_message(_log_text()).is_equal(0)
	assert_int(_main.opr_army_manager.current_round).is_equal(1)
	await E2EBoot.settle(get_tree())


## The game was started by hand and the players agree on Automatic later: the turn goes to a side that can act, and a guest hears of
## it after the level, or its table would not take it. With nobody on the table the winner keeps the turn and Next Round goes on.
@warning_ignore("unused_parameter")
func test_the_switch_to_automatic_names_a_side_that_can_act(online: bool, winner: int, p1_deployed: bool, p2_deployed: bool, side: int, test_parameters := [
		[false, 2, true, true, 2], [false, 2, true, false, 1], [false, 0, false, true, 2], [false, 2, false, false, 2],
		[true, 2, true, true, 2], [true, 2, true, false, 1], [true, 0, false, true, 2]]) -> void:
	var p1 := _reg(1, "Rifles", p1_deployed)
	var p2 := _reg(2, "Raiders", p2_deployed)
	if online:
		_room(1)
	_f.refresh_phase_ui()
	if winner != 0:
		await _roll_off_won_by(winner)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	if online:
		_f.host_starts_the_game()
	else:
		_f.press_start_game()
	await _runner.simulate_frames(10)
	assert_bool(_main.opr_army_manager.is_deployment_phase()).override_failure_message("the game did not start").is_false()
	if online:
		_net.sent.clear()
		RoundHarness.network_command(_main, "rules_wish", {"on": true}, 42)
		await _runner.simulate_frames(3)
		var cards := _main.get_children().filter(func(n: Node) -> bool:
			return n is PromptCard and (n as PromptCard).title == "Turn on automatic rules?" and not n.is_queued_for_deletion())
		assert_int(cards.size()).is_equal(1)
		(cards[0] as PromptCard).ok_button.pressed.emit()
	else:
		assert_bool(_main.set_rules_automation(RulesAutomation.Level.AUTOMATIC, "P1")).is_true()
	await _runner.simulate_frames(6)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).override_failure_message(_log_text()).is_equal(side)
	if online:
		assert_array(_frames("sync_turn_state")).is_equal([[side]])
		var order: Array = _net.sent.map(func(f: Array) -> String: return f[0]).filter(func(t: String) -> bool:
			return t in ["rules_state", "sync_turn_state"])
		assert_array(order).is_equal(["rules_state", "rules_state", "sync_turn_state"])
	elif not p1_deployed and not p2_deployed:
		await _next_round_goes_on()
	else:
		var first := p1 if side == 1 else p2
		await _main.radial_menu_controller._toggle_activation({"game_unit": first})
		await _runner.simulate_frames(4)
		assert_bool(first.is_activated or CoreActivation.session_open(first.unit_id)) \
			.override_failure_message("%s cannot act" % first.get_name()).is_true()
	await E2EBoot.settle(get_tree())


## Everybody waits in reserve and the first arrivals are asked: nobody is on turn yet, and Next Round does not skip the question.
@warning_ignore("unused_parameter")
func test_next_round_waits_for_the_first_arrivals(online: bool, leave: bool, test_parameters := [[false, false], [true, false], [true, true]]) -> void:
	for pid in [1, 2]:
		var unit := _reg(pid, "Unit %d" % pid, false)
		unit.unit_properties["special_rules"] = ["Ambush", "Rapid Ambush"]
	if online:
		_room(1)
	_f.refresh_phase_ui()
	await _roll_off_won_by(1)
	if online:
		_f.host_starts_the_game()
	else:
		_f.press_start_game()
	for i in 200:
		await _runner.simulate_frames(2)
		if Reserve.prompt_open(_main):
			break
	assert_bool(Reserve.prompt_open(_main)).override_failure_message(_log_text()).is_true()
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(0)
	if online:
		assert_array(_frames("sync_turn_state").back()).is_equal([0])
	if leave:
		_main.disconnect_button.pressed.emit()
		_main.network_manager = _real_net   # there is no guest left to answer the second prompt
		assert_bool(Reserve.prompt_open(_main)).is_true()
		assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(0)
	Reserve.next_round(_main)
	await _runner.simulate_frames(6)
	assert_int(_main.opr_army_manager.current_round).is_equal(1)
	assert_bool(Reserve.prompt_open(_main)).is_true()
	Reserve.keep_waiting(_main)
	await _runner.simulate_frames(6)
	if leave:
		assert_bool(_frames("request_ambush_turn").is_empty()).is_true()
	elif online:
		RoundHarness.network_command(_main, "ambush_turn_done", {"slot": 2, "ask": Reserve.newest_ask(_main), "units": []}, 42)
	else:
		Reserve.keep_waiting(_main)
	await _runner.simulate_frames(20)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).override_failure_message(_log_text()).is_equal(1)
	await E2EBoot.settle(get_tree())


## The room goes Manual while the first arrivals are asked. The question ends on both tables: with nobody on turn, or a side that is
## still placing, the guest could neither act nor go on. Any other turn of the host means nothing to a guest who plays by hand.
func test_the_arrivals_end_in_a_room_that_went_manual() -> void:
	for pid in [1, 2]:
		var unit := _reg(pid, "Unit %d" % pid, false)
		unit.unit_properties["special_rules"] = ["Ambush", "Rapid Ambush"]
	_room(1)
	_f.refresh_phase_ui()
	await _roll_off_won_by(1)
	_f.host_starts_the_game()
	for i in 200:
		await _runner.simulate_frames(2)
		if Reserve.prompt_open(_main):
			break
	assert_bool(Reserve.prompt_open(_main)).override_failure_message(_log_text()).is_true()
	RoundHarness.network_command(_main, "rules_wish", {"on": false}, 42)
	var before: int = _net.sent.size()
	Reserve.keep_waiting(_main)
	await _runner.simulate_frames(20)
	var ends: Array = _net.sent.slice(before).filter(func(f: Array) -> bool: return f[0] in ["ambush_placing", "sync_turn_state"])
	assert_array(ends).is_equal([["ambush_placing", {"slot": 0}], ["sync_turn_state", [1]]])
	_room(2)   # the guest's table, as it stood during the question
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	RoundHarness.turn_token(_main, 0)
	RoundHarness.network_command(_main, "ambush_placing", {"slot": 1}, 1)
	RoundHarness.network_command(_main, "rules_state", {"level": RulesAutomation.Level.MANUAL, "wants": [], "line": ""}, 1)
	assert_str(_main.hotseat_turn_refusal(2)).is_equal("P1 is still placing from Ambush.")
	RoundHarness.network_command(_main, "ambush_placing", {"slot": 0}, 1)
	assert_str(_main.hotseat_turn_refusal(2)).is_equal("Wait for the round to start.")
	RoundHarness.turn_token(_main, 1)
	assert_str(_main.hotseat_turn_refusal(2)).is_empty()
	RoundHarness.turn_token(_main, 2)
	assert_int(RoundHarness.hotseat_side_on_turn(_main)).is_equal(1)
	await E2EBoot.settle(get_tree())
