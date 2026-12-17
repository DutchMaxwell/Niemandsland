extends GdUnitTestSuite
## Issue #4645 (Part 1/2): Scout deployment phase overlay.
## During the Scout deployment phase the table draws:
##   1. The player's own deployment zone extended by NmlCore.scout_band's band_in (9" at v3.6, 12" below),
##   2. Red exclusion rings (gap_in = 9" at v3.6, none below) measured from BASE EDGES around every on-table
##      non-Scout enemy unit (skipping enemy Scouts, reserves, and off-table tray units).
## Both layers vanish automatically when the phase ends (PLAYING / clear).
## Real: booted main.tscn, real TerrainOverlay 3D meshes, real NmlCore.scout_band + deploy_scout + deploy_break.

const INCH := 0.0254
const TerrainOverlayScript := preload("res://scripts/terrain_overlay.gd")

var _t: SkirmishTable


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "S")
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	_t.main.terrain_overlay.set_deployment_zones(TerrainOverlayScript.DeploymentType.FRONT_LINE)
	_t.main.terrain_overlay.set_deployment_zones_visible(true)


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _set_round_base_mm(gu: GameUnit, mm: int) -> void:
	gu.unit_properties["base_size_round"] = mm
	gu.unit_properties["base_is_oval"] = false


func _set_oval_base_mm(gu: GameUnit, width_mm: int, depth_mm: int, yaw_rad: float) -> void:
	gu.unit_properties["base_is_oval"] = true
	gu.unit_properties["base_width_mm"] = width_mm
	gu.unit_properties["base_depth_mm"] = depth_mm
	var node: Node3D = (gu.models[0] as ModelInstance).node
	node.rotation = Vector3(0.0, yaw_rad, 0.0)


func _mesh_z_extents(meshes: Array, prefix: String) -> Vector2:
	var lo := INF
	var hi := -INF
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi == null or not is_instance_valid(mi) or not mi.name.begins_with(prefix) or mi.mesh == null:
			continue
		var aabb: AABB = mi.mesh.get_aabb()
		lo = minf(lo, mi.position.z + aabb.position.z)
		hi = maxf(hi, mi.position.z + aabb.end.z)
	return Vector2(lo, hi)


