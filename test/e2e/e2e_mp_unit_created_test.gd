extends GdUnitTestSuite
## E2E — a unit MINTED mid-game (reinforcement / split / spawn) has to survive the wire.
##
## THE CHANNEL UNDER TEST. scripts/network_manager.gd's "Runtime Unit Creation" block (see the
## header comment there) gives a mid-game unit its own one-shot message instead of dragging it
## through the whole-army batch: build_unit_created_payload / broadcast_unit_created /
## sync_unit_created, guarded by a per-slot BAND authority (may_create_units_for_slot) so a peer can
## only mint ids in a band it owns, an in-flight guard so a duplicate delivery arriving mid-build
## can't double the models, and the restore lock so a creation queues behind a concurrent army
## build instead of racing it.
##
## This suite drives those REAL bodies against the REAL main.tscn (opr_army_manager, object_manager,
## save_manager all live), with only the actual socket send swapped for a recorder — see
## test/e2e/recording_net.gd for exactly what layer that double sits at and why.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RecordingNet := preload("res://test/e2e/recording_net.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const PresenceFrames := preload("res://test/support/presence_frames.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")

## Models that are on their way until the test lets them arrive.
class WaitingModels extends ModelLibrary:
	signal arrived
	func ensure_models(_specs: Array) -> void:
		await arrived


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _net: RecordingNet


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_net = auto_free(RecordingNet.new())
	_main.add_child(_net)
	_net.army_manager = _main.opr_army_manager
	_main.opr_army_manager.network_manager = _net
	_main.network_manager = _net


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_net = null


