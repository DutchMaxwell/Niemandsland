extends GdUnitTestSuite
## The battle log names the reason when an Auto move stops short of its band: the Difficult cap (GF / AoF Core Rules v3.6.1 p. 1),
## or the whole unit stopping sooner to stay together (Unit Coherency, p. 1), or both. A unit of ten from a real GF list, imported
## through the table's own door, in the real main scene.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const LIST := "res://test/fixtures/wolf_brothers_3000.json"
const INCH := 0.0254
const TOGETHER := "kept together (Unit Coherency)"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## The units `names` of the list, imported for `player`, in that order.
func _import(names: Array, player: int) -> Array[GameUnit]:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LIST))
	data["units"] = (data["units"] as Array).filter(func(u: Dictionary) -> bool: return u["name"] in names)
	for u: Dictionary in data["units"]:   # without the rule that rolls for the band: 6" and 12"
		u["rules"] = (u["rules"] as Array).filter(func(r: Dictionary) -> bool: return r["name"] != "Wolfborn")
	var had: Array = _t.main.opr_army_manager.game_units.values()
	await _t.import_data(data, player)
	var out: Array[GameUnit] = []
	for wanted: String in names:
		for u: GameUnit in _t.main.opr_army_manager.game_units.values():
			if u not in had and u.get_name().begins_with(wanted):
				out.append(u)
	return out


func _at(unit: GameUnit, i: int, x: float, z: float) -> void:
	(unit.models[i] as ModelInstance).node.global_position = Vector3(x * INCH, 0.0, z * INCH)


## Ten models in two ranks advance or rush at a far enemy, one other model of their side `ahead` / `aside` inches from the middle of
## the front rank, a belt of woods across the table when `wood`. The line the log ends the move with.
func _said(verb: int, wood: bool, ahead: float, aside: float) -> String:
	_t = await SkirmishTable.boot(self, "H")
	var mine := await _import(["Wolf Rookies", "Wolf Master Brother"], 1)
	var foe := (await _import(["Wolf Heavy Exo-Suit"], 2))[0]
	assert_int(mine[0].models.size()).is_equal(10)
	for i in 10:
		_at(mine[0], i, -20.0 - 1.4 * (i / 5), 1.4 * (i % 5) - 2.8)
	_at(mine[1], 0, -20.0 + ahead, aside)
	_at(foe, 0, 25.0, 0.0)
	if wood:
		var o: Node3D = _t.main.terrain_overlay
		for z in range(-24, 25, 3):
			o.grid_cells[o.world_to_cell(Vector3(-14.0 * INCH, 0.0, z * INCH))] = TerrainRules.TerrainType.FOREST
	assert_bool(await _t.start(mine[0])).override_failure_message("\n".join(_t.lines)).is_true()
	await SoloHarness.auto_verb(_t.main, mine[0], verb, foe)
	await E2EBoot.settle(get_tree())
	var said := _t.lines.filter(func(l: Variant) -> bool: return str(l).contains("Auto: moved"))
	return "" if said.is_empty() else str(said[0])


func test_an_auto_move_that_stops_short_names_the_reason(verb: int, wood: bool, ahead: float, aside: float, why: String, test_parameters := [
		[AiDecision.Action.ADVANCE, false, 4.0, 1.0, TOGETHER],
		[AiDecision.Action.ADVANCE, false, 5.0, 1.0, TOGETHER],
		[AiDecision.Action.RUSH, true, 20.0, 15.0, "difficult cap"],
		[AiDecision.Action.RUSH, true, 4.0, 2.0, "difficult cap, then " + TOGETHER],
		[AiDecision.Action.RUSH, true, 5.0, 1.0, "difficult cap, then " + TOGETHER]]) -> void:
	var said := await _said(verb, wood, ahead, aside)
	assert_str(said).starts_with("Auto: moved ")
	assert_str(said.get_slice(" of ", 1)).is_equal("%.1f\" — %s" % [12.0 if verb == AiDecision.Action.RUSH else 6.0, why])
