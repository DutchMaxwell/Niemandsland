extends GdUnitTestSuite
## E2E — Co-op defender marker prompts: when the second human partner defends (seat 2 with AI on
## seat 3, or seat 3 with AI on seat 1), both Smash & Grab marker placement and secret relic/trap
## hiding ask the human side while keeping the defender's seat label in the battle log.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Facade := preload("res://test/support/coop_defender_prompts_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	if is_instance_valid(_main):
		Facade.close_map_editor(_main)
		CoreActivation.reset_all(_main)
	SoloController.mission_reset("end", {})
	SoloController.mission_roles = {}
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _setup_coop(ai_seat: int) -> void:
	var human_seat := 2 if ai_seat == 1 else 1
	_main.solo_coop_table = true
	SoloHarness.start(_main, [ai_seat], human_seat)


## Hiding the relic and trap: a defending partner seat opens the human pick prompt in both seat
## orders, while a defending computer seat assigns secret kinds without opening the prompt.
func test_coop_secret_markers_asks_partner_defender_in_both_seat_orders(timeout := 120000) -> void:
	var spots := [Vector3(-0.3, 0, 0.0), Vector3(0.0, 0, 0.0), Vector3(0.3, 0, 0.0)]
	for ai_seat: int in [3, 1]:
		var partner_seat := 2 if ai_seat == 3 else 3
		_setup_coop(ai_seat)
		Facade.set_mission(_main, "smash_and_grab")
		_main.terrain_overlay.update_objectives(spots, [0, 0, 0])
		SoloController.mission_markers = []
		SoloController.mission_roles = {"attacker": ai_seat, "defender": partner_seat}
		var pick := Facade.run_secret_markers_assign(_main, false)
		assert_bool(pick.has("relic") and pick.has("trap")).override_failure_message(
			"AI seat %d: partner seat %d defending must be asked to hide relic and trap" % [ai_seat, partner_seat]).is_true()
		Facade.close_map_editor(_main)

		# Control: computer defending does not open the human secret pick prompt.
		Facade.set_mission(_main, "smash_and_grab")
		_main.terrain_overlay.update_objectives(spots, [0, 0, 0])
		SoloController.mission_markers = []
		SoloController.mission_roles = {"attacker": partner_seat, "defender": ai_seat}
		var ai_pick := Facade.run_secret_markers_assign(_main, false)
		assert_bool(ai_pick.is_empty()).override_failure_message(
			"AI seat %d: computer defending must not open human secret pick" % ai_seat).is_true()


## Smash & Grab defender marker setup: a defending partner seat keeps matching hand-placed markers,
## gets the map-editor pick prompt on a mismatched hand-placed count, and places D3+2 markers on an
## empty table, naming the defender's seat in the log.
func test_coop_smash_and_grab_defender_markers_work_for_partner_in_both_seat_orders(timeout := 120000) -> void:
	for ai_seat: int in [3, 1]:
		var partner_seat := 2 if ai_seat == 3 else 3
		_setup_coop(ai_seat)
		SoloController.mission_roles = {"attacker": ai_seat, "defender": partner_seat}

		# 1. Empty table -> places D3+2 markers (instead of returning early with 0 markers).
		Facade.set_mission(_main, "smash_and_grab", 7)
		Facade.clear_log(_main)
		_main.terrain_overlay.update_objectives([], [])
		var empty_pick := Facade.run_defender_places_markers(_main, false)
		var placed: int = _main.terrain_overlay.get_objectives().size()
		var required: int = int(AiEv.core.defender_marker_plan(7, "d3+2", 0, true).get("required", 3))
		assert_bool(empty_pick.is_empty()).is_true()
		assert_int(placed).override_failure_message(
			"AI seat %d: partner seat %d defending on empty table must place D3+2 markers (%d), got %d" % [
				ai_seat, partner_seat, required, placed]).is_equal(required)
		assert_str(Facade.log_text(_main)).override_failure_message(
			"AI seat %d: log must name defender seat P%d" % [ai_seat, partner_seat]).contains("Defender (P%d)" % partner_seat)

		# 2. Mismatched hand-placed count (1 marker) -> opens marker pick prompt for partner defender.
		Facade.set_mission(_main, "smash_and_grab", 7)
		Facade.clear_log(_main)
		_main.terrain_overlay.update_objectives([Vector3(0.0, 0, 0.0)], [0])
		var mismatch_pick := Facade.run_defender_places_markers(_main, false)
		assert_int(int(mismatch_pick.get("defender", 0))).override_failure_message(
			"AI seat %d: partner seat %d defending with 1 marker must open defender marker pick" % [ai_seat, partner_seat]
		).is_equal(partner_seat)
		assert_int(int(mismatch_pick.get("required", 0))).is_equal(required)
		assert_str(Facade.log_text(_main)).contains("defender (P%d)" % partner_seat)
		Facade.close_map_editor(_main)

		# 3. Matching hand-placed count -> keeps hand-placed markers and logs defender seat.
		var hand_spots: Array = []
		var hand_owners: Array = []
		for i in range(required):
			hand_spots.append(Vector3(-0.3 + 0.15 * float(i), 0, 0.0))
			hand_owners.append(0)
		Facade.set_mission(_main, "smash_and_grab", 7)
		Facade.clear_log(_main)
		_main.terrain_overlay.update_objectives(hand_spots, hand_owners)
		var ready_pick := Facade.run_defender_places_markers(_main, false)
		assert_bool(ready_pick.is_empty()).is_true()
		assert_str(Facade.log_text(_main)).override_failure_message(
			"AI seat %d: matching hand-placed markers must log Defender (P%d) keeps" % [ai_seat, partner_seat]
		).contains("Defender (P%d) keeps %d hand-placed markers" % [partner_seat, required])

		# 4. Control: computer defending replaces 1 hand-placed marker with D3+2 without opening pick.
		SoloController.mission_roles = {"attacker": partner_seat, "defender": ai_seat}
		Facade.set_mission(_main, "smash_and_grab", 7)
		Facade.clear_log(_main)
		_main.terrain_overlay.update_objectives([Vector3(0.0, 0, 0.0)], [0])
		var ai_pick := Facade.run_defender_places_markers(_main, false)
		assert_bool(ai_pick.is_empty()).is_true()
		assert_int(_main.terrain_overlay.get_objectives().size()).is_between(3, 5)
		assert_str(Facade.log_text(_main)).contains("Defender (P%d) places" % ai_seat)
