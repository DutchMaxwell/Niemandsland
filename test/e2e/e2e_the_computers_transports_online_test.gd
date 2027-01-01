extends GdUnitTestSuite
## Online transports are loaded, unloaded and removed at every table. Two real tables: the host plays the computer's seat, and its
## messages go through the other table's own receiver.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Transports := preload("res://test/support/transport_facade.gd")
const INCH := SkirmishTable.INCH


class OtherNet extends SkirmishTable.WireNet:   # finds the pieces of its own table, not those of the first one in the tree
	var pieces: Node
	func _object_manager() -> Node:
		return pieces


var _t: SkirmishTable
var _other: SkirmishTable
var _other_net: OtherNet


func after_test() -> void:
	if _other != null:
		_other.main = null   # hangs under the first table and goes with it
	_other = null
	_other_net = null
	if _t != null:
		_t.teardown()
	_t = null


func _two_tables() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	_t.main.add_child(viewport)
	_other = SkirmishTable.new()
	_other.main = (load(E2EBoot.MAIN_SCENE) as PackedScene).instantiate()
	viewport.add_child(_other.main)
	await E2EBoot.settle(get_tree(), 6)
	_t.net = auto_free(SkirmishTable.WireNet.new())
	_t.net.is_host = true
	_t.net.army_manager = _t.main.opr_army_manager
	_t.main.network_manager = _t.net
	_t.main.radial_menu_controller.network_manager = _t.net
	_t.main.solo_controller.network_manager = _t.net
	_other_net = auto_free(OtherNet.new())
	_other_net.my_slot = 3
	_other_net.peer_to_slot = {1: 1}
	_other_net.validated_peers[1] = true
	_other_net.army_manager = _other.main.opr_army_manager
	_other_net.pieces = _other.main.object_manager
	for t: SkirmishTable in [_t, _other]:
		t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		t.main.opr_army_manager.current_round = 1
		var tray := Node3D.new()
		t.main.add_child(tray)
		t.main.opr_army_manager.army_trays = {1: tray, 2: tray}


## The computer's truck and squad (with a Hero when `joined`) and the player's unit `gap` inches away, the same at both tables; or the
## player of seat 1 has the truck. The squad of AoF: Regiments is a block on its tray.
func _armies(sys: String, joined: bool, gap: float, seat := 2) -> Array:
	var gun := {"name": "Rifle", "range_in": 12, "attacks": 2, "count": 3, "rules": []}
	return [_t, _other].map(func(t: SkirmishTable) -> Dictionary:
		var squad := t.unit(sys, seat, "Squad", 3, 1, -20.0, 0.0, gun)
		if joined:
			EquipmentDistributor.attach_hero_to_unit(t.unit(sys, seat, "Hero", 1, 3, -20.0, 1.5, gun), squad)
		var side := {"squad": squad, "truck": t.unit(sys, seat, "Truck", 1, 6, -22.0, 0.0, {}, ["Transport(11)"]),
			"foe": t.unit(sys, 3 - seat, "Foe", 3, 3, -20.0 + gap, 0.0)}
		if sys == "aofr":
			squad.unit_properties.merge({"regiment_mode": true, "base_size_round": 25, "base_width_mm": 25, "base_depth_mm": 25}, true)
			t.main.opr_army_manager.form_regiment(squad).tray.set_meta("network_id", 900)
		var number := 1000   # as spawned ones: a message finds them by their number, the same one at both tables
		for u: GameUnit in [squad] + squad.get_attached_heroes() + [side["truck"], side["foe"]]:
			for m: ModelInstance in u.models:
				if not m.node.get_parent() is RegimentTray:
					m.node.reparent(t.main.object_manager)
				m.node.set_meta("network_id", number)
				number += 1
		return side)


