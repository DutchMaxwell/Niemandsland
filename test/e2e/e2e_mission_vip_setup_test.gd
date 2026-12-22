extends GdUnitTestSuite
## NML-1010 wave D, D14.4 (core + AI side): the VIP Escort marker is set up once the defender is known —
## the AI rule's start spot on the defender's own table edge, `deploy_edge` on the marker, the objective on
## the table owned by the defender, and the runtime zone style "marker_disc_12" the defender's deployment
## phase names. The catalog entry itself lands last, so a synthetic entry is the fixture here.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
## Mirrors core acts.rs EPOCH_190_MISSION_MARKER_SPOTS. This suite pins the rule below it (the AI defender's VIP starts at
## the middle of its own edge); from 190 the AI defender picks a band spot (e2e_solo_vip_band_spot_test).
const EPOCH_190_MISSION_MARKER_SPOTS := 190

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = EPOCH_190_MISSION_MARKER_SPOTS - 1
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	var cat := MissionCatalog._catalog()
	cat["vip_fixture"] = {"name": "VIP Fixture", "family": "attack_defend", "rounds": 6, "scoring": "escort",
		"deployment": "front_line", "roles": true,
		"markers": {"count": 1, "placement": "vip_edge", "mobile": true}}
	SoloHarness.start(_main, [2])
	_main._solo_mission_id = "vip_fixture"


func after_test() -> void:
	SoloController.mission_reset("end", {})
	MissionCatalog.reset_cache()
	DeploymentCatalog.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	AiActRecorder.rules_epoch = _epoch_before


func test_the_ai_rule_picks_the_defenders_own_edge() -> void:
	var p1 := MissionCatalog.vip_start(1)
	assert_float((p1["pos"] as Vector2).y).is_equal_approx(-21.0, 0.0001)
	assert_int(int(p1["deploy_edge"])).is_equal(-1)
	var p2 := MissionCatalog.vip_start(2, 48.0)
	assert_float((p2["pos"] as Vector2).y).is_equal_approx(21.0, 0.0001)
	assert_int(int(p2["deploy_edge"])).is_equal(1)
	assert_float((p2["pos"] as Vector2).x).is_equal(0.0)


func test_the_roles_step_sets_up_the_marker_and_the_disc_zone() -> void:
	_main._solo_apply_mission_if_chosen()
	_main._solo_roles_set(1, "attacker")   # P1 attacks, P2 defends
	assert_int(SoloController.mission_markers.size()).is_equal(1)
	assert_int(int(SoloController.mission_markers[0]["deploy_edge"])).is_equal(1)
	var spots: Array = _main.terrain_overlay.get_objectives()
	assert_int(spots.size()).is_equal(1)
	assert_float((spots[0] as Vector3).z / 0.0254).is_equal_approx(21.0, 0.001)
	assert_int(_main.terrain_overlay.get_objective_owner(0)).is_equal(2)
	var disc2 := DeploymentCatalog.zone_shapes("marker_disc_12", 2)
	var disc1 := DeploymentCatalog.zone_shapes("marker_disc_12", 1)
	assert_bool(SoloController.point_in_deploy_zone(disc2, Vector2(0, 21 - 11) * 0.0254)).is_true()
	assert_bool(SoloController.point_in_deploy_zone(disc2, Vector2(0, 21 - 13) * 0.0254)).is_false()
	assert_bool(SoloController.point_in_deploy_zone(disc1, Vector2(11, 21) * 0.0254)).is_true()


func test_the_shipped_entry_drives_the_same_setup() -> void:
	_main._solo_mission_id = "vip_escort"
	_main._solo_apply_mission_if_chosen()
	assert_int(_main.solo_controller.game_rounds).is_equal(6)
	assert_str(SoloController.mission_scoring).is_equal("escort")
	SoloHarness.instant(_main)   # no pick UI for the human defender: the AI rule starts the VIP
	_main._solo_roles_set(2, "attacker")   # P2 attacks, so P1 defends
	assert_int(int(SoloController.mission_markers[0]["deploy_edge"])).is_equal(-1)
	assert_float((_main.terrain_overlay.get_objectives()[0] as Vector3).z / 0.0254).is_equal_approx(-21.0, 0.001)
	assert_bool(DeploymentCatalog.style_ids().has("marker_disc_12")).is_true()


