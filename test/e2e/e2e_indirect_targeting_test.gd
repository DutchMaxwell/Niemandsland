extends GdUnitTestSuite
## #182 — Indirect targets without line of sight (GF v3.5.1: "May target enemies that
## are not in line of sight as if in line of sight"). Community case: a Dwarf Artillery
## Gun behind a forest could not even SELECT its target. Drives the REAL legality gate
## (_solo_validate_target) over the real main.tscn with a container wall between the
## units: an Indirect weapon passes, a plain weapon still refuses with the LOS reason.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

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


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A unit whose OPR source carries ONE ranged weapon with the given special rules —
## the shape _solo_all_weapons/has_indirect_ranged read.
func _armed_unit(pid: int, unit_name: String, pos: Vector3, rules: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [pos])
	(u.models[0] as ModelInstance).model_index = 0
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Test Launcher"
	w.range_value = 36
	w.attacks = 2
	var sr: Array[String] = []
	for r in rules:
		sr.append(str(r))
	w.special_rules = sr
	var src := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = [w]
	src.weapons = ws
	u.source_type = "opr"
	u.source_data = src
	_main.opr_army_manager.game_units[u.unit_id] = u   # on the table the core captures
	return u


## A solid container wall painted across the line between x=-0.3 and x=+0.3.
func _wall_between(o: Node3D) -> void:
	for i in range(41):
		var t := float(i) / 40.0
		if t < 0.4 or t > 0.6:
			continue
		var p := Vector3(-0.3, 0, 0).lerp(Vector3(0.3, 0, 0), t)
		for side: float in [-0.01, 0.01]:   # the models stand on a grid line: the cells on both sides of it
			o.grid_cells[o.world_to_cell(p + Vector3(0, 0, side))] = o.TerrainType.CONTAINER


func test_indirect_may_target_without_los_plain_weapon_may_not() -> void:
	_wall_between(_main.terrain_overlay)
	var target := E2EBoot.make_unit(_main, 2, "Hidden", [Vector3(0.3, 0, 0)])
	(target.models[0] as ModelInstance).model_index = 0
	_main.opr_army_manager.game_units[target.unit_id] = target   # on the table the core captures
	# The plain gun still refuses with the LOS reason (no over-grant). #205 appends a
	# blocker detail ("— nearest lane blocked by ...") — that wave has its own suite,
	# here only the refusal itself is the claim.
	var plain := _armed_unit(1, "PlainGun", Vector3(-0.3, 0, 0), ["AP(1)"])
	assert_str(SoloHarness.target_check(_main, plain, target)).contains("no model has line of sight")
	# ...the Indirect gun may target as if in line of sight (#182, the community case) on a declared Hold.
	var arty := _armed_unit(1, "Arty", Vector3(-0.3, 0, 0), ["Indirect", "Blast(3)"])
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	assert_str(SoloHarness.target_check(_main, arty, target)).is_equal("")


## The unit-level grant (army book, High Elves 3.5.3 "Indirect when Shooting": "This model gets Indirect when
## shooting."; Mummified Undead "Indirect when Shooting Aura": "This model and its unit get Indirect when shooting.")
## hands every ranged weapon of the bearer Indirect (GF v3.6.0 Advanced Rulebook p.14: "may target enemies that are
## not in line of sight as if in line of sight"). The AI's target pick read only the weapons' own tags, so a plain
## rifle under the grant still refused the hidden enemy while the volley profile (AiEv) and the core waived sight.
func _ruled_unit(pid: int, unit_name: String, rules: Array, faction: String) -> GameUnit:
	var u := _armed_unit(pid, unit_name, Vector3(-0.3, 0, 0), ["AP(1)"])
	u.unit_properties["game_system"] = "aof"
	u.unit_properties["faction_folder"] = faction
	u.unit_properties["special_rules"] = rules
	return u


func test_indirect_when_shooting_lets_the_ai_pick_a_hidden_enemy_with_a_plain_gun() -> void:
	_wall_between(_main.terrain_overlay)
	var target := _armed_unit(2, "Hidden", Vector3(0.3, 0, 0), [])
	_main.opr_army_manager.current_round = 1
	var plain := _ruled_unit(1, "PlainLine", [], "high_elves")
	assert_object(_main.solo_controller.best_shoot_target_now(plain, true)) \
		.override_failure_message("fixture: the wall must hide the enemy from a plain gun") \
		.is_null()
	_main.opr_army_manager.game_units.erase(plain.unit_id)
	var volley := _ruled_unit(1, "VolleyFire", ["Indirect when Shooting"], "high_elves")
	assert_object(_main.solo_controller.best_shoot_target_now(volley, true)) \
		.override_failure_message("\"Indirect when Shooting\" makes the plain gun Indirect: the held AI may pick the hidden enemy") \
		.is_equal(target)