func test_scout_phase_overlay_extended_zone_and_non_scout_base_edge_rings(timeout := 120000) -> void:
	# Enemy units on table (4x4 ft = -24"..+24" in X and Z):
	#   1) 32 mm round non-Scout at (-10", +14") -> MUST get red 9" base-edge ring
	#   2) 60 mm round non-Scout at (+10", +7") -> MUST get red 9" base-edge ring (larger radius than 32 mm,
	#      and its southern edge sits inside P1's 21" Scout band so deploy_break tests the 9" gap cleanly)
	#   3) 75x42 mm oval non-Scout (rotated) at (0", +16") -> MUST get red 9" oval contour
	#   4) Enemy Scout at (0", +6") -> MUST NOT get a ring
	#   5) Enemy Ambush reserve at (-6", +10") -> MUST NOT get a ring
	#   6) Enemy off-table (on tray at x = +40") -> MUST NOT get a ring
	var e32 := _t.unit("gff", 2, "Grunt32", 1, 1, -10.0, 14.0)
	_set_round_base_mm(e32, 32)
	var e60 := _t.unit("gff", 2, "Walker60", 1, 1, 10.0, 7.0)
	_set_round_base_mm(e60, 60)
	var e_oval := _t.unit("gff", 2, "BikeOval", 1, 1, 0.0, 16.0)
	_set_oval_base_mm(e_oval, 75, 42, PI * 0.25)
	var e_scout := _t.unit("gff", 2, "EnemyScouts", 1, 1, 0.0, 1.0, {}, ["Scout"])
	var e_reserve := _t.unit("gff", 2, "Ambushers", 1, 1, -6.0, 10.0, {}, ["Ambush"])
	e_reserve.unit_properties["ambush_reserve"] = true
	var e_tray := _t.unit("gff", 2, "OnTray", 1, 1, 40.0, 0.0)

	var p_scout := _t.unit("gff", 1, "MyScouts", 1, 1, 0.0, -30.0, {}, ["Scout"])
	_set_round_base_mm(p_scout, 32)

	_t.scout_phase([e32, e60, e_oval, e_scout, e_reserve, e_tray])
	_t.main.sync_scout_phase_overlay()
	await _t.runner.simulate_frames(2)

	var ov: Node3D = _t.main.terrain_overlay
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("Scout overlay must be active").is_true()
	assert_int(ov.scout_overlay_meshes.size()).override_failure_message("Scout overlay must create 3D meshes").is_greater(0)

	var state: Dictionary = ov.scout_phase_overlay_state()
	assert_float(float(state.get("band_in", 0.0))).is_equal_approx(9.0, 0.01)
	assert_float(float(state.get("gap_in", 0.0))).is_equal_approx(9.0, 0.01)
	assert_bool(bool(state.get("own_neg_z", false))).is_true()

	# Extended P1 Front-Line zone: -24" .. -3" (12" + 9" = 21" deep from -24" edge).
	var z_ext := _mesh_z_extents(ov.scout_overlay_meshes, "ScoutZoneFill")
	assert_float(z_ext.x).override_failure_message("Scout zone back edge at -24 in").is_equal_approx(-24.0 * INCH, 0.002)
	assert_float(z_ext.y).override_failure_message("Scout zone front edge at -3 in (21 in from P1 edge)").is_equal_approx(-3.0 * INCH, 0.002)

	# Exactly the 3 qualifying on-table non-Scout enemy models produce exclusion shapes.
	var shapes: Array = state.get("exclusion_shapes", [])
	assert_int(shapes.size()).override_failure_message("Expected 3 non-Scout on-table enemy shapes, got %s" % [shapes]).is_equal(3)

	var by_x := {}
	for s in shapes:
		var sd := s as Dictionary
		var c: Vector2 = sd["center"]
		by_x[roundi(c.x / INCH)] = sd
	assert_bool(by_x.has(-10)).override_failure_message("32mm non-Scout included").is_true()
	assert_bool(by_x.has(10)).override_failure_message("60mm non-Scout included").is_true()
	assert_bool(by_x.has(0)).override_failure_message("Oval non-Scout included").is_true()

	# Base-edge measurement: 32mm -> 0.016m + 9", 60mm -> 0.030m + 9" (14mm wider!).
	var r32: float = float((by_x[-10] as Dictionary)["outer_radius"])
	var r60: float = float((by_x[10] as Dictionary)["outer_radius"])
	assert_float(r32).is_equal_approx(0.016 + 9.0 * INCH, 0.0005)
	assert_float(r60).is_equal_approx(0.030 + 9.0 * INCH, 0.0005)
	assert_float(r60 - r32).is_equal_approx(0.014, 0.0005)

	# Oval base contour preserves directional base-edge distance (semi_x + 9" vs semi_z + 9").
	var oval_shape := SeparationChecker.shape_for_model(e_oval.models[0] as ModelInstance)
	var oval_contour: PackedVector2Array = ov.exclusion_contour_for_shape(oval_shape, 9.0 * INCH)
	assert_int(oval_contour.size()).is_greater_equal(32)
	var max_dist := 0.0
	var min_dist := INF
	for pt in oval_contour:
		var d := pt.distance_to(oval_shape.center)
		max_dist = maxf(max_dist, d)
		min_dist = minf(min_dist, d)
	assert_float(max_dist).is_equal_approx(maxf(oval_shape.semi_x, oval_shape.semi_z) + 9.0 * INCH, 0.002)
	assert_float(min_dist).is_equal_approx(minf(oval_shape.semi_x, oval_shape.semi_z) + 9.0 * INCH, 0.002)

	# Cross-check against NmlCore.deploy_break (table_deploy_break):
	# A 32mm Scout (r = 0.016m) placed with base edge 0.05" INSIDE the red 9" ring around e60 triggers scout_gap;
	# placed 0.05" OUTSIDE the red 9" ring around e60 is legal ("").
	var p_node: Node3D = (p_scout.models[0] as ModelInstance).node
	var e60_pos: Vector3 = (e60.models[0] as ModelInstance).node.global_position
	var boundary_center_dist := r60 + 0.016
	p_node.global_position = Vector3(e60_pos.x, 0.0, e60_pos.z - (boundary_center_dist - 0.05 * INCH))
	var inside_msg: String = _t.main.table_deploy_break(p_scout)
	assert_bool(inside_msg.contains("over 9\"")).override_failure_message("Inside red ring must trigger core scout_gap, got: '%s'" % inside_msg).is_true()
	p_node.global_position = Vector3(e60_pos.x, 0.0, e60_pos.z - (boundary_center_dist + 0.05 * INCH))
	var outside_msg: String = _t.main.table_deploy_break(p_scout)
	assert_str(outside_msg).override_failure_message("Just outside red ring (and inside 21in zone) must be legal").is_empty()

	# Also verify EnemyScouts has NO red ring: placing p_scout 3" from e_scout (x=-1", z=-4" -> >9" from all non-Scouts) is legal.
	p_node.global_position = Vector3(-1.0 * INCH, 0.0, -4.0 * INCH)
	assert_str(_t.main.table_deploy_break(p_scout)).override_failure_message("Near enemy Scout only must be legal").is_empty()