## Everything the host has said about units and pieces reaches the other table.
func _deliver(from_guest := false) -> Array:
	var said := []
	for frame: Dictionary in _t.net.wire:
		var method := str(frame["p"].get("m", "")) if frame["t"] == "rpc" else ""
		if from_guest and frame["t"] == "activation_start" or method in ["sync_unit_embark", "move_object_networked", "move_objects_batch_networked", "sync_regiment_pose", "sync_unit_property",
				"sync_unit_activation", "sync_model_wounds", "sync_regiment_wounds"]:
			said.append(method)
			_other_net._on_raw_command(2 if from_guest else 1, MPCommand.encode(frame["t"], 1, frame["p"], frame.get("n", [])))
	_t.net.wire.clear()
	return said


func _stand(squad: GameUnit) -> Array:
	return squad.get_alive_models_with_attached().map(func(m: ModelInstance) -> Vector3: return m.node.global_position.snappedf(0.001))


## The place and the facing of the squad's tray, nothing for loose models.
func _block(t: SkirmishTable, squad: GameUnit) -> Array:
	var reg: Regiment = t.main.opr_army_manager.regiments.get(squad.unit_id)
	return [] if reg == null else [reg.tray.global_position.snappedf(0.001), reg.tray.facing_dir().snappedf(0.001)]


func _gets_out(sides: Array, said: Array) -> void:
	var here: GameUnit = sides[0]["squad"]
	var there: GameUnit = sides[1]["squad"]
	assert_object(await _t.main._solo_activate_one_ai()).is_same(here)
	assert_object(_t.main.opr_army_manager.transport_of(here)).override_failure_message("\n".join(_t.lines)).is_null()
	said.append_array(_deliver())
	assert_object(_other.main.opr_army_manager.transport_of(there)).override_failure_message("still aboard at the other table: %s" % [said]).is_null()
	assert_array(_other.main.opr_army_manager.cargo_units(sides[1]["truck"])).is_empty()
	assert_bool(there.get_alive_models_with_attached().any(func(m: ModelInstance) -> bool: return m.node.has_meta("embarked"))).is_false()
	assert_array(_stand(there)).override_failure_message("here %s\nthere %s\n%s\n%s" % [_stand(here), _stand(there), said, _other_net.pieces.pieces_by_number()]).is_equal(_stand(here))
	assert_array(_block(_other, there)).override_failure_message("the tray: here %s\nthere %s" % [_block(_t, here), _block(_other, there)]).is_equal(_block(_t, here))
	assert_bool(there.is_activated and here.is_activated).override_failure_message("may act again at one table: %s" % [said]).is_true()


## The computer's passengers get out in their first activation: with somebody to shoot at, and with nobody in range.
func test_who_gets_out_stands_there_at_both_tables(sys: String, joined: bool, gap: float, test_parameters := [
		["gf", false, 38.0], ["gf", true, 38.0], ["gf", true, 9.0], ["aof", true, 38.0],
		["aofr", false, 38.0], ["aofr", true, 38.0], ["aofr", true, 9.0]]) -> void:
	await _two_tables()
	var sides := _armies(sys, joined, gap)
	assert_int(_block(_t, sides[0]["squad"]).size()).override_failure_message("fixture: no block").is_equal(2 if sys == "aofr" else 0)
	for i in 2:
		var side: Dictionary = sides[i]
		side["truck"].activate(1)
		assert_bool([_t, _other][i].main.opr_army_manager.set_unit_embarked(side["squad"], side["truck"], true)).is_true()
	if sys == "aofr":   # turned away there: only the place the first table tells puts it right
		_other.main.opr_army_manager.regiments[sides[1]["squad"].unit_id].tray.rotation.y += 0.5
	await _gets_out(sides, [])


