extends GdUnitTestSuite
## E2E — Co-op marker-owner readers on the REAL main.tscn: objective owners are stored by side
## (1 = human partners, 2 = computer) in both seat orders (computer on seat 1 and on seat 3).
## Covers end-of-game summary (markers + mission VP), nearest uncontrolled objective, round plan
## (`ai_owned` / `enemy_owned`), and mobile VIP marker walk/click/setup.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_marker_readers_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	SoloController.mission_reset("end", {})
	SoloController.mission_roles = {}
	SoloController.mission_markers = []
	Facade.set_mission_id(_main, "")


func after_test() -> void:
	Facade.close_result_panel(_main)
	SoloController.mission_reset("end", {})
	SoloController.mission_roles = {}
	SoloController.mission_markers = []
	Facade.set_mission_id(_main, "")
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _setup_coop(ai_seat: int) -> int:
	var human_seat := 2 if ai_seat == 1 else 1
	_main.solo_coop_table = true
	SoloHarness.start(_main, [ai_seat], human_seat)
	return human_seat


func _unit(pid: int, unit_name: String, at: Vector3) -> GameUnit:
	var u: GameUnit = E2EBoot.make_unit(_main, pid, unit_name, [at])
	u.unit_properties.merge({
		"special_rules": [],
		"game_system": "gf",
		"faction_folder": "battle_brothers",
		"cost": 100,
	}, true)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _set_markers(positions: Array[Vector3], owners: Array[int]) -> void:
	_main.terrain_overlay.update_objectives(positions, owners)


## End of game (both seat orders: AI on seat 3 and AI on seat 1): computer holds two markers (side 2),
## partner holds one (side 1). Summary counts, verdict, and winner name match side ownership; same
## for progressive mission VP (`round_vp`).
func test_coop_game_summary_counts_and_verdict_by_side_in_both_seat_orders(timeout := 120000) -> void:
	for ai_seat: int in [3, 1]:
		SoloController.mission_reset("end", {})
		_setup_coop(ai_seat)
		_set_markers([Vector3(-0.3, 0, 0), Vector3(0.0, 0, 0), Vector3(0.3, 0, 0)], [2, 2, 1])
		var words := Facade.show_game_summary(_main)
		Facade.close_result_panel(_main)
		assert_str(words).override_failure_message(
			"AI seat %d: human side holds 1 marker in summary\n%s" % [ai_seat, words]).contains("You: 1")
		assert_str(words).override_failure_message(
			"AI seat %d: computer side holds 2 markers in summary\n%s" % [ai_seat, words]).contains("NACHTMAHR: 2")
		assert_str(words).override_failure_message(
			"AI seat %d: NACHTMAHR must win 2-1 in summary verdict\n%s" % [ai_seat, words]).contains("NACHTMAHR claims the field.")
		# Same with progressive mission VP: side 1 (people) has 3 VP, side 2 (computer) has 7 VP.
		SoloController.mission_reset("round_vp", {"per_round": 1})
		SoloController.mission_vp = [3, 7]
		var vp_words := Facade.show_game_summary(_main)
		Facade.close_result_panel(_main)
		assert_str(vp_words).override_failure_message(
			"AI seat %d: human side has 3 VP\n%s" % [ai_seat, vp_words]).contains("Mission VP (decides):\n  You: 3\n  NACHTMAHR: 7")
		assert_str(vp_words).override_failure_message(
			"AI seat %d: NACHTMAHR must win 7-3 VP\n%s" % [ai_seat, vp_words]).contains("NACHTMAHR claims the field.")
		# Flip: people win 6-2 VP -> human verdict names "You win".
		SoloController.mission_vp = [6, 2]
		var human_words := Facade.show_game_summary(_main)
		Facade.close_result_panel(_main)
		assert_str(human_words).override_failure_message(
			"AI seat %d: human side must win 6-2 VP\n%s" % [ai_seat, human_words]).contains("You win — NACHTMAHR yields.")


