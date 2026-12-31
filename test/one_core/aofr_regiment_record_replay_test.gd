extends GdUnitTestSuite
## AoF: Regiments: a recorded act carries the regiment pose, the core replays it,
## and legacy / other systems stay byte-identical without those keys.

const KEYS := ["facing", "anchor", "frontage", "start_models"]
const BASE_M := 0.025
var _dir := ""


func before_test() -> void:
	AiActRecorder.close()
	_dir = OS.get_temp_dir().path_join("nml_aofr_record_replay_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)
	OS.set_environment("NML_ACT_DUMP", _dir)


func after_test() -> void:
	AiActRecorder.close()
	OS.set_environment("NML_ACT_DUMP", "")
	var d := DirAccess.open(_dir)
	if d != null:
		for f in d.get_files():
			d.remove(f)
	DirAccess.remove_absolute(_dir)


func _unit(pid: int, positions: Array, uid: String, game_system: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4,
		"special_rules": [], "game_system": game_system, "size": positions.size()}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		m.wounds_current = 1
		m.unit = u
		var n := Node3D.new()
		add_child(n)
		n.global_position = p
		m.node = n
		u.models.append(m)
	return u


func _army(units: Array) -> OPRArmyManager:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var gu := {}
	for u in units:
		gu[(u as GameUnit).unit_id] = u
	army.game_units = gu
	return army


func _make_regiment(army: OPRArmyManager, uid: String, yaw: float, pos: Vector3) -> Regiment:
	var positions: Array = []
	for i in 10:
		positions.append(pos)
	var gu := _unit(1, positions, uid, "aofr")
	gu.unit_properties.merge({"regiment_mode": true, "base_is_square": true,
		"base_width_mm": 25, "base_depth_mm": 25, "base_size_round": 25}, true)
	army.game_units[gu.unit_id] = gu
	var tray := RegimentTray.new()
	add_child(tray)
	var nodes: Array = []
	var footprints: Array = []
	for m in gu.models:
		nodes.append((m as ModelInstance).node)
		footprints.append(Vector2(BASE_M, BASE_M))
	tray.form(nodes, footprints, 5)
	tray.global_position = pos
	tray.rotation.y = yaw
	var reg := Regiment.new(gu, tray, 5)
	tray.set_meta("regiment", reg)
	army.regiments[gu.unit_id] = reg
	return reg


func _lines() -> Array:
	var path := _dir.path_join("acts.jsonl")
	if not FileAccess.file_exists(path):
		return []
	var out: Array = []
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		out.append(JSON.parse_string(line))
	return out


func _with_profiles(state: Dictionary, header: Dictionary) -> Dictionary:
	var out := state.duplicate(true)
	var profiles: Dictionary = header.get("profiles", {})
	for uid in out.get("units", {}):
		if profiles.has(uid):
			(out["units"][uid] as Dictionary)["profile"] = (profiles[uid] as Dictionary).duplicate(true)
	return out


func _core_replay(header: Dictionary, state: Dictionary) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.set_game_header(header)).override_failure_message(str(core.last_error())).is_true()
	var h := int(core.capture_plain(_with_profiles(state, header)))
	assert_int(h).override_failure_message("capture_plain: " + str(core.last_error())).is_not_equal(0)
	var out: Dictionary = core.plain_of(h)
	core.release(h)
	return out


func _assert_no_pose(d: Dictionary, what: String) -> void:
	for key in KEYS:
		assert_bool(d.has(key)).override_failure_message("%s gained %s" % [what, key]).is_false()


func _canonical(d: Dictionary) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(d)), "", true)


func test_recorded_act_keeps_pose_only_for_aofr_and_replays_it() -> void:
	var army := _army([])
	var yaw := deg_to_rad(40.0)
	var pos := Vector3(1.0, 0.0, 2.5)
	_make_regiment(army, "Block", yaw, pos)
	var loose := _unit(1, [Vector3(-1.0, 0.0, -1.0)], "Loose", "gf")
	army.game_units[loose.unit_id] = loose
	var state := BattleSim.capture(army)
	var expected := BattleSim.state_to_plain(state, false)["units"]["Block"] as Dictionary
	var pool: Array = [(state["units"]["Block"] as Dictionary)["unit"]]
	var pending := AiActRecorder.begin(state, 1, pool, Callable())
	AiActRecorder.finish(pending, {"used": true, "unit_key": "Block",
		"action": {"unit": "Block", "kind": AiDecision.Action.HOLD}})
	AiActRecorder.close()
	var lines := _lines()
	assert_int(lines.size()).is_equal(2)
	if lines.size() != 2:
		return
	var header: Dictionary = lines[0]
	var act: Dictionary = lines[1]
	var recorded: Dictionary = act["state"]
	var block: Dictionary = recorded["units"]["Block"]
	assert_float(float(block.get("facing", -9.0))).is_equal_approx(yaw, 0.0001)
	assert_int(int(block.get("frontage", -1))).is_equal(5)
	assert_int(int(block.get("start_models", -1))).is_equal(10)
	assert_array(block.get("anchor", []) as Array).is_equal(expected["anchor"] as Array)
	_assert_no_pose(recorded["units"]["Loose"] as Dictionary, "recorded gf unit")
	_assert_no_pose(header["profiles"]["Block"] as Dictionary, "header aofr profile")
	_assert_no_pose(header["profiles"]["Loose"] as Dictionary, "header gf profile")
	_assert_no_pose(block["ledger"] as Dictionary, "aofr ledger")
	_assert_no_pose(recorded["units"]["Loose"]["ledger"] as Dictionary, "gf ledger")
	var replayed := _core_replay(header, recorded)
	var rblock: Dictionary = replayed["units"]["Block"]
	assert_float(float(rblock.get("facing", -9.0))).is_equal_approx(yaw, 0.0001)
	assert_int(int(rblock.get("frontage", -1))).is_equal(5)
	assert_int(int(rblock.get("start_models", -1))).is_equal(10)
	assert_array(rblock.get("anchor", []) as Array).is_equal(expected["anchor"] as Array)
	_assert_no_pose(replayed["units"]["Loose"] as Dictionary, "replayed gf unit")


