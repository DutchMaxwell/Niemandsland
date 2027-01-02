extends GdUnitTestSuite
## Smash & Grab (GF Advanced v3.6.0 p.26 / AoF v3.5.1 p.26: the defender sets up D3+2 objective
## markers in total, then secretly marks one as a trap and one as a relic):
## an AI defender drops hand-placed markers and places the seeded D3+2 core layout; a human defender
## is held to the rolled D3+2 count before secrets and deployment continue, with trap and relic on
## two different markers.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int
var _roll: RollOffFacade


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_epoch_before = AiActRecorder.rules_epoch
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main)   # no pick UI: the AI rule hides trap and relic
	_roll = RollOffFacade.new(_main)
	_main._solo_mission_id = "smash_and_grab"
	_main._solo_apply_mission_if_chosen()
	_main.terrain_overlay.update_objectives([Vector3(5 * 0.0254, 0, 5 * 0.0254), Vector3(-5 * 0.0254, 0, 7 * 0.0254)])


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	SoloController.mission_reset("end", {})
	MissionCatalog.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_roll = null
	_main = null
	_runner = null


func _log_text() -> String:
	var lines: PackedStringArray = []
	for e in _main.battle_log.entries():
		lines.append(str((e as Dictionary).get("text", "")))
	return "\n".join(lines)


func _world_in(x_in: float, z_in: float) -> Vector3:
	return Vector3(x_in * 0.0254, 0.0, z_in * 0.0254)


func _click_table_spot(editor: Control, x_in: float, z_in: float) -> void:
	var inch: Vector2 = editor._relic_world_to_inch(_world_in(x_in, z_in))
	var canvas_pos: Vector2 = editor.grid_container.get_global_transform() * editor._inch_to_screen_pos(inch)
	E2EBoot.motion_canvas(get_viewport(), canvas_pos)
	E2EBoot.click_canvas(get_viewport(), canvas_pos, true)
	E2EBoot.click_canvas(get_viewport(), canvas_pos, false)


func _click_marker(editor: Control, index: int) -> void:
	var spot: Vector2 = editor.objective_inches(editor.mission_objectives[index], true)
	var canvas_pos: Vector2 = editor.grid_container.get_global_transform() * editor._inch_to_screen_pos(spot)
	E2EBoot.motion_canvas(get_viewport(), canvas_pos)
	E2EBoot.click_canvas(get_viewport(), canvas_pos, true)
	E2EBoot.click_canvas(get_viewport(), canvas_pos, false)


func _prompt_banner(editor: Control) -> Control:
	return editor.find_child("DefenderMarkerPrompt", true, false) as Control


func _prompt_button(editor: Control, node_name: String) -> Button:
	return editor.find_child(node_name, true, false) as Button


func _defender_target(editor: Control) -> int:
	var v: Variant = editor.get("defender_marker_target")
	return int(v) if v is int else 0


func _secret_kinds() -> Array:
	return SoloController.mission_markers.map(func(m: Variant) -> String: return str((m as Dictionary).get("secret", "")))


func test_the_catalog_names_the_defender_as_the_placer() -> void:
	assert_str(str(MissionCatalog.get_mission("smash_and_grab")["markers"]["placer"])).is_equal("defender")


func test_an_ai_defender_replaces_the_attackers_hand_placed_markers() -> void:
	_main._solo_roles_set(1, "attacker")   # the human attacks, NACHTMAHR defends
	var spots: Array = _main.terrain_overlay.get_objectives()
	assert_int(spots.size()).is_between(3, 5)   # D3+2
	for s in spots:
		assert_bool(is_equal_approx((s as Vector3).x, 5 * 0.0254) and is_equal_approx((s as Vector3).z, 5 * 0.0254)).is_false()
	assert_int(SoloController.mission_markers.size()).is_equal(spots.size())   # trap + relic hidden among them
	assert_str(_log_text()).contains("places the")
	assert_str(_log_text()).contains("the 2 you placed were removed")