func test_scout_phase_overlay_respects_flipped_side_style_zone_and_legacy_epoch(timeout := 120000) -> void:
	var ov: Node3D = _t.main.terrain_overlay
	var enemy := _t.unit("gff", 2, "Enemy", 1, 1, 0.0, -14.0)
	_t.scout_phase([enemy])

	# Flipped sides: human owns +Z edge (+3" .. +24").
	ov.set_deployment_colors_flipped(true)
	_t.main.sync_scout_phase_overlay()
	await _t.runner.simulate_frames(2)
	var z_flipped := _mesh_z_extents(ov.scout_overlay_meshes, "ScoutZoneFill")
	assert_float(z_flipped.x).is_equal_approx(3.0 * INCH, 0.002)
	assert_float(z_flipped.y).is_equal_approx(24.0 * INCH, 0.002)

	# Style zone (disc around (-10", -10") r = 6" -> extended by 9" to r = 15", clamped to table).
	ov.set_deployment_colors_flipped(false)
	ov.set_style_zones(DeploymentCatalog.disc_style(Vector2(-10.0, -10.0), 6.0))
	_t.main.sync_scout_phase_overlay()
	await _t.runner.simulate_frames(2)
	var z_disc := _mesh_z_extents(ov.scout_overlay_meshes, "ScoutZoneFill")
	assert_float(z_disc.x).override_failure_message("Disc -10 - 15 = -25 clamped to -24 in (got %s)" % [z_disc]).is_equal_approx(-24.0 * INCH, 0.003)
	assert_float(z_disc.y).override_failure_message("Disc -10 + 15 = +5 in (got %s)" % [z_disc]).is_equal_approx(5.0 * INCH, 0.003)

	# Polygon style zone (corner rectangle [-24..-12, -24..-12] -> extended outward by 9" to [-24..-3, -24..-3]).
	ov.set_style_zones({"zones": {"1": [[[-24, -24], [-12, -24], [-12, -12], [-24, -12]]], "2": [[[12, 12], [24, 12], [24, 24], [12, 24]]]}})
	_t.main.sync_scout_phase_overlay()
	await _t.runner.simulate_frames(2)
	var z_poly := _mesh_z_extents(ov.scout_overlay_meshes, "ScoutZoneFill")
	assert_float(z_poly.x).is_equal_approx(-24.0 * INCH, 0.003)
	assert_float(z_poly.y).override_failure_message("Corner polygon -12 + 9 = -3 in (got %s)" % [z_poly]).is_equal_approx(-3.0 * INCH, 0.003)

	# Below EPOCH_73_V36: 12" scout band (24" Front-Line depth) and ZERO enemy exclusion rings.
	ov.set_deployment_zones(TerrainOverlayScript.DeploymentType.FRONT_LINE)
	_t.need_epoch(72)
	_t.main.sync_scout_phase_overlay()
	await _t.runner.simulate_frames(2)
	var legacy_state: Dictionary = ov.scout_phase_overlay_state()
	assert_float(float(legacy_state.get("band_in", 0.0))).is_equal_approx(12.0, 0.01)
	assert_float(float(legacy_state.get("gap_in", -1.0))).is_equal_approx(0.0, 0.01)
	assert_array(legacy_state.get("exclusion_shapes", [])).override_failure_message("Epoch < 73 has no enemy exclusion ring").is_empty()
	var z_legacy := _mesh_z_extents(ov.scout_overlay_meshes, "ScoutZoneFill")
	assert_float(z_legacy.y).override_failure_message("Epoch < 73 Front-Line Scout zone reaches 0 in (12+12=24 in)").is_equal_approx(0.0, 0.002)