## Wherever the link breaks, the other table has the whole exit or nothing of it: the squad is aboard and has spent nothing, or it
## stands outside where it stands here, once and for all, with its marks. A guest's exit also moves the start its host keeps.
func _whole_or_nothing(sides: Array, keys: Array, told_there: Callable) -> void:
	var here: GameUnit = sides[0]["squad"]
	var there: GameUnit = sides[1]["squad"]
	var before := [_stand(there), told_there.call()]
	assert_object(_other.main.opr_army_manager.transport_of(there)).override_failure_message("fixture: not aboard").is_not_null()
	var frames: Array = _t.net.wire.duplicate(true)
	_t.net.wire.clear()
	var said := []
	for frame: Dictionary in frames:
		said.append(str(frame["p"].get("m", frame["t"])) if frame["p"] is Dictionary else str(frame["t"]))
		if said[-1] in ["sync_log_event", "sync_unit_activation", "sync_turn_state"]:
			continue
		_other_net._on_raw_command(_t.net.my_peer, MPCommand.encode(frame["t"], 1, frame["p"], frame.get("n", [])))
		var aboard: bool = _other.main.opr_army_manager.transport_of(there) != null
		var why := "the link breaks after %s: %s" % [said, "aboard" if aboard else "outside"]
		for member: GameUnit in [there] + there.get_attached_heroes():
			for key: String in keys:
				assert_int(int(member.unit_properties.get(key, -1))).override_failure_message("%s, %s of %s" % [why, key, member.get_name()]) \
					.is_equal(-1 if aboard else 1)
		assert_array(_stand(there)).override_failure_message(why).is_equal(before[0] if aboard else _stand(here))
		assert_array(told_there.call()).override_failure_message(why + ", the start the host keeps").is_equal(before[1] if aboard or before[1].is_empty() else _stand(here))
	assert_object(_other.main.opr_army_manager.transport_of(there)).override_failure_message("still aboard after %s" % [said]).is_null()


func test_the_computers_exit_arrives_whole_or_not_at_all(joined: bool, test_parameters := [[false], [true]]) -> void:
	await _two_tables()
	var sides := _armies("gf", joined, 38.0)
	for i in 2:
		sides[i]["truck"].activate(1)
		assert_bool([_t, _other][i].main.opr_army_manager.set_unit_embarked(sides[i]["squad"], sides[i]["truck"], true)).is_true()
	_t.net.wire.clear()
	assert_object(await _t.main._solo_activate_one_ai()).is_same(sides[0]["squad"])
	_whole_or_nothing(sides, ["moved_round", "act_moved_round"], func() -> Array: return [])


## This table is a guest's, the other one its host's.
func test_a_guests_exit_arrives_whole_or_not_at_all(joined: bool, test_parameters := [[false], [true]]) -> void:
	var sides: Array = (await _aboard("gf", joined))[0]
	_guest_and_host()
	assert_bool(await _t.start(sides[0]["squad"])).override_failure_message("\n".join(_t.lines)).is_true()
	_deliver(true)
	_t.disembark(sides[0]["squad"])
	_whole_or_nothing(sides, TransportExit.MARKS, _kept_start.bind(sides[1]["squad"]))


## Every table gets a guest's new start inside the exit. Its host keeps it, with the places outside; another guest's table drops it.
func test_only_the_host_keeps_the_start_inside_an_exit(host: bool, test_parameters := [[true], [false]]) -> void:
	var sides: Array = (await _aboard("gf", false))[0]
	_guest_and_host()
	_other_net.is_host = host
	assert_bool(await _t.start(sides[0]["squad"])).is_true()
	_t.net.wire.clear()   # the word of the start itself goes to the host alone, as before
	_t.disembark(sides[0]["squad"])
	_deliver(true)
	assert_array(_stand(sides[1]["squad"])).override_failure_message("fixture: the exit did not arrive").is_equal(_stand(sides[0]["squad"]))
	assert_array(_kept_start(sides[1]["squad"])).is_equal(_stand(sides[0]["squad"]) if host else [])


## Where the host's record of seat 1 has the models of `there` begin; [] without a record.
func _kept_start(there: GameUnit) -> Array:
	var rows: Dictionary = CoreActivation.told_start(1).get("rows", {})
	return [] if rows.is_empty() else there.get_alive_models_with_attached().map(func(m: ModelInstance) -> Vector3:
		return rows.get(int(m.node.get_meta("network_id")), [Vector3.INF])[0].snappedf(0.001))


