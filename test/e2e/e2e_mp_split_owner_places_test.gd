extends GdUnitTestSuite
## E2E - MP: a unit Split creates belongs to the carrier's owner, so the OWNER is asked and places it, also when the
## other human's machine resolves the attack that destroys the carrier.
##
## THE DEFECT. The "Place ...?" card and the placement ghost opened on the resolving machine: the opponent could answer
## Cancel, or put the unit where it suited them.
##
## The suite drives the REAL main.tscn as BOTH machines of the round trip (`my_slot`, the shape of
## e2e_mp_reinforcement_owner_places_test.gd): the guest (slot 2) destroys the host's (slot 1) carrier, the request goes
## to the host, the host's handler answers its own card, and the answer goes back into the same resolver. The ghost
## needs a window; headless the owner's machine answers with the core's spots after the card.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Wire := preload("res://test/support/owner_resend_harness.gd")
const Room := preload("res://test/e2e/e2e_mp_reinforcement_owner_places_test.gd")
const HOST_PEER := 1
const GUEST_PEER := 42
const AI_SLOT := 3

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: Room.OwnerNet


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.instant(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	_real_net = _main.network_manager


func _end_session() -> void:
	if _main != null:
		_main.solo_ai_slots = {}
		_main.network_manager = _real_net
	if _net != null:
		_net.free()
		_net = null


func after_test() -> void:
	_end_session()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A co-op room: the host (peer 1) on slot 1, the guest (peer 42) on slot 2, NACHTMAHR on slot 3.
func _session(my_slot: int, seated: Dictionary = {HOST_PEER: 1, GUEST_PEER: 2}) -> void:
	_net = Room.OwnerNet.new()
	_net.my_slot = my_slot
	_net.peer_to_slot = seated
	_net.player_names = {HOST_PEER: "Host", GUEST_PEER: "Guest"}
	_main.network_manager = _net
	_main.solo_ai_slots = {AI_SLOT: true}


## A two-model Split carrier of `pid` in the middle of the table.
func _carrier(pid: int) -> GameUnit:
	var manager: OPRArmyManager = _main.opr_army_manager
	var army := OPRApiClient.OPRArmy.new()
	army.army_id = "split_fixture"
	army.game_system_abbrev = "gf"
	army.faction_folder = "daemons_of_change"
	manager.armies[pid] = army
	manager.api_client._army_books[army.army_id] = {"units": [{"id": "hatchlings", "name": "Hatchlings", "size": 3,
		"quality": 5, "defense": 5, "specialRules": [], "equipment": [{"name": "Claws", "range": 0, "attacks": 1}]}]}
	var profile := OPRApiClient.OPRUnit.new()
	profile.name = "Carrier"
	profile.size = 2
	profile.quality = 4
	profile.defense = 4
	profile.game_system = "gf"
	profile.base_size_round = 25
	profile.special_rules.assign(["Split(Hatchlings [3])"])
	return manager.create_runtime_unit({"opr_unit": profile, "faction_folder": "daemons_of_change"},
		pid, [Vector3.ZERO, Vector3(0.05, 0, 0)], "fixture")


func _spawned() -> Array:
	return _main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return str(u.unit_properties.get("origin", "")) == "split")


## The whole carrier dies through the seam every landing ends in; `done` flips when the casualty removal returns.
func _destroy(carrier: GameUnit, done: Array) -> void:
	var died: Array[ModelInstance] = []
	for m in carrier.get_alive_models():
		var mi := m as ModelInstance
		mi.apply_damage(maxi(mi.wounds_current, 1))
		died.append(mi)
	await SoloHarness.remove_dead(_main, carrier, died, int(carrier.unit_properties.get("player_id", 1)))
	done[0] = true


func _sent(type: String) -> Array:
	return _net.sent.filter(func(s: Array) -> bool: return str(s[0]) == type)


func _cards() -> Array:
	return _main.find_children("*", "PromptCard", true, false).filter(
		func(c: Node) -> bool: return not c.is_queued_for_deletion())


func _wait(cond: Callable) -> void:
	for _i in 300:
		if cond.call():
			return
		await get_tree().process_frame


func _finish() -> void:
	await E2EBoot.settle(get_tree())
	_end_session()   # inside the test: an unparented double alive at its end counts as an orphan


## The guest destroys the host's carrier: the request goes to the host, nothing is placed yet. Returns the request.
func _resolver_asks(done: Array) -> Dictionary:
	_session(2)
	var carrier := _carrier(1)
	_destroy(carrier, done)
	await _wait(func() -> bool: return done[0] or not _sent("request_roll").is_empty())
	var asks := _sent("request_roll")
	assert_bool(asks.is_empty()) \
		.override_failure_message("the resolving machine placed the host's Split unit without asking its owner") \
		.is_false()
	if asks.is_empty():
		return {}
	assert_int(int(asks[0][2])).override_failure_message("the question went to the wrong peer").is_equal(HOST_PEER)
	assert_array(_cards()).override_failure_message("the resolving machine shows a card for the other player's unit").is_empty()
	assert_array(_spawned()).override_failure_message("a unit stood on the table before its owner answered").is_empty()
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	assert_str(text).contains("Waiting for Host — places the new unit of Carrier")
	# Through the real wire encoding: the card's geometry (shape, zone, blockers, bounds) must survive it.
	return MPCommand.decode(MPCommand.encode("request_roll", 1, asks[0][1]))["p"]


