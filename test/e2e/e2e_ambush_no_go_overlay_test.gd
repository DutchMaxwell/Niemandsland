extends GdUnitTestSuite
## deploy-zone-overlays task 1.2: while the local player's Ambush prompt is open, the table draws the no-go areas -
## a contour at the rules core's arrival ring from every enemy base edge (an enemy's wider Repel Ambushers ring for
## that unit), red tint plus red rim - and the prompt's end clears them. Real: booted main.tscn, the real prompt, the
## real NmlCore.arrival_rings / arrival_projection / arrival_warning.

const INCH := 0.0254
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Reserve := preload("res://test/support/reserve_facade.gd")
const TerrainOverlayScript := preload("res://scripts/terrain_overlay.gd")
const LAYER := TerrainOverlayScript.PLACEMENT_AMBUSH_NO_GO

var _t: SkirmishTable


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "S")
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.current_round = 2


func after_test() -> void:
	if _t != null:
		if _t.main._solo_deploy_ui_btn2 != null:
			Reserve.keep_waiting(_t.main)   # a prompt a failed case left open
		await _t.runner.simulate_frames(2)
		_t.teardown()
	_t = null


func _round(gu: GameUnit, mm: int) -> GameUnit:
	gu.unit_properties["base_size_round"] = mm
	gu.unit_properties["base_is_oval"] = false
	return gu


## A one-model reserve unit of `player` on its tray (off the table), held in Ambush.
func _reserve(player: int, name: String, rules: Array = ["Ambush"]) -> GameUnit:
	var gu := _round(_t.unit("gff", player, name, 1, 1, 40.0, 0.0, {}, rules), 32)
	gu.unit_properties["ambush_reserve"] = true
	return gu


func _meshes() -> Array[MeshInstance3D]:
	return _t.main.terrain_overlay.placement_layer_meshes(LAYER)


## How far the no-go fill reaches past the base edge of the single enemy model `enemy` along +X, inches.
func _reach_in(enemy: GameUnit) -> float:
	var hi := -INF
	for mi in _meshes():
		if mi.name.begins_with("AmbushNoGoFill") and mi.mesh != null:
			hi = maxf(hi, mi.position.x + mi.mesh.get_aabb().end.x)
	var m := enemy.get_alive_models()[0] as ModelInstance
	var shape := SeparationChecker.shape_for_model(m)
	return (hi - shape.center.x - shape.radius) / INCH


func _open(pool: Array) -> void:
	Reserve.open_human_ambush_prompt(_t.main, 2, pool)
	await _t.runner.simulate_frames(2)


func test_the_no_go_contour_lies_at_the_core_ring_and_the_warning_agrees(timeout := 120000) -> void:
	var enemy := _round(_t.unit("gff", 2, "Raiders", 1, 1, 0.0, 6.0), 32)
	var mine := _reserve(1, "Ambushers")
	await _open([mine])
	assert_int(_meshes().size()).override_failure_message("the open prompt must draw the no-go area").is_greater(0)
	var own_in := float(SoloController.arrival_rings_of(mine)["ring_m"]) / INCH
	assert_float(own_in).is_equal_approx(9.0, 0.001)
	assert_float(_reach_in(enemy)).override_failure_message("the contour must lie 9\" from the base edge").is_equal_approx(own_in, 0.02)
	# The core's own warning at 0.1" inside and outside the drawn ring.
	var core: Object = ClassDB.instantiate("NmlCore")
	var e_shape := SeparationChecker.shape_for_model(enemy.get_alive_models()[0] as ModelInstance)
	for case: Array in [[8.9, false], [9.1, true]]:
		var at := e_shape.center.x + e_shape.radius + float(case[0]) * INCH + 0.016
		E2EBoot.place_unit_at(mine, Vector3(at, 0.0, e_shape.center.y))
		var gap := CoreActivation.melee_gap_in(mine, enemy)
		var warning: Dictionary = core.call("arrival_warning", own_in, [[gap, 0.0]], false)
		assert_bool(warning.is_empty()).override_failure_message("edge %.2f\" away: warned = %s" % [gap, not warning.is_empty()]).is_equal(case[1])