## A 2-model unit whose model nodes look like REAL spawned OPR models (groups + metas), because
## save_manager._serialize_object keys off "opr_unit" group membership and "game_unit" meta
## (save_manager.gd:188) — a fixture without them would silently serialize to an empty dict.
func _make_created_unit(slot: int, unit_name: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = GameUnit.generate_unit_id()
	u.unit_properties = {"player_id": slot, "name": unit_name, "quality": 4, "defense": 4}
	for i in 2:
		var n := Node3D.new()
		n.name = "%s_m%d" % [unit_name, i]
		n.add_to_group("selectable")
		n.add_to_group("opr_unit")
		_main.object_manager.add_child(n)
		n.global_position = Vector3(0.3 * i, 0.0, 0.5)
		n.set_meta("network_id", slot * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE + 900 + i)
		n.set_meta("model_index", i)
		n.set_meta("game_unit", u)
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		m.model_index = i
		m.node = n
		u.models.append(m)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## Simulates "this unit was never on the receiving table": erase it from the unit registry and free
## its model nodes (free(), not queue_free() — the later table count has to be deterministic, not
## waiting on a frame). The `u` handle itself and any dict already captured from it (a payload) stay
## valid — only the live table state is rolled back.
func _forget_unit(u: GameUnit) -> void:
	_main.opr_army_manager.game_units.erase(u.unit_id)
	for model in u.models:
		var m := model as ModelInstance
		if m == null or m.node == null or not is_instance_valid(m.node):
			continue
		var n := m.node
		var parent := n.get_parent()
		if parent != null:
			parent.remove_child(n)
		n.free()


## How many of object_manager's children carry a network_id meta in `net_ids`.
func _models_on_table(net_ids: Array) -> int:
	var count := 0
	for child in _main.object_manager.get_children():
		if not child.is_queued_for_deletion() and child.has_meta("network_id") and net_ids.has(child.get_meta("network_id")):
			count += 1
	return count


func test_a_created_unit_goes_out_exactly_once(timeout := 120000) -> void:
	var u := _make_created_unit(1, "Reinforcements")
	_net.broadcast_unit_created(u, "reinforcement")
	assert_int(_net.sent.size()) \
		.override_failure_message("a mid-game creation must go out exactly once (sent: %s)" % str(_net.sent)) \
		.is_equal(1)
	var msg: Dictionary = _net.sent[0]
	assert_str(str(msg.get("m", ""))).is_equal("sync_unit_created")
	assert_int(int(msg.get("t", -1))).is_equal(0)
	var payload: Dictionary = (msg.get("a", []) as Array)[0]
	assert_int(int(payload.get("v", -1))).is_equal(1)
	assert_str(str(payload.get("origin", ""))).is_equal("reinforcement")
	assert_int(int(payload.get("player_id", -1))).is_equal(1)
	var unit_dict: Dictionary = payload.get("unit", {})
	assert_str(str(unit_dict.get("unit_id", ""))).is_equal(u.unit_id)
	var objects: Array = payload.get("objects", [])
	assert_int(objects.size()) \
		.override_failure_message("2 live models must produce 2 wire objects (objects: %s)" % str(objects)) \
		.is_equal(2)
	for i in objects.size():
		var obj: Dictionary = objects[i]
		assert_str(str(obj.get("type", ""))) \
			.override_failure_message("a created-unit model must serialize as an opr_unit object (got: %s)" % str(obj)) \
			.is_equal("opr_unit")
		var want_nid: int = 1 * OPRArmyManager.OPR_NET_ID_SLOT_STRIDE + 900 + i
		assert_int(int(obj.get("network_id", -1))) \
			.override_failure_message("object %d lost its network_id on the way to the wire (obj: %s)" % [i, str(obj)]) \
			.is_equal(want_nid)


func test_solo_without_peers_sends_nothing(timeout := 120000) -> void:
	_net.active = false
	var u := _make_created_unit(1, "Solo Split")
	_net.broadcast_unit_created(u, "split")
	assert_array(_net.sent) \
		.override_failure_message("an offline session must never touch the wire (sent: %s)" % str(_net.sent)) \
		.is_empty()


func test_a_peer_may_not_mint_in_another_peers_band(timeout := 120000) -> void:
	_net.my_slot = 2
	_net.session_host = true
	_net.peer_to_slot = {77: 1}  # a live peer holds slot 1
	var foreign := _make_created_unit(1, "Not Mine")
	_net.broadcast_unit_created(foreign, "spawn")
	assert_array(_net.sent) \
		.override_failure_message("slot 1 is occupied by a live peer — this client must refuse to mint ids in that band (sent: %s)" % str(_net.sent)) \
		.is_empty()

	var own := _make_created_unit(2, "Mine")
	_net.broadcast_unit_created(own, "spawn")
	assert_int(_net.sent.size()) \
		.override_failure_message("a slot-2 client creating a slot-2 unit is its own band and must go out (sent: %s)" % str(_net.sent)) \
		.is_equal(1)

	assert_bool(_net.may_create_units_for_slot(3)) \
		.override_failure_message("the host owns every band nobody has joined") \
		.is_true()
	_net.session_host = false
	assert_bool(_net.may_create_units_for_slot(3)) \
		.override_failure_message("a guest owns only its own band, not an unclaimed one") \
		.is_false()
	assert_bool(_net.may_create_units_for_slot(2)) \
		.override_failure_message("a guest must always be able to mint in its own band") \
		.is_true()


func test_the_receiver_builds_an_equivalent_unit(timeout := 120000) -> void:
	var u := _make_created_unit(1, "Fresh Squad")
	var payload := _net.build_unit_created_payload(u, "split")
	var want_ids: Array = []
	var want_pos: Array = []
	for model in u.models:
		var m := model as ModelInstance
		want_ids.append(int(m.node.get_meta("network_id")))
		want_pos.append(m.node.global_position)
	_forget_unit(u)

	await _net.sync_unit_created(payload)
	await _runner.simulate_frames(4)

	assert_bool(_main.opr_army_manager.game_units.has(payload.get("unit", {}).get("unit_id", ""))) \
		.override_failure_message("the receiver never registered the unit it was sent (payload: %s)" % str(payload)) \
		.is_true()
	var built: GameUnit = _main.opr_army_manager.game_units[payload["unit"]["unit_id"]]
	assert_int(built.models.size()) \
		.override_failure_message("the rebuilt unit does not have both models (models: %d)" % built.models.size()) \
		.is_equal(2)
	assert_str(str(built.unit_properties.get("name", ""))).is_equal("Fresh Squad")
	assert_int(int(built.unit_properties.get("player_id", -1))).is_equal(1)

	for i in built.models.size():
		var bm := built.models[i] as ModelInstance
		assert_bool(bm.node != null and is_instance_valid(bm.node)) \
			.override_failure_message("rebuilt model %d has no live node" % i) \
			.is_true()
		assert_int(int(bm.node.get_meta("network_id", -1))) \
			.override_failure_message("rebuilt model %d's network_id does not match the wire (want %s)" % [i, str(want_ids)]) \
			.is_equal(int(want_ids[i]))
		assert_bool(bm.node.has_meta("game_unit")) \
			.override_failure_message("rebuilt model %d has no game_unit meta — later systems (selection, save) key off it" % i) \
			.is_true()
		assert_bool(bm.node.has_meta("model_index")) \
			.override_failure_message("rebuilt model %d has no model_index meta" % i) \
			.is_true()
		assert_float(bm.node.global_position.distance_to(want_pos[i])) \
			.override_failure_message("rebuilt model %d landed off its sent position (at %s, wanted %s)" % [i, str(bm.node.global_position), str(want_pos[i])]) \
			.is_less(0.001)

	# The session stays LIVE for this assertion on purpose. Silencing the double (active = false)
	# would make it pass for the wrong reason — every broadcast_* refuses offline, so an echo could
	# not have gone out either way. What has to be true is narrower and stronger: with the wire
	# open, building a received creation must not put a creation back ON it, or two peers would
	# bounce the same unit at each other forever. Presence traffic (cursor/camera, main._broadcast_presence)
	# legitimately flows on that same live wire, so the check names the message instead of the count.
	var echoed: Array = []
	for e in _net.sent:
		if str((e as Dictionary).get("m", "")) == "sync_unit_created":
			echoed.append(e)
	assert_array(echoed) \
		.override_failure_message("a receiver echoed the creation it just built back onto the wire — two peers would bounce the same unit at each other (sent: %s)" % str(_net.sent)) \
		.is_empty()


func test_the_same_creation_twice_builds_one_unit(timeout := 120000) -> void:
	var u := _make_created_unit(1, "Echoed Unit")
	var payload := _net.build_unit_created_payload(u, "split")
	var want_ids: Array = []
	for model in u.models:
		want_ids.append(int((model as ModelInstance).node.get_meta("network_id")))
	_forget_unit(u)
	var unit_id: String = str(payload["unit"]["unit_id"])

	await _net.sync_unit_created(payload)
	# The model layer has its own second net (find_by_network_id rebinds instead of duplicating —
	# see the doc comment on sync_unit_created), so a duplicate build would still land on 2 models,
	# not 4, and would still leave game_units.has(unit_id) true. What that second net does NOT
	# catch is the unit-level rebuild it would be papering over: a second GameUnit.from_dict would
	# replace the registered GameUnit with a fresh, unrelated instance mid-game (dropping whatever
	# the first instance had accumulated — activation state, wounds already resolved this round —
	# for a "duplicate" a live in-flight guard should have refused outright). So the real proof
	# the guard did its job is IDENTITY: the SAME GameUnit object before and after the repeat.
	var first_built: GameUnit = _main.opr_army_manager.game_units.get(unit_id, null)
	await _net.sync_unit_created(payload)
	await _runner.simulate_frames(4)

	assert_bool(_main.opr_army_manager.game_units.has(unit_id)) \
		.override_failure_message("the unit never got registered at all") \
		.is_true()
	assert_int(_models_on_table(want_ids)) \
		.override_failure_message("the same wire delivery arriving twice built the models twice instead of being dropped as already-here") \
		.is_equal(2)
	assert_object(_main.opr_army_manager.game_units.get(unit_id, null)) \
		.override_failure_message("the same wire delivery arriving twice replaced the registered GameUnit with a freshly rebuilt one instead of being dropped — a duplicate delivery silently reset the unit's live state") \
		.is_same(first_built)


func test_a_second_delivery_inside_the_build_window_is_dropped(timeout := 120000) -> void:
	var u := _make_created_unit(1, "Racing Unit")
	var payload := _net.build_unit_created_payload(u, "split")
	var want_ids: Array = []
	for model in u.models:
		want_ids.append(int((model as ModelInstance).node.get_meta("network_id")))
	_forget_unit(u)

	_net.sync_unit_created(payload)  # bare call: starts building, does not finish this frame
	await get_tree().process_frame
	await _net.sync_unit_created(payload)  # arrives while the first build is still in flight
	await _runner.simulate_frames(6)

	assert_int(_models_on_table(want_ids)) \
		.override_failure_message("a duplicate delivery landing INSIDE the build window (before the unit is registered) must be dropped by the in-flight guard, not raced into a double build") \
		.is_equal(2)


func test_an_unknown_wire_version_is_refused(timeout := 120000) -> void:
	var u := _make_created_unit(1, "Future Unit")
	var payload := _net.build_unit_created_payload(u, "split")
	_forget_unit(u)
	payload["v"] = 99

	await _net.sync_unit_created(payload)

	assert_bool(_main.opr_army_manager.game_units.has(payload["unit"]["unit_id"])) \
		.override_failure_message("a wire version this build does not understand must be refused, not half-built") \
		.is_false()


func test_a_creation_waits_for_an_army_build_instead_of_racing_it(timeout := 120000) -> void:
	var u := _make_created_unit(1, "Queued Unit")
	var payload := _net.build_unit_created_payload(u, "split")
	_forget_unit(u)
	var unit_id: String = str(payload["unit"]["unit_id"])

	await _main.save_manager.begin_restore()  # someone else holds the restore lock
	_net.sync_unit_created(payload)  # bare call: must queue behind the lock, not race it
	await get_tree().process_frame
	await get_tree().process_frame
	assert_bool(_main.opr_army_manager.game_units.has(unit_id)) \
		.override_failure_message("a creation delivered while the restore lock is held must WAIT for it, not build concurrently") \
		.is_false()

	_main.save_manager.end_restore()
	await _runner.simulate_frames(6)
	assert_bool(_main.opr_army_manager.game_units.has(unit_id)) \
		.override_failure_message("once the restore lock is released the queued creation must complete") \
		.is_true()


func test_a_wire_created_unit_comes_back_in_the_full_state_sync(timeout := 120000) -> void:
	# THE REJOIN COUNTER-PROOF: a unit created mid-game must be indistinguishable, to a LATER
	# joiner's full state sync, from a unit that was always here.
	var u := _make_created_unit(1, "Midgame Unit")
	var payload := _net.build_unit_created_payload(u, "split")
	var want_ids: Array = []
	for model in u.models:
		want_ids.append(int((model as ModelInstance).node.get_meta("network_id")))
	_forget_unit(u)
	await _net.sync_unit_created(payload)
	await _runner.simulate_frames(4)
	var unit_id: String = str(payload["unit"]["unit_id"])

	var state: Dictionary = _main.save_manager.serialize_game_state()

	var found_unit := false
	for unit_data in state.get("game_units", []):
		if str((unit_data as Dictionary).get("unit_id", "")) == unit_id:
			found_unit = true
			break
	assert_bool(found_unit) \
		.override_failure_message("a unit created mid-game is MISSING from serialize_game_state() — a player who joins after the creation would never see it (state game_units: %s)" % str(state.get("game_units", []))) \
		.is_true()

	var found_nids: Array = []
	for obj_data in state.get("objects", []):
		var nid := int((obj_data as Dictionary).get("network_id", -1))
		if want_ids.has(nid):
			found_nids.append(nid)
	assert_int(found_nids.size()) \
		.override_failure_message("a unit created mid-game left models MISSING from serialize_game_state()'s objects — a rejoining player would see the unit's card but an empty spot on the table (found: %s, want: %s)" % [str(found_nids), str(want_ids)]) \
		.is_equal(2)


func _army_frame(peer: int, method: String, args: Array) -> void:
	_net._on_raw_command(peer, MPCommand.encode("rpc", 1, {"m": method, "a": args}))


func test_army_stream_checks_every_frame_against_the_peer_map() -> void:
	_net.peer_to_slot = {1: 1, 42: 2}
	var seen := []
	_net.remote_army_header_received.connect(func(slot, _name, _count): seen.append(["header", slot]))
	_net.remote_army_unit_received.connect(func(_unit, _objects, slot): seen.append(["unit", slot]))
	_net.remote_army_complete_received.connect(func(slot, _rules, _spells): seen.append(["end", slot]))
	for pair in [[42, 1], [1, 2], [3, 3], [42, 3], [1, 0], [1, 1], [42, 2], [1, 3]]:
		var peer: int = pair[0]
		var seat: int = pair[1]
		var data := {"unit_id": "test", "unit_properties": {"player_id": seat}}
		_army_frame(peer, "sync_army_header", [seat, "Army", 1])
		_army_frame(peer, "sync_army_unit", [data, [], seat])
		_army_frame(peer, "sync_army_complete", [seat, {}])
	assert_array(seen).is_equal([
		["header", 1], ["unit", 1], ["end", 1],
		["header", 2], ["unit", 2], ["end", 2],
		["header", 3], ["unit", 3], ["end", 3]])


func test_army_unit_must_own_its_models_and_tray() -> void:
	_net.peer_to_slot = {1: 1, 42: 2}
	var seen := []
	_net.remote_army_unit_received.connect(func(data, _objects, _slot): seen.append(data.unit_id))
	var u := _make_created_unit(2, "Guest")
	var other := _make_created_unit(1, "Host")
	var payload := _net.build_unit_created_payload(u)
	var data: Dictionary = payload.unit
	var objects: Array = payload.objects
	_army_frame(42, "sync_army_unit", [data, objects, 2])
	for bad in [{"unit_properties": {"player_id": 1}}, {"unit_id": other.unit_id},
			{"regiment": {"network_id": 1000005}}, {"models": [{"properties": {"player_id": 1}}]}]:
		_army_frame(42, "sync_army_unit", [data.merged(bad, true), objects, 2])
	for bad in [{"network_id": 1000005}, {"game_unit_id": other.unit_id}, {"player_id": 1}]:
		_army_frame(42, "sync_army_unit", [data, [objects[0].merged(bad, true)], 2])
	assert_array(seen).is_equal([u.unit_id])


func test_foreign_army_is_refused_before_local_import_or_send() -> void:
	_net.peer_to_slot = {1: 1, 42: 2}
	_net.session_host = false
	_net.my_slot = 2
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Other seat"
	await _main._on_opr_army_imported(army, 1)
	assert_bool(_main.opr_army_manager.armies.has(1)).is_false()
	_net.sent.clear()
	await _net.broadcast_army_batched([], [], 0, army.name, {})
	await _net.broadcast_army_batched([], [[]], 2, army.name, {})
	await _net.broadcast_army_batched([], [], 1, army.name, {})
	await _net.broadcast_army_batched([{"unit_id": "foreign", "unit_properties": {"player_id": 1}}], [[]], 2, army.name, {})
	var stray: Array = PresenceFrames.without_presence(_net.sent)
	assert_array(stray).override_failure_message("a refused foreign army sent something other than presence: %s" % str(stray)).is_empty()
	var payload := _net.build_unit_created_payload(_make_created_unit(2, "Guest"))
	await _net.broadcast_army_batched([payload.unit], [payload.objects], 2, army.name, {})
	# The table also broadcasts presence while the batch timer runs; every other frame must be the stream.
	var frames: Array = PresenceFrames.without_presence(_net.sent).map(
		func(frame: Dictionary) -> String: return str(frame.m))
	assert_array(frames).override_failure_message("the allowed army stream sent something other than its three frames: %s" % str(_net.sent)) \
		.is_equal(["sync_army_header", "sync_army_unit", "sync_army_complete"])


## A caster's spell list is read from the army book at import, so only the importing table has it. The stream has to
## carry it: without it the other table's state (what a returning guest gets) and its save file have none.
func test_a_streamed_armys_spells_reach_the_other_table() -> void:
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT   # a seat may bring its army now
	_net.peer_to_slot = {1: 1, 42: 2}
	_net.session_host = false
	_net.my_slot = 2
	var army := OPRApiClient.OPRArmy.new()
	army.name = "Guest army"
	army.spells.append({"name": "Stone Skin", "threshold": 1, "effect": "Pick one friendly unit."})
	var guest_unit := _make_created_unit(2, "Guest Caster")
	_main.opr_army_manager.armies[2] = army
	var payload := _net.build_unit_created_payload(guest_unit)
	await _net.broadcast_army_batched([payload.unit], [payload.objects], 2, army.name, {})
	var frames := _net.sent.filter(func(f) -> bool: return str(f.m).begins_with("sync_army_"))
	assert_int(frames.size()).is_equal(3)
	# the host's table: it has never seen this army
	_main.opr_army_manager.clear_all()
	_net.session_host = true
	_net.my_slot = 1
	ArmyImportFlow.wire_army_receivers(_main, _net)
	for frame in frames:
		_army_frame(42, frame.m, frame.a)
	for i in 600:
		if _main.opr_army_manager.get_game_unit_by_id(guest_unit.unit_id) != null and not ArmyImportFlow.army_syncing(_main):
			break
		await _runner.simulate_frames(1)
	var landed: GameUnit = _main.opr_army_manager.get_game_unit_by_id(guest_unit.unit_id)
	assert_object(landed).is_not_null()
	assert_array(_main.opr_army_manager.get_spells_for_unit(landed)).is_equal(army.spells)
	assert_array(_main.save_manager.serialize_game_state().get("player_spells", {}).get(2, [])).is_equal(army.spells)


## How often this table has said that the sort took the unit off, and how often it has told the others.
func _named_as_gone() -> Array:
	const LINE := "Sort Table: Split Squad leaves the table, made by a rule during the battle"
	return [_main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e.text) == LINE).size(),
		_net.sent.filter(func(w: Dictionary) -> bool: return w.m == "sync_log_event" and w.a[1] == LINE).size()]


