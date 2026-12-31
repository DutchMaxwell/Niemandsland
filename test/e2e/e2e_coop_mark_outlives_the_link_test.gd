extends GdUnitTestSuite
## A room with a computer is a co-op table as long as the room lives, also when the computer gets its seat while the host's link is
## broken: a saved game without the mark whose load ends then, or a box that is ticked then. The guided deployment closes seat by
## seat there, so no Ready begins the battle before it is done. A room that is lost for good marks nothing any more.
## Real: scenes/main.tscn, save and load, what the table does when the link breaks, comes back and is lost, the Deploy, roll-off,
## "Unit placed" and Ready buttons' own handlers, the host's roster. Constructed: the lists; the guest is the messages of peer 2.

const Facade := preload("res://test/support/coop_online_r3_facade.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const HostSeat := preload("res://test/support/host_seat_facade.gd")
const SAVE := "user://coop_mark_outlives_the_link_test.json"
const DEPLOYMENT := OPRArmyManager.GamePhase.DEPLOYMENT
const PLAYING := OPRArmyManager.GamePhase.PLAYING
const GUEST := 2
const HOLD := "Finish the current deployment step first."

var _t: SkirmishTable
var _main: Node


func after_test() -> void:
	if _t != null:
		_t.teardown()
		SoloController.mission_reset("end", {})
	_t = null
	DirAccess.remove_absolute(SAVE)


func _list(id: String) -> Dictionary:
	return {"id": id, "name": id, "gameSystem": "gf", "specialRules": [], "units": [{"id": id, "selectionId": id + "s",
		"name": id + " unit", "size": 1, "cost": 100, "quality": 4, "defense": 4, "rules": [], "items": [], "upgrades": [],
		"selectedUpgrades": [], "weapons": [], "loadout": [{"type": "ArmyBookWeapon", "id": id + "w", "name": "Rifle", "range": 24,
		"attacks": 1, "count": 1, "specialRules": []}]}]}


## The host's table with an army of one unit in every seat up to `armies`, all on their trays; the guest (or nobody) in seat 2.
func _room(armies := 3, guest := true, own_seat := 1) -> void:
	_t = await SkirmishTable.boot(self, "O")
	_main = _t.main
	Import.wire_ready(_main, _t.net)
	for door: StringName in [&"guided_running", &"undeployed_seats", &"seat_is_watcher", &"armies_of_people"]:   # what main gave its own manager
		_t.net.set(door, _t.real_net().get(door))
	_main.opr_army_manager.game_phase = DEPLOYMENT
	for seat: int in range(1, armies + 1):
		await _t.import_data(_list("army%d" % seat), seat)
	_t.net.host_seat = own_seat
	_t.net.my_slot = own_seat
	if guest:
		_t.seat_guest(5.0)
		_t.net.validated_peers = {GUEST: true}
	else:
		_t.net.table_number.open_room()


func _link_breaks() -> void:
	_t.net.active = false
	_main.internet_lobby.relay_connection_lost.emit()


func _link_is_back() -> void:
	_t.net.active = true
	_main.internet_lobby.host_rejoined.emit()


## A game of this table that was saved offline, two people against the computer in seat 3.
func _saved_offline() -> void:
	_main.solo_ai_slots = {3: true}
	_main.solo_coop_table = false
	assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	_main.solo_ai_slots = {}


## The saved game comes into the room, and the link breaks while its models are built. It is back after the load.
func _load_through_an_outage() -> void:
	_saved_offline()
	_main.save_manager.table_replacing.connect(_link_breaks, CONNECT_ONE_SHOT)
	await HostSeat.load_file(_main, SAVE)
	assert_bool(_t.net.active).override_failure_message("fixture: the link did not break").is_false()
	_link_is_back()
	assert_array(_main.solo_ai_slots.keys()).is_equal([3])
	_t.net.command_received.emit("table_stands", {"attempt": _t.net.table_number.sent_to([GUEST])}, GUEST)
	_t.net.wire.clear()


## Start Deployment, with dice that end in a tie first and are then won by this table's player.
func _start_deployment() -> void:
	Facade.start_deploy_pressed(_main)
	for s in range(1, 3000):
		var r := DeploymentRollOff.from_seed(s + 7)
		if (r["pairs"] as Array).size() == 2 and int(r["winner"]) == 1:
			Facade.set_roll_off_seed(_main, s)
			return
	fail("no such dice")


func _step() -> String:
	return str(Facade.deploy_fsm(_main).get("phase", ""))


func _guest_votes() -> void:
	_t.net._on_raw_command(GUEST, MPCommand.encode("rpc", 1, {"m": "_rpc_report_ready", "a": [true, 1, 0]},
			_t.net.table_number.wire()))


func _taken_back() -> int:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f["t"] == "rpc" and f["p"]["m"] == "_rpc_ready_taken_back").size()