func test_a_human_defender_keeps_hand_placed_markers_matching_the_rolled_count() -> void:
	# Seed 2 rolls D3+2 = 4; four hand-placed markers satisfy the roll and are kept as placed.
	_roll.set_solo_fsm({"phase": "side", "seed": 2, "objectives": []})
	_main.terrain_overlay.update_objectives([
		_world_in(5.0, 5.0), _world_in(-5.0, 7.0), _world_in(18.0, -4.0), _world_in(-18.0, -6.0),
	])
	_main._solo_roles_set(2, "attacker")   # NACHTMAHR attacks, the human defends
	var spots: Array = _main.terrain_overlay.get_objectives()
	assert_int(spots.size()).is_equal(4)
	assert_float((spots[0] as Vector3).x).is_equal_approx(5 * 0.0254, 0.0001)
	var kinds := _secret_kinds()
	assert_int(kinds.count("relic")).is_equal(1)
	assert_int(kinds.count("trap")).is_equal(1)
	assert_str(_log_text()).contains("D3+2 rolled 4")
	assert_str(_log_text()).not_contains("you placed were removed")


func test_a_human_defender_with_one_marker_is_held_to_d3_plus_2_then_picks_two_secrets() -> void:
	# Seed 1 rolls D3+2 = 3; a single hand-placed marker cannot host both trap and relic.
	SoloHarness.instant(_main, false)
	_roll.set_solo_fsm({"phase": "side", "seed": 1, "objectives": []})
	_main.terrain_overlay.update_objectives([_world_in(-12.0, 0.0)])
	_roll.choose_solo_role("defender", 6, 2)
	await _runner.simulate_frames(2)

	var editor: Control = _main.map_layout_editor
	var banner := _prompt_banner(editor)
	var confirm := _prompt_button(editor, "DefenderMarkerConfirmButton")
	assert_bool(editor.visible).is_true()
	assert_int(_defender_target(editor)).is_equal(3)
	assert_bool(editor.objectives_editing).is_true()
	assert_bool(editor.marker_pick_active).is_false()
	assert_object(banner).is_not_null()
	assert_object(confirm).is_not_null()
	if banner == null or confirm == null:
		return
	assert_bool(banner.visible).is_true()
	assert_bool(confirm.disabled).is_true()
	# Deployment must wait: the zone prompt is not shown yet.
	assert_bool(_roll.strip_button() != null and _roll.strip_button().is_visible_in_tree()).is_false()
	assert_str(_log_text()).contains("D3+2 rolled 3")

	# Trying to close with only 1 marker is refused.
	editor._on_close_pressed()
	await _runner.simulate_frames(2)
	assert_bool(editor.visible).is_true()
	assert_int(_defender_target(editor)).is_equal(3)
	assert_int(_main.terrain_overlay.get_objectives().size()).is_equal(1)

	# Adding a second marker (2 of 3) still holds the defender.
	_click_table_spot(editor, 0.0, 0.0)
	await _runner.simulate_frames(2)
	assert_int(_main.terrain_overlay.get_objectives().size()).is_equal(2)
	assert_bool(confirm.disabled).is_true()
	editor._on_close_pressed()
	await _runner.simulate_frames(2)
	assert_bool(editor.visible).is_true()

	# Adding the third marker (3 of 3) unlocks confirmation; continuing opens the secret picker.
	_click_table_spot(editor, 12.0, 0.0)
	await _runner.simulate_frames(2)
	assert_int(_main.terrain_overlay.get_objectives().size()).is_equal(3)
	assert_bool(confirm.disabled).is_false()
	confirm.pressed.emit()
	await _runner.simulate_frames(2)

	assert_bool(editor.visible).is_true()
	assert_int(_defender_target(editor)).is_equal(0)
	assert_bool(editor.marker_pick_active).is_true()
	assert_int(_roll.solo_fsm().objectives.size()).is_equal(3)
	assert_float((_main.terrain_overlay.get_objectives()[0] as Vector3).x).is_equal_approx(-12.0 * 0.0254, 0.01)

	# Pick RELIC on marker 0; clicking marker 0 again for TRAP is refused; marker 2 takes TRAP.
	_click_marker(editor, 0)
	_click_marker(editor, 0)
	assert_bool(editor.marker_pick_active).is_true()
	_click_marker(editor, 2)
	await _runner.simulate_frames(2)

	assert_bool(editor.visible).is_false()
	assert_int(SoloController.mission_markers.size()).is_equal(3)
	assert_str(str(SoloController.mission_markers[0]["secret"])).is_equal("relic")
	assert_bool(bool(SoloController.mission_markers[0]["carry"])).is_true()
	assert_str(str(SoloController.mission_markers[2]["secret"])).is_equal("trap")
	assert_str(str(SoloController.mission_markers[1]["secret"])).is_equal("")
	# Deployment now continues with the zone choice.
	assert_bool(_roll.strip_button().is_visible_in_tree()).is_true()
	assert_str(_roll.strip_button().text).is_equal("Keep my zone")


