extends GdUnitTestSuite


class PreviewProbe extends RefCounted:
	var calls: Array = []
	var draws := 0
	var real := CoreActivation.rules_core()

	func movement_rule_names(rules: PackedStringArray) -> PackedStringArray:
		return real.movement_rule_names(rules)

	func printed_movement(system: String, names: PackedStringArray) -> Dictionary:
		return real.printed_movement(system, names)

	func rules_chain_holder(view: Dictionary, epoch: int) -> int:
		return real.rules_chain_holder(view, epoch)

	func registry_move_bands(names, _printed, _entries, _stamp, _serial, _epoch, _sa, _sr, _terrain, _prior) -> Dictionary:
		calls.append(Array(names))
		return {"bands": PackedInt64Array([8, 17, 13]), "applied": PackedStringArray(["Zulu", "Alpha"]), "band_trace": ""}

	func simulation_bands(raw: Dictionary, musician: float) -> Dictionary:
		calls.append([raw.advance, raw.rush, raw.charge, musician])
		return {"advance": 11, "rush": 15, "charge": 19}

	func musician_bearer_bonus_in(_rules: Array, _empty: bool, _row: Dictionary) -> float:
		calls.append("Musician")
		return 1.75

	func bounding_place(_profile: Dictionary, _epoch: int) -> Dictionary:
		calls.append("Bounding")
		return {"dice": 1, "plus": 0}

	func bounding_roll(_profile: Dictionary, _epoch: int, state: int) -> Dictionary:
		draws += 1
		return {"state": state, "inches": 1.0}

	func human_preview_bands(raw: Dictionary, musician: float, bounding: float) -> Dictionary:
		calls.append([raw.advance, raw.rush, raw.charge, musician, bounding])
		return {"advance": 17, "rush": 23, "charge": 23}


func _model() -> Node3D:
	var unit := GameUnit.new()
	unit.unit_properties = {"game_system": "gf", "faction_folder": "wolf_brothers",
		"special_rules": ["Musician", "Wolfborn"], "name": "W", "player_id": 1, "quality": 4, "defense": 4}
	var node: Node3D = auto_free(Node3D.new())
	add_child(node)
	node.set_meta("game_unit", unit)
	return node


func test_ring_and_drag_each_use_the_core_answer_once_from_raw_bands_without_a_draw() -> void:
	var model := _model()
	var rings: MovementRangeController = auto_free(MovementRangeController.new())
	var drag: ObjectManager = auto_free(ObjectManager.new())
	add_child(rings)
	add_child(drag)
	drag.movement_range_controller = rings
	model.add_to_group("miniature")
	drag._drag_anchor_object = model
	drag.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	var strict := GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var probe := PreviewProbe.new()
	var saved := AiEv.core
	var saved_roll := CoreActivation._roll_core
	AiEv.core = probe
	CoreActivation._roll_core = probe
	rings.toggle([model])
	var cap := drag._compute_strict_cap_meters()
	# Reserve placement must bypass the preview entirely.
	var unit: GameUnit = model.get_meta("game_unit")
	unit.unit_properties["ambush_reserve"] = true
	var reserve_cap := drag._compute_strict_cap_meters()
	unit.unit_properties.erase("ambush_reserve")
	CoreActivation._roll_core = saved_roll
	AiEv.core = saved
	GraphicsSettings.enforce_movement_limit = strict
	var once := [["Musician", "Wolfborn"], "Musician", "Bounding", [8, 17, 13, 1.75, 3.0]]
	assert_array(probe.calls).is_equal(once + once)
	assert_int(probe.draws).is_equal(0)
	assert_float(reserve_cap).is_equal(0.0)
	assert_float(cap).is_equal_approx(23.0 * 0.0254, 0.00001)
	assert_str((rings.get_node("MovementRange/AdvanceLabel") as Label3D).text).is_equal('Advance 17"')
	assert_str((rings.get_node("MovementRange/RushChargeLabel") as Label3D).text).is_equal('Rush/Charge 23"')
	assert_bool(rings.has_node("MovementRange/ChargeLabel")).is_false()
	rings.clear(model)


func test_log_and_recording_query_raw_bands_once_each_without_human_preview() -> void:
	var unit: GameUnit = _model().get_meta("game_unit")
	var probe := PreviewProbe.new()
	AiEv.core = probe
	var names := MovementRangeController.move_band_rule_names_for_props(unit.unit_properties)
	var recorded := SoloController.sim_move_bands(unit)
	AiEv.core = probe.real
	var raw := ["Musician", "Wolfborn"]
	assert_array(probe.calls).is_equal([raw, raw, "Musician", [8, 17, 13, 1.75]])
	assert_array(names).is_equal(["Zulu", "Alpha"])
	assert_dict(recorded).is_equal({"advance": 11, "rush": 15, "charge": 19})


func test_preview_uses_maximum_alias_reach_and_leaves_recorded_bands_and_roll_alone() -> void:
	var model := _model()
	var unit: GameUnit = model.get_meta("game_unit")
	var rings: MovementRangeController = auto_free(MovementRangeController.new())
	add_child(rings)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var handles := int(AiEv.core.live_handles())
	var rolled := CoreActivation.bounding_roll(unit, rng)
	var after := rng.state
	assert_float(float(rolled.inches)).is_equal(1.0)
	for i in 2:
		assert_dict(rings.ui_bands_for_model(model)).is_equal({"advance": 10, "rush": 16, "charge": 16})
		assert_float(float(SoloController.sim_move_bands(unit).advance)).is_equal(7.0)
	assert_int(rng.state).is_equal(after)
	assert_int(int(AiEv.core.live_handles())).is_equal(handles)


func test_preview_preserves_identity_or_copies_only_the_top_level() -> void:
	var raw := {"advance": -1.75, "rush": 8.9, "trace": ["Fast"]}
	assert_bool(is_same(MovementRangeController._with_human_move_rules(raw, null), raw)).is_true()
	var core := CoreActivation.rules_core()
	if not core.has_method("human_preview_bands"):
		fail("Missing human preview query")
		return
	assert_bool(is_same(core.human_preview_bands(raw, 0.9, -2.0), raw)).is_true()
	var out: Dictionary = core.human_preview_bands(raw, 1.75, 3.75)
	assert_dict(out).is_equal({"advance": 3, "rush": 12, "charge": 4, "trace": ["Fast"]})
	assert_bool(is_same(out.trace, raw.trace)).is_true()
	assert_int(typeof(out.advance)).is_equal(TYPE_INT)
	assert_dict(raw).is_equal({"advance": -1.75, "rush": 8.9, "trace": ["Fast"]})
	assert_dict(core.human_preview_bands({}, -2.0, 3.0)).is_equal({"advance": 3, "rush": 3, "charge": 3})