func test_scout_phase_overlay_appears_automatically_and_vanishes_at_phase_end(timeout := 120000) -> void:
	var ov: Node3D = _t.main.terrain_overlay
	var enemy := _t.unit("gff", 2, "EnemyLine", 1, 1, 0.0, 14.0)
	var h_main := _t.unit("gff", 1, "Infantry", 1, 1, 0.0, -18.0)
	var h_scout := _t.unit("gff", 1, "Scouts", 1, 1, 0.0, -30.0, {}, ["Scout"])

	# Start in MAIN phase (overlay must be OFF) with human_scouts pending.
	_t.main_phase([enemy, h_main], PackedStringArray([h_scout.get_name()]))
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("Inactive during main phase").is_false()

	# Transition MAIN -> SCOUT through the real deployment UI button ("Done" -> deploy_turn -> scout stage).
	_t.show_deploy_turn()
	await _t.runner.simulate_frames(2)
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("Still inactive in main phase turn UI").is_false()
	assert_bool(_t.press_button("✓ Done — close the phase")).override_failure_message("Main-phase close button must be visible").is_true()
	await _t.runner.simulate_frames(3)

	# Now inside SCOUT phase automatically!
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("Scout overlay must auto-activate on entering Scout phase").is_true()
	assert_int(ov.scout_overlay_meshes.size()).is_greater(0)

	# Place the Scout on the table and close the Scout phase -> PLAYING -> overlay MUST vanish.
	(h_scout.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, -6.0 * INCH)
	assert_bool(_t.press_button("✓ Done — close the phase")).override_failure_message("Scout-phase close button must be visible").is_true()
	await _t.runner.simulate_frames(4)

	assert_int(int(_t.main.opr_army_manager.game_phase)).is_equal(int(OPRArmyManager.GamePhase.PLAYING))
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("Scout overlay must vanish when deployment ends").is_false()
	assert_array(ov.scout_overlay_meshes).override_failure_message("All Scout overlay meshes must be cleared").is_empty()


func test_scout_phase_overlay_clears_on_phase_change_and_clear_overlay(timeout := 120000) -> void:
	var ov: Node3D = _t.main.terrain_overlay
	var enemy := _t.unit("gff", 2, "Enemy", 1, 1, 0.0, 14.0)
	_t.scout_phase([enemy])
	_t.main.sync_scout_phase_overlay()
	await _t.runner.simulate_frames(2)
	assert_bool(ov.is_scout_phase_overlay_active()).is_true()

	# Switching GamePhase directly to PLAYING clears the overlay.
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await _t.runner.simulate_frames(2)
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("PLAYING phase change must clear overlay").is_false()
	assert_array(ov.scout_overlay_meshes).is_empty()

	# Re-activate in DEPLOYMENT, then clear_overlay() (table reset/resize) must also clear it.
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	_t.scout_phase([enemy])
	_t.main.sync_scout_phase_overlay()
	await _t.runner.simulate_frames(2)
	assert_bool(ov.is_scout_phase_overlay_active()).is_true()
	ov.clear_overlay()
	await _t.runner.simulate_frames(2)
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("clear_overlay must clear scout overlay").is_false()
	assert_array(ov.scout_overlay_meshes).is_empty()


func test_scout_phase_overlay_clear_table_dismisses_it(timeout := 120000) -> void:
	var ov: Node3D = _t.main.terrain_overlay
	var enemy := _t.unit("gff", 2, "Enemy", 1, 1, 0.0, 14.0)
	var scout := _t.unit("gff", 1, "Scouts", 1, 1, 0.0, -30.0, {}, ["Scout"])
	_t.scout_phase([enemy, scout])
	_t.main.sync_scout_phase_overlay()
	await _t.runner.simulate_frames(2)
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("Scout overlay must be active before Clear Table").is_true()

	_t.main._do_clear_all()
	await _t.runner.simulate_frames(2)
	assert_int(int(_t.main.opr_army_manager.game_phase)).is_equal(int(OPRArmyManager.GamePhase.DEPLOYMENT))
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("Clear Table must dismiss the Scout overlay").is_false()
	assert_array(ov.scout_overlay_meshes).override_failure_message("Clear Table must remove all Scout overlay meshes").is_empty()

	_t.main.sync_scout_phase_overlay()
	await _t.runner.simulate_frames(2)
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("A later sync must not redraw the Scout overlay on the cleared table").is_false()


## Stands in for the rules core with its Scout band answer withheld.
class NoScoutBand extends RefCounted:
	func scout_band(_epoch: int) -> Dictionary:
		return {}


func test_scout_phase_overlay_without_a_core_band_reports_and_draws_nothing(timeout := 120000) -> void:
	var ov: Node3D = _t.main.terrain_overlay
	_t.scout_phase([_t.unit("gff", 2, "Enemy", 1, 1, 0.0, -14.0)])
	_t.main.sync_scout_phase_overlay()
	await _t.runner.simulate_frames(2)
	assert_array(ov.scout_overlay_meshes).override_failure_message("the real answer draws the band").is_not_empty()
	var real: Object = AiEv.core
	var withheld := func() -> void:   # swapped only inside this synchronous call: no frame sees the stand-in
		AiEv.core = NoScoutBand.new()
		_t.main.sync_scout_phase_overlay()
		AiEv.core = real
	await assert_error(withheld).is_push_error("CoreActivation.scout_band: the rules core gave no Scout band (%s)" % [{}])
	AiEv.core = real
	await _t.runner.simulate_frames(2)
	assert_array(ov.scout_overlay_meshes).override_failure_message("no band of the table's own numbers").is_empty()


