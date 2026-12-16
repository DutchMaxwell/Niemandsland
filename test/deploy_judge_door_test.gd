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


## Joined hero: a Scout unit's attached hero is measured as part of the unit for the Scout gap and the table edge,
## even when the host stands far away.
func test_a_scout_units_joined_hero_is_measured_for_the_scout_gap(timeout := 120000) -> void:
	var host := _t.unit("gff", 1, "Pathfinders", 1, 1, 20.0, -14.0, {}, ["Scout"])
	var hero := _t.unit("gff", 1, "Leader", 1, 1, 0.0, -8.0, {}, ["Hero"])
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	_t.unit("gff", 2, "Raiders", 1, 1, 0.0, 0.0)
	var why: String = _t.main.table_deploy_break(host)
	assert_str(why).is_equal(
		"stands 6.7\" from Raiders — Scouts deploy over 9\" from enemy units that are not Scouts")
	(hero.models[0] as ModelInstance).node.global_position = Vector3(20.0 * INCH, 0.0, -15.0 * INCH)
	assert_str(_t.main.table_deploy_break(host)).override_failure_message("hero clear of gap and inside band").is_empty()
	(hero.models[0] as ModelInstance).node.global_position = Vector3(20.0 * INCH, 0.0, -1.0 * INCH)
	assert_str(_t.main.table_deploy_break(host)).is_equal(
		"stands 23.6\" from P1's table edge — Scouts deploy fully within 9\" past the 12\" zone")


## Fractional disc centre (VIP mission's marker_disc_12): a 12 in disc around (2.7, -5.4) keeps its exact float centre;
## a 32 mm base whose far rim sits 11.7 in from (2.7, -5.4) is fully inside, and one poking past 12 in warns.
func test_a_fractional_disc_zone_keeps_its_float_centre(timeout := 120000) -> void:
	_t.main.terrain_overlay.set_style_zones(DeploymentCatalog.disc_style(Vector2(2.7, -5.4), 12.0))
	var a := _t.unit("gff", 1, "Alpha", 1, 1, 13.77, -5.4)
	var r_in: float = SoloController.model_base_radius_m(a.models[0] as ModelInstance) / INCH
	assert_float(13.77 - 2.7 + r_in).override_failure_message("far rim must sit inside 12 in").is_less(11.9)
	assert_str(_t.main.table_deploy_break(a)).override_failure_message("base fully inside the float disc").is_empty()
	(a.models[0] as ModelInstance).node.global_position = Vector3(14.3 * INCH, 0.0, -5.4 * INCH)
	assert_str(_t.main.table_deploy_break(a)).is_equal("stands outside its deployment zone — units deploy fully within it")


## Oval enemy base: the door passes [oval, semi_x, semi_z, yaw] so the Scout gap reads the true oriented oval edge.
func test_an_oval_enemy_base_is_measured_by_its_true_shape_and_yaw(timeout := 120000) -> void:
	var s := _t.unit("gff", 1, "Pathfinders", 1, 1, 0.0, -11.5, {}, ["Scout"])
	var foe := _t.unit("gff", 2, "Tank", 1, 1, 0.0, 0.0)
	foe.unit_properties["base_is_oval"] = true
	foe.unit_properties["base_width_mm"] = 70
	foe.unit_properties["base_depth_mm"] = 105
	foe.unit_properties["base_size_round"] = 0
	var why: String = _t.main.table_deploy_break(s)
	assert_str(why).is_equal(
		"stands 8.8\" from Tank — Scouts deploy over 9\" from enemy units that are not Scouts")
	(foe.models[0] as ModelInstance).node.global_rotation.y = PI * 0.5
	assert_str(_t.main.table_deploy_break(s)).override_failure_message("short axis rotated toward Scout clears 9 in").is_empty()


func test_scout_band_checks_the_last_base_up_to_the_edge(timeout := 120000) -> void:
	var scouts := _t.unit("gf", 1, "Scouts", 2, 1, 0.0, -6.0, {}, ["Scout"])
	var last := scouts.models.back() as ModelInstance
	var radius := SoloController.model_base_radius_m(last)
	var readings := {21.0: "", 21.001: ">21.00", 21.01: "21.01", 21.049: "21.05", 21.12: "21.1", 22.0: "22"}
	for far in readings:
		last.node.global_position.z = (far - 24.0) * INCH - radius
		var why: String = _t.main.table_deploy_break(scouts)
		assert_bool(why.is_empty()).override_failure_message("Far rim at %s inches: %s" % [far, why]).is_equal(far == 21.0)
		if far > 21.0:
			assert_str(why).starts_with("stands %s\" from P1" % readings[far])