## The unit of another table on its way to this one: [its creation message, the ids of its figures].
func _on_its_way(unit_name := "Split Squad") -> Array:
	var u := _make_created_unit(1, unit_name)
	u.is_activated = true
	u.unit_properties.merge({"moved_round": 1, "origin": "split", "origin_round": 1})
	var payload := _net.build_unit_created_payload(u, "split")
	var figures: Array = u.models.map(func(m: ModelInstance) -> int: return m.node.get_meta("network_id"))
	_forget_unit(u)
	return [payload, figures]


func _leave_the_room() -> void:
	_net.disconnect_game()
	_net.active = false


## A unit that a rule made at another table, and a Sort Table that came before its message or while it is built here. At its maker's table the sort
## took it off again, so it does not stand here either, not even in a save that is made meanwhile. The table that sorts names it, once for the room.
## Whoever leaves the room keeps the board, and with it what is still being built and what a sort has taken off.
@warning_ignore("unused_parameter")
func test_a_unit_that_a_sort_has_overtaken_is_not_here(sort: String, sorts_here: bool, test_parameters := [
		["before", true], ["before", false], ["while it waits for an army", true], ["while its models are on their way", true], ["twice while its models are on their way", true],
		["while they are on their way and the line is down", true], ["after its first figure", true], ["none", true],
		["while they are on their way, then the room is left", true], ["once the room is left, while they are on their way", true],
		["none, but the room is left while they are on their way", true]]) -> void:
	_net.remote_unit_created.connect(_main.get_node("NetworkManager").remote_unit_created.emit)   # main listens there
	_make_created_unit(2, "Bystanders")
	var way := _on_its_way()
	var payload: Dictionary = way[0]
	var id: String = payload["unit"]["unit_id"]
	_net.is_host = sorts_here
	_net.table_number.take_over(["room", 1])
	var written: Array = _net.table_number.stamp()
	if sort == "before":
		_net.table_number.sorts += 1
	var army: OPRArmyManager = _main.opr_army_manager
	var library: ModelLibrary = army.model_library
	var models: WaitingModels = auto_free(WaitingModels.new())
	var saver: SaveManager = _main.save_manager
	var army_is_built: int = await saver.begin_restore(saver.Restore.IMPORT) if sort.contains("waits for an army") else -1
	if sort.contains("on their way") or army_is_built >= 0:
		army.model_library = models
		payload["unit"]["unit_properties"]["faction_folder"] = "human_inquisition"
	_net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": "sync_unit_created", "a": [payload]}, written))
	assert_bool(saver.is_restore_in_flight()).override_failure_message("is it being built").is_equal(sort != "before")
	if sort == "after its first figure":
		for i in 20:
			if _models_on_table(way[1]) > 0:
				break
			await _runner.simulate_frames(1)
		assert_int(_models_on_table(way[1])).override_failure_message("fixture: not half built").is_equal(1)
	elif sort != "before":
		assert_object(army.get_game_unit_by_id(id)).override_failure_message("fixture: built at once").is_null()
	_net.active = not sort.contains("the line is down")
	if sort.begins_with("once the room is left") or sort.begins_with("none, but"):
		_leave_the_room()
	if sort != "before" and not sort.begins_with("none"):
		_main.object_manager._network_manager = _net
		for i in (2 if sort.begins_with("twice") else 1):
			_main.object_manager.sort_table()
	if sort.ends_with("then the room is left"):
		_leave_the_room()
	models.arrived.emit()
	if army_is_built >= 0:
		saver.end_restore(army_is_built)   # nothing is fetched for a unit that is gone: these models never arrive
	army.model_library = library
	var told := _net.active or sort.ends_with("then the room is left")   # was somebody there to be told
	var saved := false
	for i in 20:
		saved = saved or saver.serialize_game_state()["game_units"].any(func(u: Dictionary) -> bool: return u["unit_id"] == id)
		await _runner.simulate_frames(1)
	assert_bool(saver.is_restore_in_flight()).override_failure_message("still being built").is_false()
	var built: GameUnit = army.get_game_unit_by_id(id)
	assert_array([_models_on_table(way[1]), saved, built != null]).is_equal([2, true, true] if sort.begins_with("none") else [0, false, false])
	assert_array(_named_as_gone()).override_failure_message("the line at this table, and its word to the others: %s" % str(_named_as_gone())).is_equal(
		[int(sorts_here and not sort.begins_with("none")), int(sorts_here and not sort.begins_with("none") and told)])
	if sort.begins_with("none"):
		assert_array([built.is_activated, built.unit_properties.has("moved_round"), built.unit_properties.has("ambush_arrived_round")]).is_equal([true, true, true])


