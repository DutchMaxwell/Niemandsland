extends GdUnitTestSuite
## Grounded Speed (AoF / AoFS Volcanic Dwarves 3.6.1): "if most models in this unit are within 1" of terrain when activated",
## +2" on Advance. The drawn movement ring, the player's movement cap and the computer's band give one answer: most living
## models of the whole unit, joined Hero included, where they stood when the activation began.
## Real: the main scene, the M key's ring, the drag's movement cap, the card's Activate, a real drag, a painted ruin.
## RED before: ring and cap asked the one model where it stands now; the computer's band left the Hero out.

const NEAR := 0.0   # inches: the model stands in the ruin
const FAR := -9.0

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A Volcanic Dwarves unit with one model at each x of `at` and a ruin around x = 0; `hero_at` = where its joined Hero stands.
func _unit(sys: String, at: Array, hero_at: Array = []) -> GameUnit:
	var u := _dwarves(sys, "Guard", at, 0.0)
	if not hero_at.is_empty():
		var hero := _dwarves(sys, "Hero", hero_at, -3.0)
		hero.unit_properties["attached_to"] = u
		u.unit_properties["attached_heroes"] = [hero]
	var o: Node3D = _t.main.terrain_overlay
	for z in range(-12, 13):
		o.grid_cells[o.world_to_cell(Vector3(0.0, 0.0, z * 0.0254))] = TerrainRules.TerrainType.RUINS
	return u


func _dwarves(sys: String, label: String, at: Array, z_in: float) -> GameUnit:
	var u := _t.unit(sys, 1, label, at.size(), 1, 0.0, z_in, {}, ["Grounded Speed"])
	u.unit_properties["faction_folder"] = "volcanic_dwarves"
	for i in at.size():
		(u.models[i] as ModelInstance).node.global_position.x = float(at[i]) * 0.0254
	return u


## The Advance number the ring of `m` shows, and the inches an Advance drag of it may go.
func _ring_and_cap(m: ModelInstance) -> Array:
	var rings: MovementRangeController = _t.main.movement_range_controller
	rings.toggle([m.node])
	var ring := (rings.find_child("AdvanceLabel", true, false) as Label3D).text
	rings.toggle([m.node])
	return [ring, _t.cap_inches(m, CoreActivation.CAP_ADVANCE)]


func test_ring_and_cap_ask_most_models_of_the_unit(sys: String, at: Array, hero_at: Array, asked: int, inches: int,
		test_parameters := [
			["aof", [NEAR, NEAR, NEAR, FAR, FAR], [], 4, 8], ["aofs", [NEAR, NEAR, NEAR, FAR, FAR], [], 4, 8],
			["aof", [NEAR, NEAR, FAR, FAR, FAR], [], 0, 6], ["aofs", [NEAR, NEAR, FAR, FAR, FAR], [], 0, 6],
			["aof", [NEAR, NEAR, FAR, FAR], [NEAR], 3, 8], ["aof", [NEAR, NEAR, NEAR, FAR, FAR], [FAR], 0, 6]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	var u := _unit(sys, at, hero_at)
	assert_array(_ring_and_cap(u.models[asked])).is_equal(["Advance %d\"" % inches, float(inches)])
	assert_int(int(SoloController.move_bands_for_unit(u, _t.main.movement_range_controller, false).advance)) \
		.override_failure_message("the computer's band").is_equal(inches)


## The answer is given once, when the unit is activated: a model that walked away from the ruin takes nothing from the others.
func test_the_answer_of_the_activation_start_holds(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	_t = await SkirmishTable.boot(self, seat)
	var u := _unit("aof", [NEAR, NEAR, NEAR, FAR, FAR])
	_t.unit("aof", 2, "Foe", 1, 1, 20.0, 20.0)
	assert_bool(await _t.start(u)).is_true()
	await _t.walk(u, 0.0, 6.0, CoreActivation.CAP_ADVANCE, [u.models[3]])
	await _t.walk(u, 7.0, 0.0, CoreActivation.CAP_ADVANCE, [u.models[0]])
	assert_array(_ring_and_cap(u.models[4])).is_equal(["Advance 8\"", 8.0])