func test_a_human_defender_with_two_markers_is_held_to_d3_plus_2_and_can_auto_place() -> void:
	# Seed 0 rolls D3+2 = 5; two hand-placed markers are not accepted as-is.
	SoloHarness.instant(_main, false)
	_roll.set_solo_fsm({"phase": "side", "seed": 0, "objectives": []})
	_roll.choose_solo_role("defender", 6, 2)
	await _runner.simulate_frames(2)

	var editor: Control = _main.map_layout_editor
	var auto_btn := _prompt_button(editor, "DefenderMarkerAutoButton")
	var prompt_lbl := editor.find_child("DefenderMarkerPromptText", true, false) as Label
	assert_bool(editor.visible).is_true()
	assert_int(_defender_target(editor)).is_equal(5)
	assert_object(auto_btn).is_not_null()
	assert_object(prompt_lbl).is_not_null()
	if auto_btn == null or prompt_lbl == null:
		return
	assert_str(prompt_lbl.text).contains("5").contains("3 more")

	auto_btn.pressed.emit()
	await _runner.simulate_frames(2)

	assert_int(_main.terrain_overlay.get_objectives().size()).is_equal(5)
	assert_int(_roll.solo_fsm().objectives.size()).is_equal(5)
	assert_int(_defender_target(editor)).is_equal(0)
	assert_bool(editor.marker_pick_active).is_true()
	_click_marker(editor, 0)
	_click_marker(editor, 4)
	await _runner.simulate_frames(2)
	assert_bool(editor.visible).is_false()
	assert_int(_secret_kinds().count("relic")).is_equal(1)
	assert_int(_secret_kinds().count("trap")).is_equal(1)
	assert_str(_roll.strip_button().text).is_equal("Keep my zone")


func test_a_human_defender_with_too_many_markers_must_remove_extras() -> void:
	# Seed 1 rolls D3+2 = 3; five hand-placed markers must be trimmed down to 3.
	SoloHarness.instant(_main, false)
	_roll.set_solo_fsm({"phase": "side", "seed": 1, "objectives": []})
	_main.terrain_overlay.update_objectives([
		_world_in(-20.0, -6.0), _world_in(-8.0, 4.0), _world_in(4.0, -4.0),
		_world_in(16.0, 6.0), _world_in(24.0, -6.0),
	])
	_roll.choose_solo_role("defender", 6, 2)
	await _runner.simulate_frames(2)

	var editor: Control = _main.map_layout_editor
	var confirm := _prompt_button(editor, "DefenderMarkerConfirmButton")
	var prompt_lbl := editor.find_child("DefenderMarkerPromptText", true, false) as Label
	assert_int(_defender_target(editor)).is_equal(3)
	assert_object(confirm).is_not_null()
	assert_object(prompt_lbl).is_not_null()
	if confirm == null or prompt_lbl == null:
		return
	assert_bool(confirm.disabled).is_true()
	assert_str(prompt_lbl.text).contains("remove 2")

	# Removing two existing markers unlocks confirmation.
	_click_marker(editor, 4)
	_click_marker(editor, 3)
	await _runner.simulate_frames(2)
	assert_int(_main.terrain_overlay.get_objectives().size()).is_equal(3)
	assert_bool(confirm.disabled).is_false()
	editor._on_close_pressed()
	await _runner.simulate_frames(2)
	assert_bool(editor.marker_pick_active).is_true()
	_click_marker(editor, 0)
	_click_marker(editor, 1)
	await _runner.simulate_frames(2)
	assert_bool(editor.visible).is_false()
	assert_int(SoloController.mission_markers.size()).is_equal(3)
	assert_int(_secret_kinds().count("relic")).is_equal(1)
	assert_int(_secret_kinds().count("trap")).is_equal(1)


func test_batch_mode_never_accepts_one_or_two_hand_placed_markers() -> void:
	# Even without interactive UI, 1 or 2 hand-placed markers are never accepted for Smash & Grab.
	_roll.set_solo_fsm({"phase": "side", "seed": 1, "objectives": []})
	_main.terrain_overlay.update_objectives([_world_in(0.0, 0.0)])
	_roll.set_solo_roles(2, "attacker")
	assert_int(_main.terrain_overlay.get_objectives().size()).is_equal(3)
	assert_int(SoloController.mission_markers.size()).is_equal(3)
	assert_int(_secret_kinds().count("relic")).is_equal(1)
	assert_int(_secret_kinds().count("trap")).is_equal(1)

	_roll.set_solo_fsm({"phase": "side", "seed": 0, "objectives": []})
	_main.terrain_overlay.update_objectives([_world_in(-6.0, 0.0), _world_in(6.0, 0.0)])
	_roll.set_solo_roles(2, "attacker")
	assert_int(_main.terrain_overlay.get_objectives().size()).is_equal(5)
	assert_int(SoloController.mission_markers.size()).is_equal(5)
	assert_int(_secret_kinds().count("relic")).is_equal(1)
	assert_int(_secret_kinds().count("trap")).is_equal(1)