## The same exit told again, and one that arrives for a unit that stands outside already.
func test_an_exit_told_twice_changes_nothing() -> void:
	var sides: Array = (await _aboard("gf", true))[0]
	_guest_and_host()
	assert_bool(await _t.start(sides[0]["squad"])).is_true()
	_deliver(true)
	_t.disembark(sides[0]["squad"])
	var frames: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == "sync_unit_embark")
	assert_array(frames).has_size(1)
	_deliver(true)
	var once := [_stand(sides[1]["squad"]), sides[1]["squad"].unit_properties.duplicate(true)]
	_t.net.wire.append(frames[0])
	_deliver(true)
	assert_array([_stand(sides[1]["squad"]), sides[1]["squad"].unit_properties]).is_equal(once)


## A Sort Table that the exit's table had not seen yet has sent everybody home: the places are dropped, and with them the new start the
## host would keep and the marks of the round.
func test_an_exit_behind_a_sort_brings_nothing() -> void:
	var sides: Array = (await _aboard("gf", false))[0]
	_guest_and_host()
	assert_bool(await _t.start(sides[0]["squad"])).is_true()
	_deliver(true)
	for net: Node in [_t.net, _other_net]:
		net.table_number.take_over(["a room", 1])   # now, for in a room the start would wait for the host: the exit says which table it is for
	_t.disembark(sides[0]["squad"])
	var there: GameUnit = sides[1]["squad"]
	var kept := _kept_start(there)
	assert_array(kept).override_failure_message("fixture: the host has no start").is_not_empty()
	assert_bool(_other.main.opr_army_manager.set_unit_embarked(there, null, false)).is_true()   # as the sort does
	var home := _stand(there)
	_other_net.table_number.sorts += 1
	_deliver(true)
	assert_array(_stand(there)).is_equal(home)
	assert_array(_kept_start(there)).override_failure_message("the host keeps %s, not %s" % [_kept_start(there), kept]).is_equal(kept)
	for key: String in TransportExit.MARKS:
		assert_bool(there.unit_properties.has(key)).override_failure_message(key).is_false()


## No table searches a place for an exit that came by message: whoever has no place in it stands where the unit had got in.
func test_an_exit_with_too_few_places_starts_no_search(told: Array, test_parameters := [[[]], [[0]], [[0, 2]]]) -> void:
	var sides: Array = (await _aboard("gf", false))[0]
	_guest_and_host()
	var there: GameUnit = sides[1]["squad"]
	var want := (there.unit_properties["embark_return_spots"] as Array).map(func(s: Array) -> Vector3: return Vector3(s[0], s[1], s[2]).snappedf(0.001))
	assert_bool(await _t.start(sides[0]["squad"])).is_true()
	_t.disembark(sides[0]["squad"])
	for frame: Dictionary in _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == "sync_unit_embark"):
		var at: Array = frame["p"]["a"][3]["at"]
		frame["p"]["a"][3]["at"] = told.reduce(func(out: Array, i: int) -> Array: return out + at.slice(i * 4, i * 4 + 4), [])
	for i: int in told:
		want[i] = _stand(sides[0]["squad"])[i]
	_deliver(true)
	assert_object(_other.main.opr_army_manager.transport_of(there)).is_null()
	assert_array(_stand(there)).is_equal(want)


func _guest_and_host() -> void:
	_t.net.is_host = false
	_t.net.my_peer = 2
	_other_net.is_host = true
	_other_net.my_slot = 1
	_other_net.peer_to_slot = {2: 1}
	_other_net.validated_peers[2] = true
	_other.main.network_manager = _other_net
	_other_net.command_received.connect(_other.main._on_network_command)