func _select(gu: GameUnit) -> void:
	var nodes: Array[Node3D] = []
	for m in gu.get_alive_models():
		nodes.append((m as ModelInstance).node)
	_t.main.object_manager.select_objects(nodes)


## Two humans at one screen: no AI seat, no solo deployment guide.
func _hotseat() -> void:
	_t.main.solo_ai_slots = {}
	_t.main._solo_deploy_fsm = {}


func test_hotseat_seat_two_selects_its_scouts_and_sees_its_band(timeout := 120000) -> void:
	var ov: Node3D = _t.main.terrain_overlay
	var grunts := _t.unit("gff", 1, "Grunts", 1, 1, 0.0, -14.0)
	_set_round_base_mm(grunts, 32)
	var p1_scouts := _t.unit("gff", 1, "P1Scouts", 1, 1, 8.0, -10.0, {}, ["Scout"])
	var p2_scouts := _t.unit("gff", 2, "P2Scouts", 1, 1, 0.0, 30.0, {}, ["Scout"])
	_t.main._solo_deploy_fsm = {}
	_select(p2_scouts)
	await _t.runner.simulate_frames(2)
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("a solo table keeps its own Scout stage").is_false()

	_hotseat()
	_select(p2_scouts)
	await _t.runner.simulate_frames(2)
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("seat 2's Scout selected").is_true()
	var state: Dictionary = ov.scout_phase_overlay_state()
	assert_bool(bool(state.get("own_neg_z", true))).override_failure_message("seat 2's zone").is_false()
	var z_ext := _mesh_z_extents(ov.scout_overlay_meshes, "ScoutZoneFill")
	assert_float(z_ext.x).override_failure_message("12\" + 9\" from seat 2's edge reaches +3\"").is_equal_approx(3.0 * INCH, 0.002)
	assert_float(z_ext.y).is_equal_approx(24.0 * INCH, 0.002)
	assert_int((state.get("exclusion_shapes", []) as Array).size()) \
		.override_failure_message("a contour around seat 1's Grunts only, not its Scouts").is_equal(1)

	_select(grunts)
	await _t.runner.simulate_frames(2)
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("no Scout selected").is_false()
	_select(p1_scouts)
	await _t.runner.simulate_frames(2)
	assert_bool(bool(ov.scout_phase_overlay_state().get("own_neg_z", false))).override_failure_message("seat 1's band").is_true()
	_t.main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await _t.runner.simulate_frames(2)
	assert_bool(ov.is_scout_phase_overlay_active()).override_failure_message("gone when deployment ends").is_false()


## A real NetworkManager with only the transport swapped out, this machine on `slot`.
func _online_as(slot: int) -> Node:
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func get_my_player_slot() -> int:\n\treturn %d\n" % slot \
		+ "func _remote_call(_m: String, _a: Array, _t: int = 0) -> void:\n\tpass\n" \
		+ "func send_command(_type: String, _payload: Variant = {}, _peer: int = 0) -> bool:\n\treturn true\n"
	assert_int(src.reload()).is_equal(OK)
	var net: Node = src.new()
	net.army_manager = _t.main.opr_army_manager
	return net


func test_online_only_the_scouts_owner_sees_the_band(timeout := 120000) -> void:
	var ov: Node3D = _t.main.terrain_overlay
	var host_scouts := _t.unit("gff", 1, "HostScouts", 1, 1, 0.0, -30.0, {}, ["Scout"])
	var guest_scouts := _t.unit("gff", 2, "GuestScouts", 1, 1, 0.0, 30.0, {}, ["Scout"])
	_hotseat()
	var real_net: Node = _t.main.network_manager
	for case: Array in [[1, host_scouts, true], [2, host_scouts, false], [2, guest_scouts, true]]:
		var net := _online_as(int(case[0]))
		_t.main.network_manager = net
		_select(case[1])
		await _t.runner.simulate_frames(2)
		assert_bool(ov.is_scout_phase_overlay_active()) \
			.override_failure_message("slot %d selects %s" % [case[0], (case[1] as GameUnit).get_name()]).is_equal(case[2])
		_t.main.object_manager._deselect_all()
		_t.main.network_manager = real_net
		net.free()
	assert_bool(ov.is_scout_phase_overlay_active()).is_false()