func _system_plain(game_system: String) -> Dictionary:
	var u := _unit(1, [Vector3.ZERO], "U", game_system)
	var state := BattleSim.capture(_army([u]))
	return BattleSim.state_to_plain(state, true)


func test_legacy_and_other_systems_round_trip_byte_identical_without_pose() -> void:
	for game_system in ["aofr", "gf", "gff", "aof", "aofs"]:
		var plain := _system_plain(game_system)
		var header := {"profiles": {}, "terrain": null, "knobs": {"rules_epoch": 200}}
		for uid in plain["units"]:
			header["profiles"][uid] = (plain["units"][uid] as Dictionary)["profile"]
		var replayed := _core_replay(header, plain)
		var before: Dictionary = (plain["units"]["U"] as Dictionary).duplicate(true)
		before.erase("profile")
		var after: Dictionary = replayed["units"]["U"]
		_assert_no_pose(after, game_system + " replay")
		assert_str(_canonical(after)).override_failure_message(
			game_system + " replay changed a legacy record: " + _canonical(before) \
				+ " -> " + _canonical(after)).is_equal(_canonical(before))


func _block_round(epoch: int) -> Dictionary:
	var army := _army([])
	_make_regiment(army, "Block", 0.0, Vector3.ZERO)
	var state := BattleSim.capture(army)
	var header := AiActRecorder._header_line(state, Callable())
	header["knobs"]["rules_epoch"] = epoch
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.set_game_header(header)).override_failure_message(str(core.last_error())).is_true()
	var h := int(core.capture_plain(BattleSim.state_to_plain(state, true)))
	assert_int(h).override_failure_message(str(core.last_error())).is_not_equal(0)
	var start: Dictionary = core.plain_of(h)
	var h2 := int(core.resolve(h, {"kind": AiDecision.Action.ADVANCE, "unit": "Block",
		"dest": Vector3(0.2, 0.0, 0.2)}))
	assert_int(h2).override_failure_message(str(core.last_error())).is_not_equal(0)
	var out: Dictionary = core.plain_of(h2)
	core.release(h2)
	core.release(h)
	return {"start": start, "state": out, "header": header}


func _mean(positions: Array) -> Vector2:
	var sum := Vector2.ZERO
	for p: Array in positions:
		sum += Vector2(p[0], p[2])
	return sum / float(positions.size())


## `resolve` has no board here, so the block slides straight and does not turn; from 201 its front goes with the models.
func test_a_recorded_block_move_replays_its_new_pose() -> void:
	var old := _block_round(200)
	var new := _block_round(201)
	var start_unit: Dictionary = new["start"]["units"]["Block"]
	var old_unit: Dictionary = old["state"]["units"]["Block"]
	var new_unit: Dictionary = new["state"]["units"]["Block"]
	var models := _mean(new_unit["positions"]) - _mean(start_unit["positions"])
	var front := Vector2(new_unit["anchor"][0], new_unit["anchor"][2]) - Vector2(start_unit["anchor"][0], start_unit["anchor"][2])
	assert_float(models.length()).is_greater(0.1)
	assert_float(front.distance_to(models)).override_failure_message("front %s, models %s" % [front, models]).is_less(0.001)
	assert_bool(new_unit.get("positions", []) == old_unit.get("positions", [])).is_true()
	assert_bool(new_unit.get("anchor", []) != old_unit.get("anchor", [])).is_true()
	var round_trip := _core_replay(new["header"], new["state"])
	var unit: Dictionary = round_trip["units"]["Block"]
	assert_float(float(unit.get("facing", 0.0))).is_equal_approx(float(new_unit.get("facing", 0.0)), 0.0001)
	assert_array(unit.get("anchor", []) as Array).is_equal(new_unit.get("anchor", []) as Array)
