extends GdUnitTestSuite
## A marker order hands the move door the whole band (from the way-to-marker epoch), and the rules core stops the walk
## where the way to the marker ends: a 12" Rush round a wall's end reaches a marker 6" straight ahead.

const IN_M := 0.0254

var _epoch0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch   # statics leak across gdUnit tests — restored in after_test


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0


## A 12" Rush to the marker at (0,3) by one 32 mm model at (0,-3): `wall` runs from x=-24 to x=4 between them,
## `rough` puts Difficult ground past its end, `marked` puts the Difficult Terrain mark on the walker. Returns the gap left, the move's notes and the move's record.
func _rush(wall: bool, epoch: int, rough := false, source := "ai", marked := false) -> Dictionary:
	AiActRecorder.rules_epoch = epoch
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var unit := GameUnit.new()
	unit.unit_id = "walker"
	unit.unit_properties = {"player_id": 2, "name": "Walker", "quality": 4, "defense": 4, "base_size_round": 32,
		"special_rules": []}
	var model := ModelInstance.new()
	model.unit = unit
	model.is_alive = true
	model.properties = {"tough": 1}
	model.node = auto_free(Node3D.new())
	add_child(model.node)
	model.node.global_position = Vector3(0, 0, -3.0 * IN_M)
	unit.models.append(model)
	if marked:
		var cast := CoreActivation.cast_effect_of("Aura of Pestilence", {"kind": "utility"}, epoch)
		unit.unit_properties["spell_records"] = [CoreActivation.rules_core().spell_record(
			SpellsRegistry.effect_fields("Aura of Pestilence", cast), false, false, epoch)]
	army.game_units = {unit.unit_id: unit}
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	var marker := Vector3(0, 0, 3.0 * IN_M)
	solo.objectives_provider = func() -> Array: return [marker]
	if wall:
		solo.walls_provider = func() -> Array: return [[Vector2(-24.0 * IN_M, 0), Vector2(4.0 * IN_M, 0)]]
	if rough:
		solo.terrain_type_at = func(p: Vector3) -> int:
			return int(TerrainRules.TerrainType.FOREST) if p.x > 6.0 * IN_M and absf(p.z) < 3.0 * IN_M \
				else int(TerrainRules.TerrainType.NONE)
	var report := ActIntent.blank_report(unit)
	solo.execute_intent(ActIntent.make(unit, AiDecision.Action.RUSH, null, marker, 12.0, false,
		{"to_objective": true, "source": source}), report)
	var record := {}
	for r in solo.decision_log:
		if str(r.get("kind", "")) == "move":
			record = r
	return {"gap": MoveIntent.distance_inches(model.node.global_position, marker),
		"notes": " | ".join(report["rule_notes"].map(func(n: Dictionary) -> String: return n["text"])),
		"why": str(record.get("why", ""))}


func test_a_rush_round_a_wall_end_reaches_its_marker() -> void:
	var way := AiActRecorder.EPOCH_WAY_TO_MARKER
	assert_float(_rush(true, way - 1)["gap"]).is_greater(3.0)
	assert_float(_rush(true, way)["gap"]).is_less_equal(3.0)
	assert_float(_rush(false, way)["gap"]).is_equal_approx(_rush(false, way - 1)["gap"], 0.001)


func test_open_ground_to_a_marker_names_no_difficult_cap() -> void:
	var moved := _rush(false, AiActRecorder.EPOCH_WAY_TO_MARKER, false, "player")
	assert_str(moved["why"]).not_contains("difficult cap")
	assert_str(moved["notes"]).not_contains("Auto: moved")


func test_a_longer_way_cut_by_difficult_ground_tells_the_player() -> void:
	var moved := _rush(true, AiActRecorder.EPOCH_WAY_TO_MARKER, true, "player")
	assert_str(moved["why"]).contains("difficult cap")
	assert_str(moved["notes"]).contains("Auto: moved")


func test_a_longer_way_under_a_difficult_terrain_mark_tells_the_player() -> void:
	var moved := _rush(true, AiActRecorder.EPOCH_WAY_TO_MARKER, false, "player", true)
	assert_str(moved["why"]).contains("difficult cap")
	assert_str(moved["notes"]).contains("Auto: moved")