func test_a_repel_ambushers_unit_gets_its_wider_ring(timeout := 120000) -> void:
	var repel := _round(_t.unit("gff", 2, "Wardens", 1, 1, 0.0, 6.0, {}, ["Repel Ambushers"]), 32)
	var mine := _reserve(1, "Ambushers")
	var repel_in := float(SoloController.arrival_rings_of(repel)["repel_m"]) / INCH
	assert_float(repel_in).override_failure_message("the core must field Repel Ambushers' 12\"").is_equal_approx(12.0, 0.001)
	await _open([mine])
	assert_float(_reach_in(repel)).is_equal_approx(repel_in, 0.02)


func test_the_no_go_area_goes_when_the_prompt_ends(timeout := 120000) -> void:
	_round(_t.unit("gff", 2, "Raiders", 1, 1, 0.0, 6.0), 32)
	var first := _reserve(1, "First")
	await _open([first])
	assert_int(_meshes().size()).is_greater(0)
	Reserve.keep_waiting(_t.main)   # "None this round"
	await _t.runner.simulate_frames(4)
	assert_array(_meshes()).override_failure_message("\"None this round\" must clear the no-go area").is_empty()
	await _open([first])
	assert_int(_meshes().size()).is_greater(0)
	E2EBoot.place_unit_at(first, Vector3(0.0, 0.0, -0.4))
	Reserve.confirm_placed(_t.main)   # "Unit placed"
	await _t.runner.simulate_frames(4)
	assert_array(_meshes()).override_failure_message("\"Unit placed\" must clear the no-go area").is_empty()


func test_a_hotseat_seat_two_prompt_rings_seat_one(timeout := 120000) -> void:
	var seat1 := _round(_t.unit("gff", 1, "SeatOne", 1, 1, 0.0, -6.0), 32)
	_round(_t.unit("gff", 2, "SeatTwoOnTable", 1, 1, 10.0, 6.0), 32)
	var mine := _reserve(2, "SeatTwoAmbushers")
	_t.main.solo_controller.human_slot = 2   # what the hotseat arrival step does for seat 2's prompt
	_t.main.solo_controller.ai_slot = 1
	await _open([mine])
	var lo := INF
	for mi in _meshes():
		if mi.name.begins_with("AmbushNoGoFill") and mi.mesh != null:
			lo = minf(lo, mi.position.z + mi.mesh.get_aabb().position.z)
	var s := SeparationChecker.shape_for_model(seat1.get_alive_models()[0] as ModelInstance)
	assert_float((s.center.y - s.radius - lo) / INCH).override_failure_message("seat 2 must see seat 1's 9\" ring").is_equal_approx(9.0, 0.02)
	assert_int(_meshes().filter(func(mi: MeshInstance3D) -> bool: return mi.name.begins_with("AmbushNoGoFill")).size()) \
		.override_failure_message("only seat 1's unit casts a ring (one merged fill)").is_equal(1)


## Not a pass/fail bound: one redraw against a large army, printed for the review.
func test_one_redraw_against_a_large_army_is_timed(timeout := 180000) -> void:
	for i in 10:
		_round(_t.unit("gff", 2, "Squad%d" % i, 10, 1, -20.0 + 4.0 * i, 2.0), 32)
	var mine := _reserve(1, "Ambushers")
	var t0 := Time.get_ticks_usec()
	AmbushNoGoOverlay.show(_t.main.terrain_overlay, _t.main.solo_controller, [mine])
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("AMBUSH NO-GO REDRAW: 100 enemy models, %.1f ms" % ms)
	assert_int(_meshes().size()).is_greater(0)
	AmbushNoGoOverlay.clear(_t.main.terrain_overlay)


