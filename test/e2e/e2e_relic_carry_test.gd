extends GdUnitTestSuite
## E2E — NML-1010 wave C step C2: the live-table carry step (Relic Hunt / Capture & Hold).
## Pins over the real scenes/main.tscn: a marker just seized is picked up onto the nearest
## eligible unit and the overlay hides its token; a carrier that goes Shaken or is destroyed
## drops it and the overlay shows the token again.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])   # plan 2.2: no implicit NACHTMAHR — this table designates player 2 explicitly
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	_main.terrain_overlay.update_objectives([Vector3.ZERO])
	SoloController.mission_markers = [{"carry": true, "carried_by": ""}]


func after_test() -> void:
	CoreActivation.reset_all(_main)
	SoloController.mission_reset("end", {})
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _log_text() -> String:
	var lines: PackedStringArray = []
	for entry in _main.battle_log.entries():
		lines.append(str((entry as Dictionary).get("text", "")))
	return "\n".join(lines)


## The first RNG seed whose single d6 fails `target` — a plain morale FAIL (never ROUT: this test
## always calls _solo_morale_test with melee=false, which cannot Rout by the rule's own text).
func _seed_for_morale_fail(target: int) -> int:
	var rng := RandomNumberGenerator.new()
	for candidate in range(100):
		rng.seed = candidate
		if rng.randi_range(1, 6) < target:
			return candidate
	fail("no seed under 100 fails a %d+ morale test" % target)
	return -1


func test_pickup_hides_the_token_and_shaken_carrier_drops_it() -> void:
	var carrier := E2EBoot.make_unit(_main, 1, "Carrier", [Vector3.ZERO, Vector3(0.05, 0, 0)])
	_main.opr_army_manager.game_units[carrier.unit_id] = carrier
	RoundHarness.book_round_end(_main)
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).is_equal(carrier.unit_id)
	assert_bool(_main.terrain_overlay.objective_meshes[0].visible).is_false()
	assert_str(_log_text()).contains("Relic picked up by Carrier")

	_main.seed_tray_rng(_seed_for_morale_fail(carrier.get_quality()))
	await MoraleHarness.morale_test(_main, carrier, "Carrier")
	assert_bool(carrier.is_shaken).is_true()
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).is_equal("")
	assert_bool(_main.terrain_overlay.objective_meshes[0].visible).is_true()
	assert_str(_log_text()).contains("Relic dropped by Carrier (shaken)")


## A destroyed carrier drops the marker too (the OTHER drop hook, main.gd's battle-log-dead branch).
func test_destroyed_carrier_drops_it() -> void:
	var carrier := E2EBoot.make_unit(_main, 1, "Carrier", [Vector3.ZERO])
	_main.opr_army_manager.game_units[carrier.unit_id] = carrier
	RoundHarness.book_round_end(_main)
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).is_equal(carrier.unit_id)

	(carrier.models[0] as ModelInstance).is_alive = false
	_main._on_battle_log_dead(carrier.models[0].node, true)
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).is_equal("")
	assert_bool(_main.terrain_overlay.objective_meshes[0].visible).is_true()
	assert_str(_log_text()).contains("Relic dropped by Carrier (destroyed)")


## No pickup while the marker is contested (owners[i] stays 0) — the seizing rule decides first.
func test_no_pickup_while_contested() -> void:
	var p1 := E2EBoot.make_unit(_main, 1, "P1", [Vector3.ZERO])
	var p2 := E2EBoot.make_unit(_main, 2, "P2", [Vector3(0.05, 0, 0)])
	_main.opr_army_manager.game_units[p1.unit_id] = p1
	_main.opr_army_manager.game_units[p2.unit_id] = p2
	RoundHarness.book_round_end(_main)
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).is_equal("")
	assert_bool(_main.terrain_overlay.objective_meshes[0].visible).is_true()