## Computer's next marker (both seat orders): a closer marker held by its own side (2) is skipped,
## and a farther marker held by the people's side (1) is chosen.
func test_coop_nearest_uncontrolled_objective_skips_own_side_and_takes_partner_side(timeout := 120000) -> void:
	for ai_seat: int in [3, 1]:
		var partner_seat := 3 if ai_seat == 1 else 2
		var human_seat := _setup_coop(ai_seat)
		var ai_unit := _unit(ai_seat, "AiRunner_%d" % ai_seat, Vector3(0.0, 0, 0.0))
		_unit(human_seat, "Host_%d" % ai_seat, Vector3(-0.8, 0, 0.0))
		_unit(partner_seat, "Partner_%d" % ai_seat, Vector3(-0.8, 0, 0.3))
		var own_marker := Vector3(0.15, 0, 0.0)       # closer (~6"), held by side 2 (computer)
		var enemy_marker := Vector3(0.35, 0, 0.0)     # farther (~14"), held by side 1 (people)
		_set_markers([own_marker, enemy_marker], [2, 1])
		var chosen: Vector3 = Facade.nearest_uncontrolled_objective(_main.solo_controller, Vector3.ZERO, ai_unit)
		assert_float(chosen.distance_to(enemy_marker)).override_failure_message(
			"AI seat %d: must skip own side-2 marker %s and pick partner side-1 marker %s, got %s" % [
				ai_seat, own_marker, enemy_marker, chosen]).is_less(0.01)


## Round plan (both seat orders): `ai_owned` is true for side-2 markers, `enemy_owned` is true for
## side-1 markers, and the runner is assigned to the partner-held marker rather than its own.
func test_coop_round_plan_marks_ai_owned_and_enemy_owned_by_side_in_both_seat_orders(timeout := 120000) -> void:
	for ai_seat: int in [3, 1]:
		var partner_seat := 3 if ai_seat == 1 else 2
		var human_seat := _setup_coop(ai_seat)
		_main.opr_army_manager.game_units.clear()
		var ai_unit := _unit(ai_seat, "PlanRunner_%d" % ai_seat, Vector3(0.0, 0, 0.0))
		_unit(human_seat, "PlanHost_%d" % ai_seat, Vector3(-0.8, 0, 0.0))
		_unit(partner_seat, "PlanPartner_%d" % ai_seat, Vector3(-0.8, 0, 0.3))
		var own_marker := Vector3(0.15, 0, 0.0)       # closer, side 2 (AI)
		var enemy_marker := Vector3(0.25, 0, 0.0)     # farther, side 1 (people)
		_set_markers([own_marker, enemy_marker], [2, 1])
		var tasks: Dictionary = Facade.plan_for_round(_main.solo_controller)
		var task: Dictionary = tasks.get(ai_unit.unit_id, {})
		assert_str(str(task.get("kind", ""))).override_failure_message(
			"AI seat %d: runner must seize the enemy-held marker" % ai_seat).is_equal("seize")
		assert_int(int(task.get("marker", -1))).override_failure_message(
			"AI seat %d: runner must skip own marker 0 and target partner marker 1" % ai_seat).is_equal(1)
		var markers: Array = Facade.plan_markers(_main.solo_controller)
		assert_int(markers.size()).override_failure_message(
			"AI seat %d: plan markers helper must report both markers" % ai_seat).is_equal(2)
		if markers.size() == 2:
			assert_bool(bool(markers[0].get("ai_owned", false))).override_failure_message(
				"AI seat %d: side-2 marker must be ai_owned" % ai_seat).is_true()
			assert_bool(bool(markers[0].get("enemy_owned", true))).override_failure_message(
				"AI seat %d: side-2 marker must not be enemy_owned" % ai_seat).is_false()
			assert_bool(bool(markers[1].get("ai_owned", true))).override_failure_message(
				"AI seat %d: side-1 marker must not be ai_owned" % ai_seat).is_false()
			assert_bool(bool(markers[1].get("enemy_owned", false))).override_failure_message(
				"AI seat %d: side-1 marker must be enemy_owned" % ai_seat).is_true()


