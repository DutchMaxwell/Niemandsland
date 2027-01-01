extends GdUnitTestSuite
## E2E — #231: the Aircraft -12" range penalty (GF Advanced Rules v3.5.1) on the HUMAN pick path.
##
## The hover note already NAMED the shrink (e2e_negative_lines_test) — a label is not a rule. This
## suite drives the MECHANIC over the real scenes/main.tscn:
##   • the legality gate (_solo_validate_target) refuses an aircraft outside the SHRUNK reach;
##   • the human volley's per-weapon gate (the core's volley record — the profile list _run_human_shooting
##     and the split-fire ask both roll) drops the profiles the -12" puts out of reach, and scales the
##     surviving profile by the models that reach at the SHRUNK range;
##   • the counter-probe: a close aircraft is shot normally, and a ground unit at the same distance
##     is untouched by any of it (the refusal is the penalty, never the geometry).
##
## The AI path has measured this since the rule landed (main.gd's AI volley folds
## SoloController.effective_shoot_reach_in into its per-model sighting) — these cases exist so the
## human path can never drift away from it again.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

const IN2M := 0.0254
## Both fixture units sit on the default base (radius 0.016 m, half a 32 mm base), and every
## range gate measures base-EDGE to base-edge (B11), so a centre offset carries both radii on top.
const EDGE_SLACK_IN := 2.0 * 0.016 / IN2M

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)   # plan 2.2: no implicit NACHTMAHR — this table designates player 2 explicitly


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A player unit whose OPR source carries the given ranged weapons — the shape _solo_all_weapons and
## the core's volley capture reads. `weapons` entries: {name, range, attacks, count}.
func _armed(pid: int, unit_name: String, positions: Array, weapons: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	var i := 0
	for m in u.models:
		(m as ModelInstance).model_index = i
		i += 1
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for wd in weapons:
		var d := wd as Dictionary
		var w := OPRApiClient.OPRWeapon.new()
		w.name = str(d.get("name", "Gun"))
		w.range_value = int(d.get("range", 24))
		w.attacks = int(d.get("attacks", 2))
		w.count = int(d.get("count", 1))
		ws.append(w)
	var src := OPRApiClient.OPRUnit.new()
	src.weapons = ws
	u.source_type = "opr"
	u.source_data = src
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## X offset (metres) that puts a single-model unit at `gap_in` base-edge-to-base-edge from origin.
func _x_for_gap(gap_in: float) -> float:
	return (gap_in + EDGE_SLACK_IN) * IN2M


## A human volley against `target` as the core records it (`NmlCore.volley_shots` through
## `CoreActivation.volley_record`) on a fresh capture of the board: every weapon it keeps, with its attacks.
func _volley_record(attacker: GameUnit, target: GameUnit) -> Array:
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var core: Object = _main.solo_controller._core_node_ready()
	var h: int = CoreActivation.capture(_main, true, attacker)   # a fresh board: a rule set on the attacker since the last call is read
	# Advance with no placement: the core takes it as the Hold it is (nothing moved).
	var t := [{"t": "begin"}, {"t": "intent", "kind": 1, "shoot": target.unit_id, "no_step": true}]
	var rec: Array = CoreActivation.volley_record(_main, attacker, target, h, t)
	core.release(h)
	return rec


func _volley_weapons(attacker: GameUnit, target: GameUnit) -> Array:
	var out: Array = []
	for sh in _volley_record(attacker, target):
		if int(sh["attacks"]) > 0:
			out.append(str((sh["profile"] as Dictionary).get("name", "")))
	return out


## Attacks the named profile rolls in that same volley (0 when it never fires).
func _volley_attacks(attacker: GameUnit, target: GameUnit, weapon: String) -> int:
	for sh in _volley_record(attacker, target):
		if str((sh["profile"] as Dictionary).get("name", "")) == weapon:
			return int(sh["attacks"])
	return 0


func test_validate_refuses_an_aircraft_beyond_the_shrunk_reach(timeout := 120000) -> void:
	# 24" rifle, aircraft 20" away: without the rule a trivially legal shot, with it 20" > 12".
	var gunner := _armed(1, "Gunner", [Vector3.ZERO], [{"name": "Rifle", "range": 24, "attacks": 2}])
	var flyer := _armed(2, "Flyer", [Vector3(_x_for_gap(20.0), 0, 0)], [])
	flyer.unit_properties["special_rules"] = ["Aircraft"]
	assert_bool(SoloController.is_aircraft(flyer)) \
		.override_failure_message("fixture broken: the Aircraft rule did not resolve for the target") \
		.is_true()
	var refusal: String = SoloHarness.target_check(_main, gunner, flyer)
	assert_str(refusal) \
		.override_failure_message("#231 — the 24\" rifle was allowed to target an Aircraft 20\" away (verdict: '%s')" % refusal) \
		.contains("out of range")
	# rules-must-log's sibling: the refusal NAMES the rule that shrank the reach.
	assert_str(refusal).contains("Aircraft -12")
	# Counter-probe A: the same distance against a GROUND unit is a perfectly legal shot.
	var grunts := _armed(2, "Grunts", [Vector3(0, 0, _x_for_gap(20.0))], [])
	assert_str(SoloHarness.target_check(_main, gunner, grunts)).is_equal("")
	# Counter-probe B: the same aircraft at 8" is inside the shrunk 12" — the shot stands.
	E2EBoot.place_unit_at(flyer, Vector3(_x_for_gap(8.0), 0, 0))
	assert_str(SoloHarness.target_check(_main, gunner, flyer)).is_equal("")


func test_human_volley_drops_the_weapons_the_penalty_puts_out_of_reach(timeout := 120000) -> void:
	# A two-weapon shooter 20" from an aircraft: the 36" cannon still reaches (36-12 = 24"), the 24"
	# rifle does NOT (24-12 = 12"). The target is legal BECAUSE of the cannon, so the legality gate
	# waves the volley through — only the per-weapon gate can stop the rifle from rolling dice.
	var gunner := _armed(1, "Gunner", [Vector3.ZERO],
		[{"name": "Cannon", "range": 36, "attacks": 2}, {"name": "Rifle", "range": 24, "attacks": 2}])
	var flyer := _armed(2, "Flyer", [Vector3(_x_for_gap(20.0), 0, 0)], [])
	flyer.unit_properties["special_rules"] = ["Aircraft"]
	assert_float(CoreActivation.melee_gap_in(gunner, flyer)) \
		.override_failure_message("fixture broken: the shooter is not 20\" from the aircraft") \
		.is_equal_approx(20.0, 0.5)
	assert_str(SoloHarness.target_check(_main, gunner, flyer)) \
		.override_failure_message("fixture broken: the cannon should keep the aircraft a legal target") \
		.is_equal("")
	var fired := _volley_weapons(gunner, flyer)
	assert_array(fired) \
		.override_failure_message("#231 — the 24\" rifle rolled dice at an Aircraft 20\" away (fired: %s)" % str(fired)) \
		.not_contains(["Rifle"])
	assert_array(fired) \
		.override_failure_message("#231 — the 36\" cannon (36-12 = 24\") must still fire (fired: %s)" % str(fired)) \
		.contains(["Cannon"])
	# Counter-probe: the SAME shooter against a ground unit at the same range fires both weapons —
	# the exclusion is the Aircraft rule, not the geometry.
	var grunts := _armed(2, "Grunts", [Vector3(0, 0, _x_for_gap(20.0))], [])
	assert_array(_volley_weapons(gunner, grunts)).contains(["Cannon", "Rifle"])
	# Counter-probe: an aircraft at 8" is inside both shrunk reaches — the whole volley fires.
	E2EBoot.place_unit_at(flyer, Vector3(_x_for_gap(8.0), 0, 0))
	assert_array(_volley_weapons(gunner, flyer)).contains(["Cannon", "Rifle"])


func test_per_model_attack_count_uses_the_shrunk_reach(timeout := 120000) -> void:
	# Per-model shooting (GF v3.5.1 p.8) at the SHRUNK reach: a spread unit's rear model is 30" from
	# the aircraft, so the 36" cannon (effective 24") fires with the front model only — half the dice.
	var gunner := _armed(1, "Gunner", [Vector3.ZERO, Vector3(-10.0 * IN2M, 0, 0)],
		[{"name": "Cannon", "range": 36, "attacks": 2, "count": 2}])
	var flyer := _armed(2, "Flyer", [Vector3(_x_for_gap(20.0), 0, 0)], [])
	flyer.unit_properties["special_rules"] = ["Aircraft"]
	# Against a GROUND unit at the same spot both models reach: the full 2x2 = 4 attacks.
	var grunts := _armed(2, "Grunts", [Vector3(0, 0, _x_for_gap(20.0))], [])
	assert_int(_volley_attacks(gunner, grunts, "Cannon")) \
		.override_failure_message("fixture broken: both models should reach a ground target 20\"/30\" away") \
		.is_equal(4)
	# Against the AIRCRAFT only the front model is inside the 24" effective reach.
	assert_int(_volley_attacks(gunner, flyer, "Cannon")) \
		.override_failure_message("#231 — the rear model (30\" away, effective reach 24\") still rolled its dice at an Aircraft") \
		.is_equal(2)


func test_shrouded_registry_reach_floors_and_joined_model_gates() -> void:
	for context in [["gf", "dark_brothers"], ["gf", "dark_prime_brothers"],
			["aof", "shadow_stalkers"], ["aof", "wood_elves"]]:
		var target := _armed(2, context[1], [Vector3.ZERO], [])
		var charger := _armed(1, "Charger_" + context[1], [Vector3(0.5, 0, 0)], [])
		var band := func(band_in: float) -> float:
			return float(CoreActivation.charge_band_vs(_main.solo_controller, charger, target, band_in)["charge_band"])
		target.unit_properties["game_system"] = context[0]
		target.unit_properties["faction_folder"] = context[1]
		target.unit_properties["special_rules"] = ["Shrouded"]
		assert_bool(RulesRegistry.has_primitive(context[0], context[1], "Shrouded")).is_true()
		assert_float(CoreActivation.reach_vs(_main.solo_controller, 24.0, target)).is_equal(20.0)
		assert_float(band.call(12.0)).is_equal(10.0)
		assert_float(CoreActivation.reach_vs(_main.solo_controller, 7.0, target)).is_equal(6.0)
		assert_float(band.call(7.0)).is_equal(6.0)
		var hero := _armed(2, "Hero_" + context[1], [Vector3.ZERO], [])
		target.unit_properties["attached_heroes"] = [hero]
		assert_float(CoreActivation.reach_vs(_main.solo_controller, 24.0, target)).is_equal(24.0)
		assert_float(band.call(12.0)).is_equal(12.0)
		hero.unit_properties["special_rules"] = ["Shrouded"]
		assert_float(CoreActivation.reach_vs(_main.solo_controller, 24.0, target)).is_equal(20.0)
		assert_float(band.call(12.0)).is_equal(10.0)


func test_shrouded_real_volley_gate() -> void:
	var gunner := _armed(1, "Fixture", [Vector3.ZERO], [{"name": "Rifle", "range": 24, "attacks": 2}])
	var target := _armed(2, "Target", [Vector3(_x_for_gap(22.0), 0, 0)], [])
	target.unit_properties["game_system"] = "gf"
	target.unit_properties["faction_folder"] = "dark_brothers"
	target.unit_properties["special_rules"] = ["Shrouded"]
	assert_array(_volley_weapons(gunner, target)).not_contains(["Rifle"])


## GF Core Rules v3.6.1 pp. 1–2, Advance, Shooting, Aircraft and Indirect.
## Fix the heading and sight answers, keeping the real flight, retry search and attack dispatch.
class Pilot extends SoloController:
	var retries: Array = []
	var settled: Dictionary

	func _aircraft_heading(_unit: GameUnit, _centre: Vector3, _move_in: float, _weapons: Array) -> Dictionary:
		return {"dir": Vector2.RIGHT}

	func best_shoot_target_now(unit: GameUnit, held: bool = true, rushed: bool = false) -> GameUnit:
		var pick := super.best_shoot_target_now(unit, held, rushed)
		retries.append([held, pick])
		return pick

	func _act_aircraft(unit: GameUnit, report: Dictionary) -> Dictionary:
		var live := super._act_aircraft(unit, report)
		settled = live.duplicate()
		# _run_ai_shooting erases the previous outcome on entry, before checking the tray.
		live["volley_fired"] = false
		return live


func test_ready_aircraft_matches_post_move_fire(distance: int, sight: bool, alternate: bool,
		reach: int, shoot: bool, retry: bool, allowed: bool, test_parameters := [
			[18, true, false, 18, true, false, true],
			[20, true, false, 18, true, true, false],
			[8, false, true, 18, true, true, true],
			[8, false, false, 18, true, true, false],
			[8, true, false, 0, false, false, false],
			[0, true, false, 18, false, false, false],
		]) -> void:
	var pilot := Pilot.new()
	_main.add_child(pilot)
	pilot.setup(_main.opr_army_manager, null, null, 1, 2)
	_main.solo_controller = pilot
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	var landing := Vector3.RIGHT * 15 * IN2M
	var plane := _armed(2, "Gunship", [-landing], [{"range": reach}] if reach else [])
	plane.unit_properties.special_rules = ["Aircraft"]
	if not sight:
		plane.source_data.weapons[0].special_rules.append("Indirect")
	var primary: GameUnit
	if distance:
		primary = _armed(1, "Nearest", [landing + Vector3.BACK * distance * IN2M], [])
	var other := _armed(1, "Other", [landing + Vector3.FORWARD * 12 * IN2M], []) if alternate else null
	pilot.unit_los_checker = func(_from, to): return sight or to == other
	# Stop at volley entry. The later flight allowance and passage checks have their own epochs.
	var tray: DiceTray = _main.dice_roller_control
	_main.dice_roller_control = null
	var activated := await SoloHarness.activate_one_ai(_main)
	_main.dice_roller_control = tray
	assert_object(activated).is_same(plane)
	var live := pilot.settled
	assert_bool(live.shoot).is_equal(shoot)
	assert_bool(live.can_shoot).is_equal(allowed)
	assert_bool(live.target == primary).is_true()
	assert_array(pilot.retries).is_equal([[false, other]] if retry else [])
	assert_bool(not pilot.last_report.has("volley_fired")).is_equal(allowed)
	if primary == null:
		return
	assert_float(live.dist_in).is_equal_approx(float(distance), 0.001)
	# The shipped rules use centre distance and a moving waiver, without the ground path's
	# indirect grant or Cumbersome veto. The retry never replaces the narrated target.
	var no := func(): return false
	var fire: Dictionary = CoreActivation.rules_core().post_move_fire(
		{"action": AiDecision.Action.ADVANCE, "shoot": true, "shoot_range_in": reach},
		func(): return live.dist_in, pilot.unit_los_checker.bind(plane, primary),
		CoreActivation.indirect_waives.bind(plane, false), no, no)
	assert_bool(fire.direct or fire.retry).is_equal(live.shoot)
	assert_bool(fire.pick).is_equal(retry)
	assert_bool(fire.direct or (fire.pick and other != null)).is_equal(live.can_shoot)


func test_aircraft_direct_permission_after_flight(epoch: int, gap: float, direct: bool, test_parameters := [
		[158, 17.5, true], [157, 17.5, false], [158, 18.0, true], [158, 18.1, false],
	]) -> void:
	var pilot := Pilot.new()
	_main.add_child(pilot)
	pilot.setup(_main.opr_army_manager, null, null, 1, 2)
	pilot.unit_los_checker = func(_from, _to): return true
	_main.solo_controller = pilot
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	var landing := Vector3.RIGHT * 15 * IN2M
	var plane := _armed(2, "Gunship", [-landing], [{"range": 18}])
	plane.unit_properties.special_rules = ["Aircraft"]
	# Two 25 mm bases across the line of fire, with a unit centre exactly 18.5" away.
	var near := sqrt(pow(gap + 0.025 / IN2M, 2) - 1.0)
	var positions := [Vector3(1, 0, near), Vector3(-1, 0, 37.0 - near)] if gap == 17.5 else [
		Vector3(0, 0, gap + 0.025 / IN2M), Vector3(0, 0, gap + 2.0)]
	var target := _armed(1, "Target", [landing + positions[0] * IN2M, landing + positions[1] * IN2M], [])
	plane.unit_properties.base_size_round = 25
	target.unit_properties.base_size_round = 25
	var saved := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var tray: DiceTray = _main.dice_roller_control
	_main.dice_roller_control = null
	var activated := await SoloHarness.activate_one_ai(_main)
	_main.dice_roller_control = tray
	var live := pilot.settled
	var measured := pilot.shoot_reach_gap_in(plane, target, live.dist_in)
	AiActRecorder.rules_epoch = saved
	assert_object(activated).is_same(plane)
	assert_bool(not pilot.last_report.has("volley_fired")).is_equal(gap <= 18.0)
	if gap == 17.5:
		assert_float(live.dist_in).is_equal_approx(18.5, 0.0001)
	assert_float(measured).is_equal_approx(gap, 0.0001)
	assert_bool(pilot.retries.is_empty()).override_failure_message("Direct permission before fallback").is_equal(direct)
	assert_bool(live.can_shoot).is_equal(gap <= 18.0)


func test_aircraft_direct_permission_uses_edge_gap_at_the_live_epoch() -> void:
	await test_aircraft_direct_permission_after_flight(AiActRecorder.rules_epoch, 17.5, true)


func test_aircraft_drop_checks_the_turned_base_at_the_table_edge(
	enforce: bool, test_parameters := [[true], [false]]
) -> void:
	var wing := _armed(1, "Wing", [Vector3(-0.15, 0, 0), Vector3.ZERO], [])
	wing.unit_properties.merge({"special_rules": ["Aircraft"], "base_is_oval": true,
		"base_width_mm": 120.0, "base_depth_mm": 92.0}, true)
	_main.opr_army_manager.start_game()
	var node: Node3D = wing.models[1].node
	var first: Node3D = wing.models[0].node
	var half: float = _main.solo_controller._table_half_extents().y
	first.global_position.z = half - 0.3
	node.global_position = Vector3(0, 0, half - 0.3)
	assert_bool(await E2EBoot.start_activation(_main, wing)).is_true()
	var saved := GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = enforce
	first.global_position.z = half - 0.046
	node.global_position.z = half - 0.046
	assert_bool(CoreActivation.place(_main, wing, 1, {}).ok).is_true()
	node.rotation.y = PI / 2
	var drop := CoreActivation.place(_main, wing, 1, {})
	GraphicsSettings.enforce_movement_limit = saved
	assert_bool(drop.ok).is_false()
	assert_str(drop.get("reason", "")).contains("table edge")