## A host unit carrying a mission relic that becomes Shaken through a core activation
## (GF/AoF v3.6.0 p. 23 Relic Hunt: "If the unit is Shaken or destroyed at any point,
## the marker is dropped within 1\"") MUST drop its carried item when `CoreActivation.land_delta`
## lands Shaken on the host.
func test_core_activation_shaken_host_drops_carried_relic() -> void:
	SoloHarness.auto_saves(_main)
	var side := {"quality": 6, "defense": 6, "tough": 1, "z_step_in": 0.5, "game_system": "gf",
		"faction_folder": "robot_legions", "rules": []}
	var carrier := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Carrier", "models": 2, "x_in": 0.0}, true), {})
	var shooter := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Shooter", "models": 1, "x_in": 12.0,
		"quality": 2, "defense": 4}, true), {"name": "Rifle", "range_in": 24, "attacks": 3, "count": 1, "rules": ["AP(4)"]})
	RoundHarness.book_round_end(_main)
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).is_equal(carrier.unit_id)
	assert_bool(_main.terrain_overlay.objective_meshes[0].visible).is_false()

	_main.seed_tray_rng(7)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": carrier.unit_id}]
	var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), shooter, t, true)
	assert_str(str(r["step"])).override_failure_message("core answer: %s" % r).is_equal("done")
	assert_int(carrier.get_alive_count()).override_failure_message("carrier must survive and shake, not wipe").is_greater(0)
	assert_bool(carrier.is_shaken).override_failure_message("core activation must shake Carrier").is_true()
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).override_failure_message("host must drop relic on Shaken").is_equal("")
	assert_bool(_main.terrain_overlay.objective_meshes[0].visible).override_failure_message("dropped relic must re-show").is_true()
	assert_str(_log_text()).contains("Relic dropped by Carrier (shaken)")


## Clearing Shaken via `CoreActivation.land_delta` (recovery) must NOT drop a carried marker.
func test_core_land_delta_shaken_recovery_does_not_drop_carried_relic() -> void:
	var carrier := E2EBoot.make_unit(_main, 1, "Carrier", [Vector3.ZERO, Vector3(0.05, 0, 0)])
	_main.opr_army_manager.game_units[carrier.unit_id] = carrier
	RoundHarness.book_round_end(_main)
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).is_equal(carrier.unit_id)
	carrier.is_shaken = true

	var row := {"unit": carrier.unit_id, "unknown": false, "alive": 2, "shaken": false, "moved": false, "removed": []}
	CoreActivation.land_delta(_main, [row], [], {})
	assert_bool(carrier.is_shaken).is_false()
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).is_equal(carrier.unit_id)
	assert_bool(_main.terrain_overlay.objective_meshes[0].visible).is_false()
	assert_bool(_log_text().contains("Relic dropped by Carrier")).is_false()


## A Shaken host with an attached hero drops the host's relic once and mirrors Shaken onto the hero.
func test_core_land_delta_shaken_host_with_joined_hero_drops_once() -> void:
	var host := E2EBoot.make_unit(_main, 1, "Host", [Vector3.ZERO, Vector3(0.05, 0, 0)])
	var hero := E2EBoot.make_unit(_main, 1, "Hero", [Vector3(0.0, 0, 0.05)])
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	_main.opr_army_manager.game_units[host.unit_id] = host
	_main.opr_army_manager.game_units[hero.unit_id] = hero
	RoundHarness.book_round_end(_main)
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).is_equal(host.unit_id)

	var delta := [
		{"unit": host.unit_id, "unknown": false, "alive": 2, "shaken": true, "moved": false, "removed": []},
		{"unit": hero.unit_id, "unknown": false, "alive": 1, "shaken": true, "moved": false, "removed": []},
	]
	CoreActivation.land_delta(_main, delta, [], {})
	assert_bool(host.is_shaken).is_true()
	assert_bool(hero.is_shaken).is_true()
	assert_str(String(SoloController.mission_markers[0]["carried_by"])).is_equal("")
	assert_bool(_main.terrain_overlay.objective_meshes[0].visible).is_true()
	assert_int(_log_text().count("Relic dropped by")).is_equal(1)