## VIP mobile marker (both seat orders): when the people defend and the computer attacks, the VIP
## walks when side 1 (people) holds it and stands still when side 2 (computer) holds it; a partner
## defender seat gets the human click prompt with its own seat label; `_solo_vip_apply` stores side 2
## when AI defends on seat 3.
func test_coop_vip_marker_walks_for_people_side_and_stands_for_computer_side(timeout := 120000) -> void:
	for ai_seat: int in [3, 1]:
		var partner_seat := 2 if ai_seat == 3 else 3
		_setup_coop(ai_seat)
		SoloController.mission_roles = {"attacker": ai_seat, "defender": partner_seat}
		SoloController.mission_markers = [{"mobile": true, "destroyed": false, "deploy_edge": -1}]
		var start_pos := Vector3(0.0, 0.0, -0.40)
		# People's side (1) holds VIP -> must walk toward +z.
		_set_markers([start_pos], [1])
		Facade.mobile_marker_round_start(_main, true)
		var moved_pos: Vector3 = _main.terrain_overlay.get_objectives()[0]
		assert_float(moved_pos.z).override_failure_message(
			"AI seat %d: VIP held by people's side 1 must walk from z=%.2f, stayed at z=%.2f" % [
				ai_seat, start_pos.z, moved_pos.z]).is_greater(start_pos.z + 0.10)
		# Computer's side (2) holds VIP -> must NOT walk.
		_set_markers([start_pos], [2])
		Facade.mobile_marker_round_start(_main, true)
		var held_pos: Vector3 = _main.terrain_overlay.get_objectives()[0]
		assert_float(held_pos.distance_to(start_pos)).override_failure_message(
			"AI seat %d: VIP held by computer's side 2 must stand still, moved to %s" % [
				ai_seat, held_pos]).is_less(0.001)
		# Interactive human click: partner defender seat belongs to people's side and keeps its seat label.
		_set_markers([start_pos], [1])
		var active := Facade.mobile_marker_round_start(_main, false)
		assert_bool(active.is_empty()).override_failure_message(
			"AI seat %d: partner seat %d defending on people's side must open human click prompt" % [
				ai_seat, partner_seat]).is_false()
		assert_str(str(active.get("placer", ""))).override_failure_message(
			"AI seat %d: click prompt keeps defender's seat label P%d" % [ai_seat, partner_seat]).is_equal(
				"P%d" % partner_seat)
	# Setup writer: AI on seat 3 defending writes side 2, not raw seat 3, into overlay owners.
	_setup_coop(3)
	Facade.set_mission_id(_main, "vip_escort")
	SoloController.mission_roles = {"attacker": 1, "defender": 3}
	Facade.vip_apply(_main, {"pos": Vector2(0.0, -18.0), "deploy_edge": -1})
	assert_int(_main.terrain_overlay.get_objective_owner(0)).override_failure_message(
		"VIP setup with AI defender on seat 3 must store side 2, not seat 3").is_equal(2)