## A visible zone question that ignores clicks reads as broken: on an untouched table the human defender gets the
## rules core's seeded markers and the relic / trap picker, and the zone question stays hidden until the picker closes;
## then it shows and answers.
func test_the_zone_question_waits_until_the_secrets_are_hidden() -> void:
	SoloHarness.instant(_main, false)
	_main.terrain_overlay.update_objectives([])   # untouched: no hand-placed marker
	_roll.set_solo_fsm({"phase": "side", "seed": 1, "objectives": [], "w": 72.0 * 0.0254, "d": 48.0 * 0.0254})
	_roll.choose_solo_role("defender", 6, 2)
	await _runner.simulate_frames(2)
	var editor: Control = _main.map_layout_editor
	assert_bool(editor.visible and editor.marker_pick_active) \
		.override_failure_message("the seeded markers go straight to the relic / trap picker").is_true()
	assert_int(_main.terrain_overlay.get_objectives().size()).is_greater_equal(3)
	var strip := _roll.strip_button()
	assert_bool(strip != null and strip.is_visible_in_tree()) \
		.override_failure_message("the zone question must not show while the picker is open").is_false()
	_click_marker(editor, 0)
	_click_marker(editor, 1)
	await _runner.simulate_frames(4)
	assert_bool(editor.visible).is_false()
	assert_int(_secret_kinds().count("relic")).is_equal(1)
	assert_bool(_roll.strip_button().is_visible_in_tree()).override_failure_message("the zone question follows").is_true()
	assert_str(_roll.strip_button().text).is_equal("Keep my zone")
	_roll.press_strip()
	await _runner.simulate_frames(4)
	assert_str(_roll.solo_phase()).override_failure_message("the zone answer is taken").is_not_equal("side")


func test_ai_roll_off_win_waits_for_human_defender_markers_and_secrets() -> void:
	# Seed 3: D3+2 rolls 3; roll-off is 4 vs 5 so NACHTMAHR wins and picks Attacker (human defends).
	SoloHarness.instant(_main, false)
	await _roll.press_start_deployment()
	_roll.set_solo_fsm({"phase": "rolloff", "seed": 3, "objectives": [], "w": 72.0 * 0.0254, "d": 48.0 * 0.0254,
		"human_turn": false, "human_out": false, "human_placed": {}, "outcome": []})
	_roll.press_strip()
	await _runner.simulate_frames(40, 50)

	var editor: Control = _main.map_layout_editor
	assert_str(_roll.solo_phase()).is_equal("side")
	assert_bool(editor.visible).is_true()
	assert_int(_defender_target(editor)).is_equal(3)
	var confirm := _prompt_button(editor, "DefenderMarkerConfirmButton")
	assert_object(confirm).is_not_null()
	if confirm == null:
		return

	_click_table_spot(editor, 16.0, -4.0)
	await _runner.simulate_frames(2)
	confirm.pressed.emit()
	await _runner.simulate_frames(2)
	assert_str(_roll.solo_phase()).is_equal("side")
	assert_bool(editor.marker_pick_active).is_true()

	_click_marker(editor, 0)
	_click_marker(editor, 2)
	await _runner.simulate_frames(4)
	assert_bool(editor.visible).is_false()
	assert_int(SoloController.mission_markers.size()).is_equal(3)
	assert_int(_secret_kinds().count("relic")).is_equal(1)
	assert_int(_secret_kinds().count("trap")).is_equal(1)
	assert_str(_roll.solo_phase()).is_not_equal("side")


class MarkerPlanProbe extends NmlCore:
	var plan_calls: Array = []

	@warning_ignore("native_method_override")
	func defender_marker_plan(seed_val: int, count_spec: Variant, placed: int, secret: bool) -> Dictionary:
		plan_calls.append([seed_val, count_spec, placed, secret])
		var req := int(count_spec) if count_spec is int else 4
		var delta := req - placed
		var status := "ready" if delta == 0 else ("short" if delta > 0 else "excess")
		return {"required": req, "placed": placed, "delta": delta, "status": status}