## The host presses Ready, and the guest's vote arrives: neither counts, both hear of it, the deployment goes on.
func _nobody_gets_ready(when: String, guest := true) -> void:
	Facade.clear_toast(_main)
	var before := _taken_back()
	Facade.start_game_pressed(_main)
	if guest:
		_guest_votes()
	assert_int(_main.opr_army_manager.game_phase).override_failure_message("the battle began %s" % when).is_equal(DEPLOYMENT)
	assert_bool(_t.net.is_local_ready()).override_failure_message("the host is ready %s" % when).is_false()
	assert_int(_t.net.ready_count()).override_failure_message("a vote counts %s" % when).is_equal(0)
	assert_str(Facade.toast_text(_main)).override_failure_message("the host hears nothing %s" % when).contains(HOLD)
	assert_int(_taken_back()).override_failure_message("the guest hears nothing %s" % when).is_equal(before + (1 if guest else 0))


func _wait_for(step: String) -> void:
	for i in 400:
		if _step() == step:
			return
		await get_tree().create_timer(0.02).timeout
	assert_str(_step()).is_equal(step)


## The unit of `seat` stands `x_in`, `z_in` inches from the table's centre.
func _put(seat: int, x_in: float, z_in: float) -> void:
	for m: ModelInstance in (_main.opr_army_manager.get_game_units_for_player(seat)[0] as GameUnit).models:
		m.node.global_position = Vector3(x_in * 0.0254, m.node.global_position.y, z_in * 0.0254)


func test_ready_waits_through_the_dice_a_tie_and_the_side(timeout := 90000) -> void:
	await _room()
	await _load_through_an_outage()
	Facade.set_normal_pace(_main)
	SoloHarness.instant(_main, false)
	_start_deployment()
	_nobody_gets_ready("before the dice")
	Facade.deploy_panel_btn1(_main).pressed.emit()
	assert_str(_step()).is_equal("rolling")
	_nobody_gets_ready("between the dice of a tie")
	await _wait_for("rolloff")
	_nobody_gets_ready("after a tie")
	Facade.deploy_panel_btn1(_main).pressed.emit()
	assert_str(_step()).is_equal("rolling")
	_nobody_gets_ready("between the dice")
	await _wait_for("side")
	_nobody_gets_ready("while the side is open")


## Last Stand: the computer defends and stands, the players attack and owe a unit each in the band along the edges. In the middle
## of the table "Unit placed" refuses one, so Ready does too. Once both stand in the band the host is ready, and the guest's vote
## begins the battle.
func test_ready_waits_for_the_placing_steps_of_a_mission() -> void:
	await _room()
	await _load_through_an_outage()
	Facade.start_deploy_pressed(_main)   # it gives the computer's seat its controller
	await Facade.start_mission_deploy(_main, "last_stand", {"attacker": 1, "defender": 3}, "neg_z")
	_put(1, -20.0, 0.0)
	_put(2, 20.0, 20.0)
	Facade.deploy_done_one(_main)
	assert_str(Facade.toast_text(_main)).contains("must be placed fully inside the marked zone")
	_nobody_gets_ready("with a unit outside its zone")
	_put(1, -20.0, 20.0)
	Facade.clear_toast(_main)
	Facade.deploy_done_one(_main)
	assert_str(_step()).override_failure_message("the deployment does not end: " + Facade.toast_text(_main)).is_equal("done")
	assert_bool(_t.net.is_local_ready()).is_true()
	_guest_votes()
	assert_int(_main.opr_army_manager.game_phase).is_equal(PLAYING)