func test_a_mission_without_a_mobile_marker_is_left_alone() -> void:
	_main._solo_mission_id = "duel"
	_main._solo_vip_setup()
	assert_bool(DeploymentCatalog.style_ids().has("marker_disc_12")).is_false()


## Maintainer choice B: a HUMAN VIP defender gets the Map Tool with all four 6" bands and ONE click places the
## marker AND sets deploy_edge. RED (the parent): the human defender silently got the AI's edge.
func _human_defender_opens_the_pick(defender := 1) -> Control:
	_main._solo_mission_id = "vip_escort"
	_main._solo_apply_mission_if_chosen()
	SoloHarness.instant(_main, false)
	SoloHarness.start(_main, [3 - defender], defender)
	_main._solo_roles_set(3 - defender, "attacker")   # NACHTMAHR attacks, the human defends
	return _main.map_layout_editor


func _click_table_spot(editor: Control, x_in: float, z_in: float) -> void:
	var inch: Vector2 = editor._relic_world_to_inch(Vector3(x_in * 0.0254, 0.0, z_in * 0.0254))
	var canvas_pos: Vector2 = editor.grid_container.get_global_transform() * editor._inch_to_screen_pos(inch)
	E2EBoot.motion_canvas(get_viewport(), canvas_pos)
	E2EBoot.click_canvas(get_viewport(), canvas_pos, true)
	E2EBoot.click_canvas(get_viewport(), canvas_pos, false)


func test_a_human_defender_clicks_the_far_band_and_the_edge_follows_the_click() -> void:
	var editor := _human_defender_opens_the_pick()
	await _runner.simulate_frames(2)
	assert_bool(editor.vip_pick_active).is_true()
	assert_int(_main.terrain_overlay.get_objectives().size()).is_equal(0)   # no marker is on the table before the click
	_click_table_spot(editor, 12.0, 21.0)   # the +z band, NOT the human's own (-z) edge
	assert_bool(editor.visible).is_false()
	assert_int(int(SoloController.mission_markers[0]["deploy_edge"])).is_equal(1)
	var spot: Vector3 = _main.terrain_overlay.get_objectives()[0]
	assert_float(spot.x / 0.0254).is_equal_approx(12.0, 0.3)
	assert_float(spot.z / 0.0254).is_equal_approx(21.0, 0.3)
	assert_bool(SoloController.point_in_deploy_zone(DeploymentCatalog.zone_shapes("marker_disc_12", 1), Vector2(12, 11) * 0.0254)) \
		.is_true()


func test_a_click_outside_the_bands_keeps_the_pick_open_and_escape_takes_the_ai_rule() -> void:
	var editor := _human_defender_opens_the_pick()
	await _runner.simulate_frames(2)
	_click_table_spot(editor, 0.0, 0.0)
	assert_bool(editor.vip_pick_active).is_true()
	editor._on_close_pressed()   # Esc / close
	assert_int(int(SoloController.mission_markers[0]["deploy_edge"])).is_equal(-1)   # P1's own edge
	assert_float((_main.terrain_overlay.get_objectives()[0] as Vector3).z / 0.0254).is_equal_approx(-21.0, 0.001)