## The line breaks, or Clear Table is pressed, while the unit is built. At the host the table goes out with the whole unit; at a guest nothing of it
## stands on the table that is sent anew, nor on a cleared one.
func test_a_unit_that_is_being_built_belongs_to_its_table(what: String, figures_after: int,
		test_parameters := [["the line of the host breaks", 2], ["the line of a guest breaks", 0], ["Clear Table", 0]]) -> void:
	var u := _make_created_unit(1, "Split Squad")
	var payload := _net.build_unit_created_payload(u, "split")
	var figures: Array = u.models.map(func(m: ModelInstance) -> int: return m.node.get_meta("network_id"))
	_forget_unit(u)
	var saver: SaveManager = _main.save_manager
	var told := []
	_net.remote_unit_created.connect(func(unit: GameUnit, _origin: String) -> void:
		told.append(_main.opr_army_manager.game_units.has(unit.unit_id)))
	_net.sync_unit_created(payload)   # not awaited: it is being built
	assert_bool(saver.is_restore_in_flight()).override_failure_message("fixture: built at once").is_true()
	if what == "Clear Table":
		_net.is_host = true   # a guest may not clear
		var table: int = _main.opr_army_manager.table_generation
		await ReplacedTable.clear_table(_main)
		assert_int(_main.opr_army_manager.table_generation).override_failure_message("fixture: nothing was cleared").is_greater(table)
	else:
		saver.reset_restore_lock()   # what the loss of the line does
	if what == "the line of a guest breaks":
		var again: int = await saver.begin_restore()   # and what the table does that comes after it
		_main.object_manager.clear_all_objects(false)
		saver.end_restore(again)
	await saver.restore_settled()
	assert_int(_models_on_table(figures)).override_failure_message("when the next table may go out").is_equal(figures_after)
	await _runner.simulate_frames(20)
	assert_array([_models_on_table(figures), _main.opr_army_manager.game_units.has(payload["unit"]["unit_id"])]).is_equal([figures_after, figures_after > 0])
	assert_array(told).override_failure_message("did it stand here when it joined the battle: %s" % str(told)).is_equal([] if what == "Clear Table" else [true])

## The same while its models are still on their way: the host's table waits for the unit.
func test_the_table_waits_for_a_unit_whose_models_are_on_their_way() -> void:
	var u := _make_created_unit(1, "Split Squad")
	u.unit_properties["faction_folder"] = "human_inquisition"
	var payload := _net.build_unit_created_payload(u, "split")
	var figures: Array = u.models.map(func(m: ModelInstance) -> int: return m.node.get_meta("network_id"))
	_forget_unit(u)
	var army: OPRArmyManager = _main.opr_army_manager
	var library: ModelLibrary = army.model_library
	var models: WaitingModels = auto_free(WaitingModels.new())
	army.model_library = models
	var saver: SaveManager = _main.save_manager
	_net.sync_unit_created(payload)
	await _runner.simulate_frames(2)
	assert_bool(saver.is_restore_in_flight()).override_failure_message("fixture: not waiting").is_true()
	saver.reset_restore_lock()   # what the loss of the line does
	assert_bool(saver.is_restore_in_flight()).override_failure_message("the next table goes out without the unit").is_true()
	models.arrived.emit()
	await saver.restore_settled()
	army.model_library = library
	assert_array([_models_on_table(figures), army.game_units.has(payload["unit"]["unit_id"])]).is_equal([2, true])