func test_the_ring_follows_the_selected_pool_unit(timeout := 120000) -> void:
	var enemy := _round(_t.unit("gff", 2, "Raiders", 1, 1, 0.0, 6.0), 32)
	var ambushers := _reserve(1, "Ambushers")
	var infiltrators := _reserve(1, "Infiltrators", ["Infiltrate"])
	var infiltrate_in := float(SoloController.arrival_rings_of(infiltrators)["ring_m"]) / INCH
	assert_float(infiltrate_in).override_failure_message("the core must field Infiltrate's 3\"").is_equal_approx(3.0, 0.001)
	await _open([ambushers, infiltrators])
	assert_float(_reach_in(enemy)).override_failure_message("nothing selected: the pool's largest ring").is_equal_approx(9.0, 0.02)
	var om = _t.main.object_manager
	om.select_objects([(infiltrators.models[0] as ModelInstance).node])
	await _t.runner.simulate_frames(2)
	assert_float(_reach_in(enemy)).override_failure_message("the selected Infiltrate unit's ring").is_equal_approx(infiltrate_in, 0.02)
	om._deselect_all()
	await _t.runner.simulate_frames(2)
	assert_float(_reach_in(enemy)).override_failure_message("deselected: back to the largest ring").is_equal_approx(9.0, 0.02)
	Reserve.keep_waiting(_t.main)
	await _t.runner.simulate_frames(4)
	om.select_objects([(infiltrators.models[0] as ModelInstance).node])
	await _t.runner.simulate_frames(2)
	assert_array(_meshes()).override_failure_message("a selection after the prompt ended must draw nothing").is_empty()


## True when world XZ point `p` lies inside one of the drawn no-go fills (their triangles).
func _in_no_go(p: Vector2) -> bool:
	for mi in _meshes():
		if not mi.name.begins_with("AmbushNoGoFill") or mi.mesh == null:
			continue
		var f: PackedVector3Array = mi.mesh.get_faces()
		for i in range(0, f.size(), 3):
			var a := f[i] + mi.position
			var b := f[i + 1] + mi.position
			var c := f[i + 2] + mi.position
			if Geometry2D.point_is_inside_triangle(p, Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(c.x, c.z)):
				return true
	return false


func test_an_own_ambush_beacon_circle_is_cut_out_and_outlined(timeout := 120000) -> void:
	var enemy := _round(_t.unit("gff", 2, "Raiders", 1, 1, 0.0, 6.0), 32)
	var beacon := _round(_t.unit("gff", 1, "Beacon", 1, 1, 0.0, -6.0, {}, ["Ambush Beacon"]), 32)
	var mine := _reserve(1, "Ambushers")
	var circles: Array = _t.main.solo_controller.beacon_points(1)
	assert_int(circles.size()).override_failure_message("the core must field the own beacon's circle").is_equal(1)
	var radius_in := float((circles[0] as Dictionary)["radius_m"]) / INCH
	assert_float(radius_in).is_equal_approx(6.0, 0.001)
	await _open([mine])
	var centre := (beacon.get_alive_models()[0] as ModelInstance).node.global_position
	var e := (enemy.get_alive_models()[0] as ModelInstance).node.global_position
	# Two points on the line from the beacon toward the enemy, both well inside the enemy's 9" ring:
	# 5.9" from the beacon (the core covers a model there) and 6.1" (it does not).
	for case: Array in [[5.9, false], [6.1, true]]:
		var p := Vector2(centre.x, centre.z + float(case[0]) * INCH)
		assert_float((e.z - p.y) / INCH).is_less(9.0)
		var covered := bool(SoloController.beacon_reads_of(PackedVector2Array([p]), circles)["cover"].get("covered", false))
		assert_bool(covered).is_equal(not bool(case[1]))
		assert_bool(_in_no_go(p)).override_failure_message("%.1f\" from the beacon: expected no-go = %s" % [case[0], case[1]]).is_equal(case[1])
	assert_int(_t.main.terrain_overlay.placement_layer_meshes(TerrainOverlayScript.PLACEMENT_AMBUSH_WAIVER).size()) \
		.override_failure_message("the beacon circle must be outlined").is_greater(0)
	Reserve.keep_waiting(_t.main)
	await _t.runner.simulate_frames(4)
	assert_array(_t.main.terrain_overlay.placement_layer_meshes(TerrainOverlayScript.PLACEMENT_AMBUSH_WAIVER)) \
		.override_failure_message("the outline goes with the prompt").is_empty()
