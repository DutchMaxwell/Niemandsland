extends GdUnitTestSuite
## Godot binding of `NmlCore.round_end` with mission markers (carry, secret reveal, destructible
## markers + demolition VP) and `NmlCore.mission_winner` across all scoring modes.
## Real: NmlCore GDExtension, BattleSim.capture + state_to_plain. Constructed: minimal units.

const IN2M := 0.0254
const WORDS := {"labels": {1: "P1", 2: "P2"}, "cite": "GF 3.6", "placed_by": {}}


func after_test() -> void:
	SoloController.mission_reset("end", {})


func _unit(pid: int, x_in: float, uid: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4,
		"game_system": "gf", "special_rules": []}
	var m := ModelInstance.new()
	m.is_alive = true
	m.unit = u
	var n: Node3D = auto_free(Node3D.new())
	add_child(n)
	n.global_position = Vector3(x_in * IN2M, 0, 0)
	m.node = n
	u.models.append(m)
	return u


func _capture(core: Object, units: Dictionary, objs: Array, owners: Array, round_no := 1) -> int:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = units
	var st := BattleSim.capture(army, func() -> Array: return objs, func(i: int) -> int: return int(owners[i]), round_no, 4)
	assert_bool(bool(core.set_game_header(AiActRecorder._header_line(st, Callable())))).is_true()
	return int(core.capture_plain(BattleSim.state_to_plain(st)))


func test_round_end_handles_relic_carry_secret_reveal_and_destructible_markers() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	# Secret trap + secret relic (attacker P1 seizes both).
	SoloController.mission_reset("extract", {}, [
		{"secret": "trap", "revealed": false},
		{"secret": "relic", "revealed": false, "carry": true, "carried_by": ""},
	])
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	var h := _capture(core, {"a": _unit(1, 0.0, "a")}, [Vector3.ZERO, Vector3(IN2M, 0, 0)], [0, 0], 1)
	var r: Dictionary = core.round_end(h, WORDS)
	assert_bool(r.has("handle")).override_failure_message("marker round_end refused: %s" % r).is_true()
	assert_int((r["reveals"] as Array).size()).is_equal(2)
	assert_str(str(r["reveals"][0]["secret"])).is_equal("trap")
	assert_bool(bool(r["markers"][0]["destroyed"])).is_true()
	assert_int((r["carried"] as Array).size()).is_equal(1)
	assert_str(str(r["markers"][1]["carried_by"])).is_equal("a")
	core.release(h)
	core.release(int(r["handle"]))

	# Destructible sabotage marker owned by P2, seized by P1.
	SoloController.mission_reset("sabotage", {}, [{"owned_by": 2, "destructible": true, "destroyed": false}])
	var h2 := _capture(core, {"a": _unit(1, 0.0, "a")}, [Vector3.ZERO], [0], 2)
	var r2: Dictionary = core.round_end(h2, WORDS)
	assert_bool(r2.has("handle")).is_true()
	assert_bool(bool(r2["markers"][0]["destroyed"])).is_true()
	assert_array(r2["destroy_seq"]).is_equal([1])
	core.release(h2)
	core.release(int(r2["handle"]))
	assert_int(int(core.live_handles())).is_equal(0)


func test_mission_winner_covers_all_scoring_modes_with_and_without_handle() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.has_method("mission_winner")).is_true()
	# Pure args (h = 0): round_vp, sabotage, objectives, surviving models.
	assert_str(str(core.mission_winner(0, {"scoring": "round_vp", "owners": [2, 2], "vp": [6, 5]}))).is_equal("p1")
	assert_str(str(core.mission_winner(0, {"scoring": "sabotage",
		"markers": [{"owned_by": 1, "destroyed": true}, {"owned_by": 2, "destroyed": false}]}))).is_equal("p2")
	assert_str(str(core.mission_winner(0, {"scoring": "end", "owners": [1, 2, 2]}))).is_equal("p2")
	assert_str(str(core.mission_winner(0, {"scoring": "end", "owners": [], "alive1": 3, "alive2": 1}))).is_equal("p1")

	# Handle-based role missions: extract & escort.
	SoloController.mission_reset("extract", {}, [{"carry": true, "carried_by": ""}])
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	var he := _capture(core, {"b": _unit(2, 0.0, "b")}, [Vector3(30.0 * IN2M, 0, 0)], [0], 4)
	assert_str(str(core.mission_winner(he, {"table_w_in": 72.0, "table_d_in": 48.0}))).is_equal("p1")
	assert_str(str(core.mission_winner(he, {}))).is_equal("")   # missing table size refused
	core.release(he)

	SoloController.mission_reset("escort", {}, [{"mobile": true, "deploy_edge": 1}])
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	var hv := _capture(core, {"b": _unit(2, 0.0, "b")}, [Vector3(0, 0, -18.0 * IN2M)], [0], 4)
	assert_str(str(core.mission_winner(hv, {"deploy_edge": 1, "table_w_in": 72.0, "table_d_in": 48.0}))).is_equal("p2")
	# deploy_edge defaults from markers_meta when omitted in args.
	assert_str(str(core.mission_winner(hv, {"table_w_in": 72.0, "table_d_in": 48.0}))).is_equal("p2")
	core.release(hv)
	assert_int(int(core.live_handles())).is_equal(0)
