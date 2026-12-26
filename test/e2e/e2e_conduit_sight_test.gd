extends GdUnitTestSuite
## A spell can reach the enemy only through the second model of the conduit unit.

var _table: SkirmishTable


func after_test() -> void:
	if _table != null:
		_table.teardown()
		_table = null


func _through_conduit(wall: bool) -> void:
	_table = await SkirmishTable.boot(self, "H")
	_table.need_epoch(AiActRecorder.EPOCH_199_MARK_GRANTS)
	var solo: SoloController = _table.main.solo_controller
	var caster := _table.unit("gf", 2, "Caster", 1, 1, -13, 0, {}, ["Caster(2)"])
	var pair := _table.unit("gf", 2, "Pair", 2, 1, -5, 0.5, {}, ["Spell Conduit"])
	var enemy := _table.unit("gf", 1, "Enemy", 1, 1, 5, 0.5)
	pair.unit_properties["item_grants"] = {"kit": ["Spell Conduit"]}
	pair.models[1].properties["equipment"] = ["kit"]
	pair.models[1].node.global_position.z = 0.5 * SkirmishTable.INCH
	pair.models[0].node.global_position.z = -2.0 * SkirmishTable.INCH
	if wall:
		var overlay: Node3D = _table.main.terrain_overlay
		overlay.grid_cells[overlay.world_to_cell(Vector3(-2, 0, 1) * SkirmishTable.INCH)] = overlay.TerrainType.CONTAINER
	assert_bool(solo.unit_los_checker.call(pair, enemy)).is_true()
	var spell := {"range_in": 12, "needs_los": true}
	assert_bool(solo.spell_candidates(caster, spell, 2, 1).has(enemy)).is_equal(not wall)


func test_the_bearer_and_its_unit_do_not_block_their_own_sight() -> void:
	await _through_conduit(false)


func test_the_companion_cannot_see_for_the_bearer_behind_a_wall() -> void:
	await _through_conduit(true)