## The Map Tool filters clicks. Exercise its accepted-spot signal directly to pin the y == 0 tie too.
func test_vip_pick_or_cancel_installs_one_owned_disc(defender: int, picked: Variant, expected: Vector2, edge: int,
		test_parameters := [[1, null, Vector2(0, -21), -1], [2, null, Vector2(0, 21), 1],
			[2, Vector2(3, -19), Vector2(3, -19), -1], [1, Vector2(-4, 20), Vector2(-4, 20), 1],
			[2, Vector2(1, 0), Vector2(1, 0), -1]]) -> void:
	var editor := _human_defender_opens_the_pick(defender)
	await _runner.simulate_frames(2)
	assert_bool(editor.vip_pick_active).is_true()
	if picked == null:
		editor._on_close_pressed()
	else:
		editor.vip_spot_chosen.emit(picked)
	var spot: Vector3 = _main.terrain_overlay.get_objectives()[0]
	assert_vector(spot).is_equal_approx(Vector3(expected.x, 0, expected.y) * 0.0254, Vector3.ONE * 0.0001)
	assert_int(_main.terrain_overlay.get_objective_owner(0)).is_equal(defender)
	assert_int(SoloController.mission_markers[0].deploy_edge).is_equal(edge)
	var disc: Dictionary = DeploymentCatalog.get_style("marker_disc_12").zones[str(defender)][0].disc
	assert_array(disc.c).is_equal([expected.x, expected.y])
	assert_float(disc.r_in).is_equal(12.0)


class VipSetupProbe extends NmlCore:
	@warning_ignore("native_method_override")
	func vip_setup(_defender, _start, _edge, _picked, _board) -> Dictionary:
		return {"pos": Vector2(6, -20), "deploy_edge": -1, "owner": 2, "radius_in": 9.0}


func test_the_table_applies_the_cores_marker_owner_edge_and_radius() -> void:
	var editor := _human_defender_opens_the_pick()
	await _runner.simulate_frames(2)
	var real := AiEv.core
	AiEv.core = VipSetupProbe.new()
	editor.vip_spot_chosen.emit(Vector2(4, 20))
	AiEv.core = real
	assert_int(_main.terrain_overlay.get_objective_owner(0)).is_equal(2)
	assert_int(SoloController.mission_markers[0].deploy_edge).is_equal(-1)
	var disc: Dictionary = DeploymentCatalog.get_style("marker_disc_12").zones["2"][0].disc
	assert_array(disc.c).is_equal([6.0, -20.0])
	assert_float(disc.r_in).is_equal(9.0)


func test_a_short_edge_pick_records_the_original_side(side: int, test_parameters := [[-1], [1]]) -> void:
	var editor := _human_defender_opens_the_pick()
	await _runner.simulate_frames(2)
	_click_table_spot(editor, side * 33.0, 0.0)
	assert_bool(editor.visible).is_false()
	assert_int(SoloController.mission_markers[0].deploy_edge).is_equal(2 * side)
	assert_int(_main.terrain_overlay.get_objective_owner(0)).is_equal(1)


func test_vip_zone_choice_waits_for_the_marker_picker(close: bool, test_parameters := [[false], [true]]) -> void:
	var panel := preload("res://test/support/roll_off_facade.gd").new(_main)
	panel.arm_mission("vip_escort")
	await panel.press_start_deployment()
	panel.set_solo_fsm({"phase": "rolloff", "seed": 0})   # 6 to 2
	SoloHarness.instant(_main)
	panel.press_strip()
	SoloHarness.instant(_main, false)
	assert_str(panel.strip_button().text).is_equal("Attack")
	var defend := panel.strip_button().get_parent().get_child(1) as Button
	assert_str(defend.text).is_equal("Defend")
	defend.pressed.emit()
	await _runner.simulate_frames(2)
	var editor: Control = _main.map_layout_editor
	assert_bool(editor.vip_pick_active).is_true()
	assert_bool(panel.strip_button().is_visible_in_tree()).is_false()
	if close:
		editor._on_close_pressed()
	else:
		_click_table_spot(editor, 12.0, 21.0)
	assert_bool(editor.visible).is_false()
	assert_int(_main.terrain_overlay.get_objectives().size()).is_equal(1)
	assert_bool(panel.strip_button().is_visible_in_tree()).is_true()
	assert_str(panel.strip_button().text).is_equal("Keep my zone")
	assert_str(panel.strip_text()).contains("6:2")