## No-marker survivor fallback (both seat orders): partner's seat holds many models and the computer
## holds more than both people together -> NACHTMAHR wins and the survivors text shows the two side sums.
func test_coop_survivor_fallback_sums_living_models_by_side_in_both_seat_orders(timeout := 120000) -> void:
	for ai_seat: int in [3, 1]:
		var partner_seat := 2 if ai_seat == 3 else 3
		var human_seat := _setup_coop(ai_seat)
		SoloController.mission_reset("end", {})
		_main.opr_army_manager.game_units.clear()
		_set_markers([], [])
		var u_h: GameUnit = E2EBoot.make_unit(_main, human_seat, "Host_%d" % ai_seat, [Vector3(-0.4, 0, 0.0)])
		var u_p: GameUnit = E2EBoot.make_unit(_main, partner_seat, "Partner_%d" % ai_seat, [
			Vector3(-0.4, 0, 0.2), Vector3(-0.3, 0, 0.2), Vector3(-0.2, 0, 0.2)])
		var u_a: GameUnit = E2EBoot.make_unit(_main, ai_seat, "Ai_%d" % ai_seat, [
			Vector3(0.4, 0, -0.2), Vector3(0.4, 0, -0.1), Vector3(0.4, 0, 0.0),
			Vector3(0.4, 0, 0.1), Vector3(0.4, 0, 0.2)])
		for u: GameUnit in [u_h, u_p, u_a]:
			_main.opr_army_manager.game_units[u.unit_id] = u
		var words := Facade.show_game_summary(_main)
		Facade.close_result_panel(_main)
		assert_str(words).override_failure_message(
			"AI seat %d: people's side must sum 1+3=4 surviving models\n%s" % [ai_seat, words]).contains("  You: 4\n")
		assert_str(words).override_failure_message(
			"AI seat %d: computer's side must sum 5 surviving models\n%s" % [ai_seat, words]).contains("  NACHTMAHR: 5")
		assert_str(words).override_failure_message(
			"AI seat %d: NACHTMAHR must win 5 to 4 surviving models\n%s" % [ai_seat, words]).contains("NACHTMAHR claims the field.")


## Sabotage in co-op (both seat orders: AI on seat 3 and AI on seat 1 with people on seats 2 and 3):
## deploy_side_setup writes sides (1/2) into mission_markers[].owned_by so both the summary text and
## NmlCore's winner agree; old co-op saves with owned_by == 3 normalize to side 2 on load.
func test_coop_sabotage_owned_by_and_summary_agree_with_core_in_both_seat_orders(timeout := 120000) -> void:
	for ai_seat: int in [3, 1]:
		var partner_seat := 2 if ai_seat == 3 else 3
		var human_seat := _setup_coop(ai_seat)
		_main.opr_army_manager.game_units.clear()
		_unit(human_seat, "SabHost_%d" % ai_seat, Vector3(-0.4, 0, 0.0))
		_unit(partner_seat, "SabPartner_%d" % ai_seat, Vector3(-0.4, 0, 0.3))
		_unit(ai_seat, "SabAi_%d" % ai_seat, Vector3(0.4, 0, 0.0))
		Facade.set_mission_id(_main, "sabotage")
		var spec: Dictionary = MissionCatalog.get_mission("sabotage")["markers"]
		SoloController.mission_reset("sabotage", {}, SoloController.marker_metadata(spec))
		_set_markers([Vector3(0.0, 0, -0.45), Vector3(0.0, 0, 0.45)], [0, 0])
		await Facade.deploy_begin_side(_main, "pos_z")
		assert_int(int(SoloController.mission_markers[0].get("owned_by", 0))).override_failure_message(
			"AI seat %d: first-edge (-z) sabotage marker must be owned_by side 1" % ai_seat).is_equal(1)
		assert_int(int(SoloController.mission_markers[1].get("owned_by", 0))).override_failure_message(
			"AI seat %d: second-edge (+z) sabotage marker must be owned_by side 2" % ai_seat).is_equal(2)
		# People's marker (index 0, side 1) is destroyed; computer's marker (index 1, side 2) stays intact.
		SoloController.mission_markers[0]["destroyed"] = true
		SoloController.mission_markers[1]["destroyed"] = false
		var core_winner: String = SoloController.winner_side(_main.solo_controller, [0, 0], 1, 1)
		assert_str(core_winner).override_failure_message(
			"AI seat %d: core sabotage_winner must name side 2 (p2), got %s" % [ai_seat, core_winner]).is_equal("p2")
		var words := Facade.show_game_summary(_main)
		Facade.close_result_panel(_main)
		assert_str(words).override_failure_message(
			"AI seat %d: summary must show You: destroyed\n%s" % [ai_seat, words]).contains("  You: destroyed\n")
		assert_str(words).override_failure_message(
			"AI seat %d: summary must show NACHTMAHR: intact (not unknown/destroyed)\n%s" % [ai_seat, words]).contains("  NACHTMAHR: intact")
		assert_str(words).override_failure_message(
			"AI seat %d: summary verdict must agree with core (NACHTMAHR wins)\n%s" % [ai_seat, words]).contains("NACHTMAHR claims the field.")
	# Old co-op save with raw seat 3 in owned_by normalizes 3 -> side 2 on load.
	SoloController.mission_state_from_dict({
		"id": "sabotage", "scoring": "sabotage",
		"markers": [{"owned_by": 1, "destructible": true, "destroyed": true},
			{"owned_by": 3, "destructible": true, "destroyed": false}],
	})
	assert_int(int(SoloController.mission_markers[1].get("owned_by", 0))).override_failure_message(
		"old co-op save owned_by=3 must normalize to side 2").is_equal(2)


