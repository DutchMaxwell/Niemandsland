extends GdUnitTestSuite
## one-core-deploy/legality: the rules core judges a hand-placed unit (`NmlCore.deploy_break` behind
## `main.table_deploy_break`, warn and allow) on every seat type. Real: the main scene, the hotseat seat, a 4 x 4 ft table.
## The style zone is "fully within" (rules 3.6 p.6): a base whose centre is inside but whose rim pokes out breaks; the
## table's own check read the centre only. The edge and the Scout gap keep the table's wording and numbers.

const INCH := 0.0254

var _t: SkirmishTable


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "H")
	await _t.table_feet(Vector2(4, 4))


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## RED on the table's own check: the centre stands 0.3 in inside player 1's style zone, the base rim 0.3 in outside.
func test_a_base_poking_out_of_a_style_zone_breaks_deployment(timeout := 120000) -> void:
	_t.main.terrain_overlay.set_style_zones({"zones": {
		"1": [[[-24, -24], [24, -24], [24, -12], [-24, -12]]], "2": [[[-24, 12], [24, 12], [24, 24], [-24, 24]]]}})
	var a := _t.unit("gff", 1, "Alpha", 1, 1, 0.0, -12.3)
	var r_in: float = SoloController.model_base_radius_m(a.models[0] as ModelInstance) / INCH
	assert_float(r_in).override_failure_message("the base must reach past the zone line").is_greater(0.3)
	assert_str(_t.main.table_deploy_break(a)).is_equal("stands outside its deployment zone — units deploy fully within it")
	(a.models[0] as ModelInstance).node.global_position.z = -18.0 * INCH
	assert_str(_t.main.table_deploy_break(a)).override_failure_message("well inside the zone").is_empty()


## Parity: the 12 in edge reads as before (the e2e warning test's 14.6 in), and inside it says nothing.
func test_the_edge_reads_as_before(timeout := 120000) -> void:
	var a := _t.unit("gff", 1, "Alpha", 1, 1, 0.0, -10.0)
	assert_str(_t.main.table_deploy_break(a)).is_equal("stands 14.6\" from P1's table edge — units deploy fully within 12\" of it")
	(a.models[0] as ModelInstance).node.global_position.z = -18.0 * INCH
	assert_str(_t.main.table_deploy_break(a)).is_empty()


## Parity: a Scout inside the 9 in gap to an enemy that is not a Scout names it and the gap, base edge to base edge.
func test_a_scout_inside_the_gap_names_the_enemy(timeout := 120000) -> void:
	var s := _t.unit("gff", 1, "Pathfinders", 1, 1, 0.0, -8.0, {}, ["Scout"])
	_t.unit("gff", 2, "Raiders", 1, 1, 0.0, 0.0)
	var why: String = _t.main.table_deploy_break(s)
	assert_str(why).override_failure_message(why).starts_with("stands ")
	assert_str(why).override_failure_message(why).ends_with("\" from Raiders — Scouts deploy over 9\" from enemy units that are not Scouts")
