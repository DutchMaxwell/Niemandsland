extends GdUnitTestSuite
## Pure unit tests for TeamSides.side_for, BattleSim.capture owner retention and AiActRecorder
## owner preservation in co-op vs ordinary games.


func _make_unit(am: OPRArmyManager, pid: int, uid: String, unit_name: String, sel_id: String = "",
		join_to: String = "") -> GameUnit:
	var gu := GameUnit.new()
	gu.unit_id = uid
	gu.unit_properties = {
		"name": unit_name,
		"player_id": pid,
		"game_system": "gff",
		"quality": 4,
		"defense": 4,
		"special_rules": [],
	}
	var src := OPRApiClient.OPRUnit.new()
	src.name = unit_name
	src.selection_id = sel_id
	src.join_to_unit = join_to
	gu.source_data = src
	var m := ModelInstance.new()
	m.is_alive = true
	m.wounds_current = 1
	m.wounds_max = 1
	var nd := Node3D.new()
	nd.position = Vector3(float(pid) * 0.1, 0.0, 0.0)
	add_child(nd)
	m.node = nd
	gu.models = [m]
	am.game_units[uid] = gu
	return gu


func _free_unit_nodes(am: OPRArmyManager) -> void:
	for gu: GameUnit in am.game_units.values():
		for m: ModelInstance in gu.models:
			if is_instance_valid(m.node):
				m.node.queue_free()


func test_coop_maps_humans_to_1_and_ai_to_2() -> void:
	assert_int(TeamSides.side_for(0, true, [3])).is_equal(0)
	assert_int(TeamSides.side_for(-1, true, [3])).is_equal(0)
	assert_int(TeamSides.side_for(1, true, [3])).is_equal(1)
	assert_int(TeamSides.side_for(2, true, [3])).is_equal(1)
	assert_int(TeamSides.side_for(3, true, [3])).is_equal(2)


func test_coop_swapped_ai_slot_1() -> void:
	assert_int(TeamSides.side_for(1, true, [1])).is_equal(2)
	assert_int(TeamSides.side_for(2, true, [1])).is_equal(1)
	assert_int(TeamSides.side_for(3, true, [1])).is_equal(1)


func test_non_coop_preserves_owner_and_neutral() -> void:
	assert_int(TeamSides.side_for(0, false, [2])).is_equal(0)
	assert_int(TeamSides.side_for(1, false, [2])).is_equal(1)
	assert_int(TeamSides.side_for(2, false, [2])).is_equal(2)
	assert_int(TeamSides.side_for(3, false, [3])).is_equal(3)
	assert_int(TeamSides.side_for(1, false, [])).is_equal(1)
	assert_int(TeamSides.side_for(2, false, [])).is_equal(2)


func test_battle_sim_capture_retains_owner_and_preserves_ordinary_plain() -> void:
	var am: OPRArmyManager = auto_free(OPRArmyManager.new())
	_make_unit(am, 1, "u1", "P1 Squad", "sel-host")
	_make_unit(am, 2, "u2", "P2 Squad", "sel-host")
	_make_unit(am, 2, "u2h", "P2 Hero", "sel-hero", "sel-host")
	_make_unit(am, 3, "u3", "P3 AI", "sel-ai")

	# Ordinary (non-co-op) capture: side equals owner; plain snapshot carries no extra "owner" key.
	var ord_state := BattleSim.capture(am)
	assert_int(int(ord_state["units"]["u1"]["player"])).is_equal(1)
	assert_int(int(ord_state["units"]["u2"]["player"])).is_equal(2)
	assert_int(int(ord_state["units"]["u3"]["player"])).is_equal(3)
	assert_int(int(ord_state["units"]["u2"]["owner"])).is_equal(2)
	var ord_plain := BattleSim.state_to_plain(ord_state, false)
	assert_bool((ord_plain["units"]["u1"] as Dictionary).has("owner")).is_false()
	assert_bool((ord_plain["units"]["u2"] as Dictionary).has("owner")).is_false()
	assert_bool((ord_plain["units"]["u3"] as Dictionary).has("owner")).is_false()

	# Co-op capture: partners 1 & 2 project to side 1, computer 3 projects to side 2;
	# original owners survive in state and in plain snapshot whenever owner != side.
	var coop_state := BattleSim.capture(am, Callable(), Callable(), 1, 4, Callable(), Callable(),
		Callable(), 0, null, true, [3])
	assert_int(int(coop_state["units"]["u1"]["player"])).is_equal(1)
	assert_int(int(coop_state["units"]["u1"]["owner"])).is_equal(1)
	assert_int(int(coop_state["units"]["u2"]["player"])).is_equal(1)
	assert_int(int(coop_state["units"]["u2"]["owner"])).is_equal(2)
	assert_int(int(coop_state["units"]["u3"]["player"])).is_equal(2)
	assert_int(int(coop_state["units"]["u3"]["owner"])).is_equal(3)
	# Same selection_id across partners must still join P2's Hero to P2's host, not P1's.
	assert_str(str(coop_state["units"]["u2h"]["attached_to"])).is_equal("u2")
	var coop_plain := BattleSim.state_to_plain(coop_state, false)
	assert_bool((coop_plain["units"]["u1"] as Dictionary).has("owner")).is_false()
	assert_int(int(coop_plain["units"]["u2"]["player"])).is_equal(1)
	assert_int(int(coop_plain["units"]["u2"]["owner"])).is_equal(2)
	assert_int(int(coop_plain["units"]["u3"]["player"])).is_equal(2)
	assert_int(int(coop_plain["units"]["u3"]["owner"])).is_equal(3)
	_free_unit_nodes(am)