## VIP setup in co-op: the second human player (partner defending on seat 2 or seat 3) is asked for
## the VIP's placement, and vip_start uses the defender's side (side 1 -> edge -1, side 2 -> edge +1).
func test_coop_vip_setup_asks_second_player_and_uses_side_edge_in_both_seat_orders(timeout := 120000) -> void:
	for ai_seat: int in [3, 1]:
		var partner_seat := 2 if ai_seat == 3 else 3
		_setup_coop(ai_seat)
		Facade.set_mission_id(_main, "vip_escort")
		SoloController.mission_roles = {"attacker": ai_seat, "defender": partner_seat}
		var pick := Facade.vip_setup(_main, false)
		assert_bool(pick.has("spot")).override_failure_message(
			"AI seat %d: partner seat %d defending must be asked for VIP placement" % [ai_seat, partner_seat]).is_true()
		if pick.has("spot"):
			Facade.vip_pick_finished(_main)
			assert_int(int(SoloController.mission_markers[0].get("deploy_edge", 0))).override_failure_message(
				"AI seat %d: people's side 1 VIP default edge must be -1" % ai_seat).is_equal(-1)
			assert_int(_main.terrain_overlay.get_objective_owner(0)).is_equal(1)
	# AI defending on seat 1 (side 2) must use the same side-2 VIP band orientation as AI defending on seat 3.
	_setup_coop(3)
	Facade.set_mission_id(_main, "vip_escort")
	SoloController.mission_roles = {"attacker": 1, "defender": 3}
	Facade.vip_setup(_main, true)
	var seat3_edge := int(SoloController.mission_markers[0].get("deploy_edge", 0))
	var seat3_pos: Vector3 = _main.terrain_overlay.get_objectives()[0]
	assert_int(_main.terrain_overlay.get_objective_owner(0)).is_equal(2)
	_setup_coop(1)
	Facade.set_mission_id(_main, "vip_escort")
	SoloController.mission_roles = {"attacker": 2, "defender": 1}
	Facade.vip_setup(_main, true)
	var seat1_pos: Vector3 = _main.terrain_overlay.get_objectives()[0]
	assert_int(int(SoloController.mission_markers[0].get("deploy_edge", 0))).override_failure_message(
		"AI defending on seat 1 (side 2) must match AI seat 3 VIP deploy_edge (%d)" % seat3_edge).is_equal(seat3_edge)
	assert_bool(seat1_pos.is_equal_approx(seat3_pos)).override_failure_message(
		"AI defending on seat 1 (side 2) must match AI seat 3 VIP spot %s, got %s" % [seat3_pos, seat1_pos]).is_true()
	assert_int(_main.terrain_overlay.get_objective_owner(0)).is_equal(2)