## From the deployment on: the computer loads its truck, and in the battle the squad gets out.
func test_the_computers_deployment_loads_the_truck_at_both_tables(joined: bool, test_parameters := [[false], [true]]) -> void:
	await _two_tables()
	var sides := _armies("gf", joined, 38.0)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_t.main.solo_controller.deploy_begin(Rect2(-0.5, -0.5, 1.0, 1.0), [], Callable(), Callable(), 4711)
	assert_object(_t.main.opr_army_manager.transport_of(sides[0]["squad"])).is_same(sides[0]["truck"])
	var said := _deliver()
	assert_object(_other.main.opr_army_manager.transport_of(sides[1]["squad"])) \
		.override_failure_message("not aboard at the other table: %s" % [said]).is_same(sides[1]["truck"])
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	sides[0]["truck"].activate(1)
	await _gets_out(sides, said)


## The player's squad is aboard the player's truck at both tables. The second list names what spilled at the other table.
func _aboard(sys: String, joined: bool) -> Array:
	await _two_tables()
	var sides := _armies(sys, joined, 38.0, 1)
	for i in 2:
		assert_bool([_t, _other][i].main.opr_army_manager.set_unit_embarked(sides[i]["squad"], sides[i]["truck"], true)).is_true()
	var spilled := []
	_other.main.opr_army_manager.transport_cargo_spilled.connect(func(_truck: GameUnit, units: Array) -> void: spilled.append_array(units))
	return [sides, spilled]


func _same_places(sides: Array, said: Array) -> void:
	var here: GameUnit = sides[0]["squad"]
	var there: GameUnit = sides[1]["squad"]
	assert_array(_t.main.opr_army_manager.cargo_units(sides[0]["truck"]) + _other.main.opr_army_manager.cargo_units(sides[1]["truck"])).is_empty()
	assert_array(_stand(there)).override_failure_message("here %s\nthere %s\n%s" % [_stand(here), _stand(there), said]).is_equal(_stand(here))
	assert_array(_block(_other, there)).override_failure_message("the tray: here %s\nthere %s" % [_block(_t, here), _block(_other, there)]).is_equal(_block(_t, here))


## The wheel's Delete on a loaded truck: nobody aboard is Shaken or tested at either table.
func test_a_removed_transport_puts_its_passengers_down_at_both_tables(sys: String, joined: bool, test_parameters := [
		["gf", false], ["gf", true], ["aof", true], ["aofr", false], ["aofr", true]]) -> void:
	var set_up: Array = await _aboard(sys, joined)
	var sides: Array = set_up[0]
	Transports.remove(_t.main, sides[0]["truck"])
	var said := _deliver()
	assert_bool(sides[0]["truck"].is_destroyed() and sides[1]["truck"].is_destroyed()).override_failure_message("still on a table: %s" % [said]).is_true()
	assert_array(set_up[1]).override_failure_message("taken for destroyed at the other table: %s" % [said]).is_empty()
	assert_bool(sides[0]["squad"].is_shaken or sides[1]["squad"].is_shaken).is_false()
	_same_places(sides, said)


## A truck that is destroyed still spills its passengers at the other table.
func test_a_destroyed_transport_still_spills_at_both_tables() -> void:
	var set_up: Array = await _aboard("gf", true)
	var sides: Array = set_up[0]
	Transports.destroy(_t.main, sides[0]["truck"])
	_deliver()
	assert_array(set_up[1]).is_equal([sides[1]["squad"]])
	assert_bool(sides[0]["squad"].is_shaken and sides[1]["squad"].is_shaken).is_true()