func test_act_recorder_retains_owner_only_when_projected_side_differs() -> void:
	var am: OPRArmyManager = auto_free(OPRArmyManager.new())
	var u2 := _make_unit(am, 2, "u2", "P2 Squad")
	var u3 := _make_unit(am, 3, "u3", "P3 AI")
	var tmp_dir := "/tmp/nml_team_sides_act_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(tmp_dir)
	var prev_env := OS.get_environment("NML_ACT_DUMP")
	OS.set_environment("NML_ACT_DUMP", tmp_dir)
	AiActRecorder._checked = false
	AiActRecorder._stream = null
	AiActRecorder._header_written = false
	AiActRecorder._count = 0

	var ord_state := BattleSim.capture(am)
	var ord_rec := AiActRecorder.begin(ord_state, 2, [u2], Callable())
	assert_int(int(ord_rec["player"])).is_equal(2)
	assert_bool(ord_rec.has("owner")).is_false()

	var coop_state := BattleSim.capture(am, Callable(), Callable(), 1, 4, Callable(), Callable(),
		Callable(), 0, null, true, [3])
	var coop_rec := AiActRecorder.begin(coop_state, 2, [u3], Callable(), {}, 3)
	assert_int(int(coop_rec["player"])).is_equal(2)
	assert_int(int(coop_rec["owner"])).is_equal(3)
	var coop_units: Dictionary = coop_rec["state"]["units"]
	assert_int(int((coop_units["u2"] as Dictionary)["player"])).is_equal(1)
	assert_int(int((coop_units["u2"] as Dictionary)["owner"])).is_equal(2)
	assert_int(int((coop_units["u3"] as Dictionary)["player"])).is_equal(2)
	assert_int(int((coop_units["u3"] as Dictionary)["owner"])).is_equal(3)

	AiActRecorder.auto(1, 1, 2, "u3", 1)
	AiActRecorder.auto(2, 1, 2, "u3", 1, 3)
	var lines := FileAccess.get_file_as_string(tmp_dir.path_join("acts.jsonl")).split("\n", false)
	var auto_ord: Dictionary = JSON.parse_string(lines[lines.size() - 2])
	var auto_coop: Dictionary = JSON.parse_string(lines[lines.size() - 1])
	assert_bool(auto_ord.has("owner")).is_false()
	assert_int(int(auto_coop["player"])).is_equal(2)
	assert_int(int(auto_coop["owner"])).is_equal(3)

	if AiActRecorder._stream != null:
		AiActRecorder._stream.close()
	AiActRecorder._stream = null
	AiActRecorder._checked = false
	AiActRecorder._header_written = false
	OS.set_environment("NML_ACT_DUMP", prev_env)
	DirAccess.remove_absolute(tmp_dir.path_join("acts.jsonl"))
	DirAccess.remove_absolute(tmp_dir)
	_free_unit_nodes(am)