func test_an_indirect_when_shooting_aura_reaches_the_host_through_the_import_aura_pass() -> void:
	_wall_between(_main.terrain_overlay)
	var target := _armed_unit(2, "Hidden", Vector3(0.3, 0, 0), [])
	_main.opr_army_manager.current_round = 1
	var host := _ruled_unit(1, "Archers", [], "mummified_undead")
	var hero := _ruled_unit(1, "NomadHunter", ["Hero", "Indirect when Shooting Aura"], "mummified_undead")
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	OPRArmyManager.expand_auras_of([host.source_data], {host.source_data: host})
	assert_bool(host.has_special_rule("Indirect when Shooting")) \
		.override_failure_message("fixture: the aura pass hands the host the base rule").is_true()
	assert_object(_main.solo_controller.best_shoot_target_now(host, true)) \
		.override_failure_message("the aura's \"Indirect when Shooting\" makes the host's plain gun Indirect") \
		.is_equal(target)


# =====================================================================================
# NML-971 D2 (elevation program, Phase A / W3.13) — the aimed CAST line.
# =====================================================================================
# A spell has its own printed range. The cast candidates are built once, from the SPELL's
# range (flat, G3) plus the sight truth — but the line drawn under the cursor while the cast
# is being aimed asked a completely different question: AiArchetype.max_range_inches of the
# caster's WEAPONS. A caster with a 12" gun casting an 18" spell therefore dragged a red
# "0/1 sight" line over a target the cast gate had already accepted, and every reported
# instance of that read as "the game says I cannot cast this".
#
# The fix is not a second opinion but ONE query: while a cast is aimed, the line reads the
# candidate set the cast gate produced.

const CAST_INCH := 0.0254


## A unit with one SHORT-ranged gun, registered with the army manager (spell_candidates walks
## the manager's per-player pools).
func _short_gun_unit(pid: int, unit_name: String, pos: Vector3, range_in: int) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [pos])
	(u.models[0] as ModelInstance).model_index = 0
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Hand Cannon"
	w.range_value = range_in
	w.attacks = 1
	var src := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = [w]
	src.weapons = ws
	u.source_type = "opr"
	u.source_data = src
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func test_a_cast_target_outside_the_weapon_range_is_legal_and_the_line_agrees() -> void:
	# Open table, 14" apart: only the two RANGES can decide anything here.
	var caster := _short_gun_unit(1, "Sorcerer", Vector3.ZERO, 12)
	var target := _short_gun_unit(2, "Warlord", Vector3(14.0 * CAST_INCH, 0.0, 0.0), 12)
	var entry := {"name": "Hex", "range_in": 18, "target": {"side": "enemy"}}

	# HALF ONE — the cast gate itself measures the SPELL's 18" (flat, base edge to base edge).
	var cands: Array = _main.solo_controller.spell_candidates(caster, entry, 1, 2)
	assert_bool(cands.has(target)) \
		.override_failure_message("the cast gate must accept a target inside the spell's 18\" (candidates: %d)" % cands.size()) \
		.is_true()
	# PRECONDITION — the caster's GUN cannot reach it. That is the question the line was asking.
	assert_int(_main._solo_sighted_count(caster, target, 12)) \
		.override_failure_message("precondition: the 12\" gun must NOT reach 14\", or this proves nothing") \
		.is_equal(0)

	# HALF TWO — with the cast aimed, the line must report the same verdict as the gate.
	_main._solo_target_mode = {"unit": caster, "cast_entry": entry, "cast_valid": cands, "cast_picked": []}
	var shown: int = _main._solo_hover_sighted_count(caster, target)
	_main._solo_target_mode = {}
	assert_int(shown) \
		.override_failure_message("NML-971 D2 — the aimed cast line draws RED over a legal spell target: " +
			"_solo_hover_sighted_count still answers with the caster's WEAPON range (12\") instead of " +
			"reading the candidate set the cast gate built from the spell's 18\".") \
		.is_greater(0)