## The deployment begins anew after the guest's Ready, and a second vote, sent before that, comes in once the armies are placed.
func test_a_vote_of_the_earlier_deployment_does_not_count() -> void:
	await _room()
	await _load_through_an_outage()
	Facade.set_deploy_fsm(_main, {"phase": "done"})
	_guest_votes()
	assert_bool(_t.net.is_slot_ready(2)).is_true()
	Facade.start_deploy_pressed(_main)
	assert_str(_step()).is_equal("rolloff")
	assert_bool(_t.net.is_slot_ready(2)).is_false()
	await Facade.deploy_begin_side(_main, "neg_z", false)
	_guest_votes()
	assert_bool(_t.net.is_slot_ready(2)).override_failure_message("a vote for the deployment before this one counts").is_false()
	assert_int(_main.opr_army_manager.game_phase).is_equal(DEPLOYMENT)


## The computer's box is ticked while the link is broken, for seat 1; the only player sits in seat 2. Ready waits for the dice, and
## it begins the battle once their unit stands.
func test_a_computer_ticked_in_the_outage_and_a_player_in_seat_two() -> void:
	await _room(2, false, 2)
	_link_breaks()
	Facade.toggle_ai_seat(_main, 1, true)
	_link_is_back()
	_start_deployment()
	_nobody_gets_ready("before the dice", false)
	await Facade.deploy_begin_side(_main, "neg_z", false)
	_put(2, 0.0, 20.0)
	Facade.start_game_pressed(_main)
	await _t.runner.simulate_frames(5)
	assert_int(_main.opr_army_manager.game_phase).is_equal(PLAYING)


## The host never gets back. The two players' armies stay one side in the game that runs, as after every room that ends; what is
## set up afterwards, by a tick or from a file, is an offline game.
func test_a_room_that_is_lost_for_good_marks_nothing_any_more() -> void:
	await _room()
	_main.add_child(_t.net)   # the end of the session closes the tree's connection
	await _load_through_an_outage()
	_link_breaks()
	_main.internet_lobby.relay_reconnect_failed.emit("room gone")
	assert_bool(_t.net.table_number.known()).is_false()
	assert_array([1, 2, 3].map(_main.side_for_slot)).is_equal([1, 1, 2])
	Facade.toggle_ai_seat(_main, 3, false)
	Facade.toggle_ai_seat(_main, 3, true)
	assert_bool(_main.is_coop_table()).override_failure_message("a new tick without a room makes a co-op table").is_false()
	await HostSeat.load_file(_main, SAVE)
	assert_array(_main.solo_ai_slots.keys()).is_equal([3])
	assert_bool(_main.is_coop_table()).override_failure_message("an offline save loaded without a room makes a co-op table").is_false()


## Opened without a room, a file's own word stands: the co-op table of a room stays one, an offline game stays one.
func test_a_file_opened_without_a_room_keeps_its_word(coop: bool, _test_parameters := [[true], [false]]) -> void:
	await _room()
	_saved_offline()
	if coop:
		_main.solo_ai_slots = {3: true}
		_main.solo_coop_table = true
		assert_int(_main.save_manager.save_game(SAVE)).is_equal(OK)
	_t.net.active = false
	_t.net.table_number.leave_room()
	_main.solo_coop_table = false
	await HostSeat.load_file(_main, SAVE)
	assert_array(_main.solo_ai_slots.keys()).is_equal([3])
	assert_bool(_main.is_coop_table()).is_equal(coop)