func test_defender_marker_setup_asks_the_rules_core() -> void:
	SoloHarness.instant(_main, false)
	_roll.set_solo_fsm({"phase": "side", "seed": 1, "objectives": []})
	var probe := MarkerPlanProbe.new()
	var real := AiEv.core
	AiEv.core = probe
	_roll.set_solo_roles(2, "attacker")
	await _runner.simulate_frames(2)
	var editor: Control = _main.map_layout_editor
	var target := _defender_target(editor)
	AiEv.core = real
	assert_int(probe.plan_calls.size()).is_greater_equal(2)
	if not probe.plan_calls.is_empty():
		assert_array(probe.plan_calls[0]).is_equal([1, "d3+2", 2, true])
	if probe.plan_calls.size() >= 2:
		assert_array(probe.plan_calls[1]).is_equal([0, 4, 2, true])
	assert_int(target).is_equal(4)


func _solo_setup_lines(needle: String) -> Array:
	return _main.battle_log.entries().map(
		func(e: Dictionary) -> String: return str(e.get("text", ""))
	).filter(func(t: String) -> bool: return t.contains(needle))


func test_an_ai_defender_places_all_markers_by_the_solo_procedure_from_epoch_191() -> void:
	AiActRecorder.rules_epoch = 191
	_roll.set_solo_fsm({"phase": "side", "seed": 42, "objectives": []})
	_roll.set_solo_roles(1, "attacker")   # human attacks, AI slot 2 defends
	var spots: Array = _main.terrain_overlay.get_objectives()
	assert_int(spots.size()).is_between(3, 5)
	assert_int(_solo_setup_lines("Solo & Co-op: Objectives Set Up: player 2").size()) \
		.override_failure_message("AI defender must log one Solo & Co-op line per marker").is_equal(spots.size())
	assert_int(SoloController.mission_markers.size()).is_equal(spots.size())
	assert_int(_secret_kinds().count("relic")).is_equal(1)
	assert_int(_secret_kinds().count("trap")).is_equal(1)


func test_below_epoch_191_an_ai_defender_keeps_the_seeded_draw() -> void:
	AiActRecorder.rules_epoch = 190
	_roll.set_solo_fsm({"phase": "side", "seed": 42, "objectives": []})
	_roll.set_solo_roles(1, "attacker")
	assert_int(_main.terrain_overlay.get_objectives().size()).is_between(3, 5)
	assert_array(_solo_setup_lines("Solo & Co-op: Objectives Set Up")) \
		.override_failure_message("Smash & Grab must not run the Solo & Co-op procedure below 191").is_empty()


func test_at_epoch_191_a_human_defender_never_runs_the_solo_ai_procedure() -> void:
	AiActRecorder.rules_epoch = 191
	_roll.set_solo_fsm({"phase": "side", "seed": 42, "objectives": []})
	_main.terrain_overlay.update_objectives([])
	_roll.set_solo_roles(2, "attacker")   # AI attacks, human slot 1 defends
	var spots: Array = _main.terrain_overlay.get_objectives()
	assert_int(spots.size()).is_between(3, 5)
	assert_array(_solo_setup_lines("Solo & Co-op: Objectives Set Up")) \
		.override_failure_message("human defender must not run the AI Solo & Co-op procedure").is_empty()
	assert_int(_secret_kinds().count("relic")).is_equal(1)
	assert_int(_secret_kinds().count("trap")).is_equal(1)


## On a co-op table the computer defends from seat 3. The core knows two sides and no zone of a third: it counted the six
## cells from the edge of the partners. The same seed gives the spots of a table with the computer in seat 2, and its name.
func test_on_a_co_op_table_the_computer_counts_the_cells_from_its_own_edge() -> void:
	AiActRecorder.rules_epoch = 191
	var spots: Array = []
	for coop: bool in [false, true]:
		_main.solo_coop_table = coop
		SoloHarness.start(_main, [3 if coop else 2], 1)
		assert_bool(_main.is_coop_table()).is_equal(coop)
		_main.battle_log.clear()
		_roll.set_solo_fsm({"phase": "side", "seed": 42, "objectives": []})
		_roll.set_solo_roles(1, "attacker")
		spots.append(_main.terrain_overlay.get_objectives().duplicate())
		assert_int(_solo_setup_lines("Objectives Set Up: %s rolls" % ("NACHTMAHR" if coop else "player 2")).size()).is_equal(spots[-1].size())
	assert_array(spots[1]).is_equal(spots[0])