## Supply a settled placement inside execute_intent without asking the planner to walk a fraction
## of a millimetre. The chain snapshots, movement report and screened target query are real.
class LandingController extends SoloController:
	var land: Callable

	func _move_toward(_unit: GameUnit, _goal: Vector3, _inches: float, _contact: bool,
			_charge_target: GameUnit = null) -> int:
		land.call()
		return 0

	func _charge_move(_unit: GameUnit, _target: GameUnit, _band_in: float) -> int:
		return 0


func test_indirect_sight_reads_the_settled_movement_report() -> void:
	_wall_between(_main.terrain_overlay)
	var enemy := _armed_unit(1, "Hidden", Vector3(0.3, 0, 0), [])
	var gun := _armed_unit(2, "Launcher", Vector3(-0.3, 0, 0), ["Indirect"])
	var hero := _armed_unit(2, "Hero", Vector3(-0.34, 0, 0), [])
	for u in [gun, hero, enemy]:
		u.unit_properties.game_system = "gf"
	gun.unit_properties.attached_heroes = [hero]
	hero.unit_properties.attached_to = gun
	var sc: LandingController = auto_free(LandingController.new())
	add_child(sc)
	sc.setup(_main.opr_army_manager, null, null, 1, 2)
	sc.unit_los_checker = _main.solo_controller.unit_los_checker
	var profile := {"indirect": true, "rules": ["Indirect"], "range_in": 36.0, "attacks": 2}
	var core := CoreActivation.rules_core()
	assert_bool(SoloHarness.volley_target(_main, gun, {"range_in": 36.0}, false) == null).is_true()
	# Action, joined model height in metres, joined model lost, expected movement.
	# Vector3 rounds 0.000500 slightly above the double-precision cutoff.
	for row in [
		[AiDecision.Action.HOLD, 0.0, false, false],
		[AiDecision.Action.ADVANCE, 0.0, false, false],
		[AiDecision.Action.RUSH, 0.0, false, false],
		[AiDecision.Action.ADVANCE, 0.000499, false, false],
		[AiDecision.Action.ADVANCE, 0.000500, false, true],
		[AiDecision.Action.RUSH, 0.000501, false, true],
		[AiDecision.Action.ADVANCE, 0.0, true, true],
		[AiDecision.Action.CHARGE, 0.0, false, true],
		[AiDecision.Action.ADVANCE, 0.000501, false, true],
		[AiDecision.Action.RUSH, 0.000499, false, false],
		[AiDecision.Action.RUSH, 0.0, true, true],
	]:
		var member := hero.models[0] as ModelInstance
		member.is_alive = true
		member.node.global_position.y = 0.0
		sc.land = func() -> void:
			member.node.global_position.y = row[1]
			member.is_alive = not row[2]
		var before := sc.chain_positions(gun)
		var report := sc.execute_intent({"unit": gun, "action": row[0], "target": enemy,
			"goal": sc.unit_centre(gun), "to_objective": true, "source": "ai",
			"shoot": row[0] in [AiDecision.Action.HOLD, AiDecision.Action.ADVANCE], "shoot_range_in": 36.0}, ActIntent.blank_report(gun))
		var moved: bool = report.moved
		assert_bool(moved).is_equal(row[3])
		# The earlier fire gate uses declared Hold. Probe the picker even when the gate is shut.
		assert_bool(report.can_shoot).is_equal(row[0] == AiDecision.Action.HOLD)
		var answer: bool = core.intent_moved(row[0], PackedVector3Array(before),
			PackedVector3Array(sc.chain_positions(gun)))
		assert_bool(answer).is_equal(moved)
		var epoch := AiActRecorder.rules_epoch
		AiActRecorder.rules_epoch = 157
		var selected := SoloHarness.volley_target(_main, gun, profile, moved, row[0])
		AiActRecorder.rules_epoch = 156
		var target := SoloHarness.volley_target(_main, gun, profile, moved, row[0])
		var repeated := SoloHarness.volley_target(_main, gun, profile, answer, row[0])
		AiActRecorder.rules_epoch = epoch
		assert_bool(selected == (enemy if row[0] == AiDecision.Action.HOLD else null)).is_true()
		assert_bool(target == (null if row[3] else enemy)).is_true()
		assert_bool(repeated == target).is_true()
	hero.unit_properties.erase("attached_to")
	gun.unit_properties.erase("attached_heroes")