## Each table puts the passengers of a destroyed truck down by itself, and a base in the way at one of them sends them elsewhere there.
## Where they stand at their own player's table holds at both, whoever has destroyed the truck.
func test_a_wrecks_passengers_stand_in_one_place(sys: String, joined: bool, by_host: bool, test_parameters := [
		["gf", false, false], ["gf", true, true], ["aofr", true, false]]) -> void:
	var set_up: Array = await _aboard(sys, joined)
	var sides: Array = set_up[0]
	if sys == "aofr":   # a transport of a real list stands on a tray of its own
		for i in 2:
			sides[i]["truck"].unit_properties.merge({"regiment_mode": true, "base_width_mm": 60, "base_depth_mm": 100}, true)
			[_t, _other][i].main.opr_army_manager.form_regiment(sides[i]["truck"]).tray.set_meta("network_id", 901)
		_t.main.opr_army_manager.network_manager = _t.net
	var first := 0
	if by_host:   # the passengers are a guest's, their host has destroyed the truck
		first = 1
		_guest_and_host()
		_t.net.validated_peers[1] = true
	Transports.destroy([_t, _other][first].main, sides[first]["truck"])
	var taken := _stand(sides[first]["squad"])
	for i in taken.size():   # there a base already stands where they would go
		sides[1 - first]["foe"].models[i % 3].node.global_position = taken[i]
	if by_host:
		_other_net.broadcast_model_wounds(sides[1]["truck"].models[0])
		for frame: Dictionary in _other_net.wire.filter(func(f: Dictionary) -> bool: return f["p"].get("m") == "sync_model_wounds"):
			_t.net._on_raw_command(1, MPCommand.encode(frame["t"], 1, frame["p"], frame.get("n", [])))
	await get_tree().process_frame
	var said := _deliver(by_host)
	assert_array(set_up[1]).override_failure_message("not taken for a wreck at the other table: %s" % [said]).is_equal([sides[1]["squad"]])
	assert_bool(sides[0]["squad"].is_shaken and sides[1]["squad"].is_shaken).is_true()
	_same_places(sides, said)


## The host destroys a guest's truck and sorts the table at once: both words reach the guest together. Everybody is at home then, and the
## guest does not send its passengers back to the wreck.
func test_a_sort_right_behind_a_wreck_is_the_last_word(sorted: bool, test_parameters := [[true], [false]]) -> void:
	var sides: Array = (await _aboard("gf", false))[0]
	_guest_and_host()
	_t.net.validated_peers[1] = true
	Transports.destroy(_other.main, sides[1]["truck"])
	_other_net.broadcast_model_wounds(sides[1]["truck"].models[0])
	if sorted:
		_other_net.wire.append({"t": "rpc", "p": {"m": "sync_sort_table", "a": [0, true, 0]}, "n": _other_net.table_number.stamp()})
	for frame: Dictionary in _other_net.wire.filter(func(f: Dictionary) -> bool: return f["p"].get("m") in ["sync_model_wounds", "sync_sort_table"]):
		_t.net._on_raw_command(1, MPCommand.encode(frame["t"], 1, frame["p"], frame.get("n", [])))
	assert_bool(sides[0]["squad"].is_shaken).override_failure_message("fixture: no spill at the guest's").is_true()
	assert_int(_t.net.table_number.sorts).is_equal(int(sorted))
	await get_tree().process_frame
	var told: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"].get("m") == "sync_unit_embark")
	assert_int(told.size()).is_equal(int(not sorted))


## A passenger falls at the other table while the word of their places is on its way: it stays on the army tray, the rest take their places.
func test_a_passenger_that_has_fallen_meanwhile_stays_off_the_table() -> void:
	var sides: Array = (await _aboard("gf", false))[0]
	Transports.destroy(_t.main, sides[0]["truck"])
	await get_tree().process_frame
	var words: Array = _t.net.wire.duplicate()
	var places := func(f: Dictionary) -> bool: return f["p"].get("m") == "sync_unit_embark"
	assert_array(words.filter(places)).has_size(1)
	_t.net.wire = words.filter(func(f: Dictionary) -> bool: return not places.call(f))
	_deliver()
	var there: GameUnit = sides[1]["squad"]
	var fallen: ModelInstance = there.models[1]
	_other.main.radial_menu_controller._kill_loose_to_tray(fallen, there)
	var parked := fallen.node.global_position
	_t.net.wire = words.filter(places)
	_deliver()
	assert_vector(fallen.node.global_position).is_equal(parked)
	var here := _stand(sides[0]["squad"])
	assert_array(_stand(there)).is_equal([here[0], here[2]])