## The owner's machine gets `rq`, its player answers the card with `accept`; returns the answer it sends back.
func _owner_answers(rq: Dictionary, accept: bool) -> Array:
	_net.my_slot = 1
	(func() -> void: await Wire.new(_main).owner_receives(rq, GUEST_PEER)).call()
	await _wait(func() -> bool: return not _cards().is_empty() or not _sent("roll_result").is_empty())
	assert_array(_cards()).override_failure_message("the owner's machine showed no card").has_size(1)
	if _cards().is_empty():
		return []
	(_cards()[0] as PromptCard).resolve(accept)
	await _wait(func() -> bool: return not _sent("roll_result").is_empty())
	assert_array(_spawned()).override_failure_message("the owner's machine created the unit itself (it would exist twice)").is_empty()
	_net.my_slot = 2
	return (_sent("roll_result")[0][1] as Dictionary)["faces"]


func test_online_the_owner_accepts_and_the_unit_stands_on_the_owners_spots(timeout := 120000) -> void:
	var done := [false]
	var rq := await _resolver_asks(done)
	if rq.is_empty():
		await _finish()
		return
	var faces := await _owner_answers(rq, true)
	assert_int(faces.size()).override_failure_message("the answer is not three spots (x, y, z each): %s" % str(faces)).is_equal(9)
	# The owner drags the ghost elsewhere inside 6": the resolver must use exactly these spots.
	var own_spots := [0.07, 0.0, 0.07, 0.10, 0.0, 0.07, 0.07, 0.0, 0.10]
	Wire.new(_main).host_receives(int(rq["req"]), own_spots)
	await _wait(func() -> bool: return done[0])
	var units := _spawned()
	assert_array(units).has_size(1)
	if units.size() == 1:
		for i in 3:
			var p: Vector3 = ((units[0] as GameUnit).models[i] as ModelInstance).node.global_position
			assert_float(p.x).is_equal_approx(float(own_spots[3 * i]), 0.001)
			assert_float(p.z).is_equal_approx(float(own_spots[3 * i + 2]), 0.001)
	await _finish()


func test_online_the_owner_may_decline(timeout := 120000) -> void:
	var done := [false]
	var rq := await _resolver_asks(done)
	if rq.is_empty():
		await _finish()
		return
	var faces := await _owner_answers(rq, false)
	assert_array(faces).is_equal(["decline"])
	Wire.new(_main).host_receives(int(rq["req"]), faces)
	await _wait(func() -> bool: return done[0])
	assert_bool(done[0]).is_true()
	assert_array(_spawned()).override_failure_message("a declined unit was placed anyway").is_empty()
	await _finish()


func test_online_no_answer_places_the_unit(timeout := 120000) -> void:
	_session(2)
	Wire.new(_main).set_timeout(0.3)
	var done := [false]
	_destroy(_carrier(1), done)
	await _wait(func() -> bool: return done[0])
	assert_bool(done[0]).override_failure_message("the casualty removal waited for ever for the owner").is_true()
	assert_array(_spawned()).has_size(1)
	await _finish()


func test_online_an_empty_owner_seat_places_the_unit(timeout := 120000) -> void:
	_session(2, {GUEST_PEER: 2})
	var done := [false]
	_destroy(_carrier(1), done)
	await _wait(func() -> bool: return done[0])
	assert_array(_sent("request_roll")).override_failure_message("a vacant seat was asked").is_empty()
	assert_array(_spawned()).has_size(1)
	await _finish()


## The other seat: the guest owns the carrier and the host resolves.
func test_online_the_host_asks_the_guest(timeout := 120000) -> void:
	_session(1)
	var done := [false]
	_destroy(_carrier(2), done)
	await _wait(func() -> bool: return done[0] or not _sent("request_roll").is_empty())
	var asks := _sent("request_roll")
	assert_array(asks).override_failure_message("the guest was not asked").has_size(1)
	if asks.size() == 1:
		assert_int(int(asks[0][2])).is_equal(GUEST_PEER)
		Wire.new(_main).host_receives(int((asks[0][1] as Dictionary)["req"]), ["decline"])
	await _wait(func() -> bool: return done[0])
	assert_array(_spawned()).is_empty()
	await _finish()


func test_online_the_resolvers_own_unit_and_the_computers_unit_are_not_routed(timeout := 120000) -> void:
	_session(1)
	var done := [false]
	_destroy(_carrier(1), done)
	await _wait(func() -> bool: return done[0])
	var computer := [false]
	_destroy(_carrier(AI_SLOT), computer)
	await _wait(func() -> bool: return computer[0])
	assert_array(_sent("request_roll")).is_empty()
	assert_array(_spawned()).has_size(2)
	await _finish()


func test_one_table_against_the_computer_places_without_a_request(timeout := 120000) -> void:
	_main.solo_ai_slots = {2: true}
	var done := [false]
	_destroy(_carrier(1), done)
	await _wait(func() -> bool: return done[0])
	assert_array(_spawned()).has_size(1)
	await E2EBoot.settle(get_tree())
