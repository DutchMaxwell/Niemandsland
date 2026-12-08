extends GdUnitTestSuite
## E2E — NML-104 (maintainer rules ruling 2026-07-31: "the wording decides"), the shooting half only: a GENERIC
## Defense token ("+1 to defense rolls") still counts against a shot, untouched by the spell scope.
## The spell half of this suite drove the table's deleted `_solo_resolve_spell_damage` (one-core-cast D4/D5); the
## core's save reads the same source-neutral rule (`spell_defense_of` / `say_spell_defense` in
## core/nml-core/src/sim.rs), and `core_human_cast_door_test` asserts its lines.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	# Batch mode is the harness lever for the physics dice tray: fair faces, drawn instantly.
	SoloHarness.instant(_main)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


## The player's own volley through the core door: the activation is opened first (the Fire! button's path), then the
## door shoots; false from the door would mean the table is left to resolve it.
func _door_fire(attacker: GameUnit, target: GameUnit) -> void:
	CoreActivation._env = 1
	assert_bool(CoreActivation.open_session(_main, attacker)).override_failure_message("no activation session for the attacker").is_true()
	var took: bool = await CoreActivation.human_shoot(_main, attacker, target)
	assert_bool(took).override_failure_message("the core door did not take the volley (the table would resolve it)").is_true()
	CoreActivation.close_session(_main, attacker.unit_id)


## A registered unit — the fixture has to live in opr_army_manager.game_units, or the AI-ownership,
## morale and wound plumbing the cast walks through never sees it.
func _unit(pid: int, unit_name: String, pos: Vector3, models: int = 3) -> GameUnit:
	var positions: Array = []
	for i in range(models):
		positions.append(pos + Vector3(0.0, 0.0, 0.02 * i))
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## The volley is rigged so a hit is all but certain: Quality 2+ with 8 attacks leaves a 6e-7 chance
## of an all-miss, so the save line the assertion reads is there.
func test_the_same_token_still_works_against_shooting(timeout := 240000) -> void:
	var shooter := _unit(1, "Tank", Vector3.ZERO, 1)
	shooter.unit_properties["quality"] = 2
	var opr := OPRApiClient.OPRUnit.new()
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rifle"
	w.range_value = 24
	w.attacks = 8
	var ws: Array[OPRApiClient.OPRWeapon] = [w]
	opr.weapons = ws
	shooter.source_type = "opr"
	shooter.source_data = opr
	var foe := _unit(2, "Grunts", Vector3(8.0 * INCH, 0, 0))
	_main._solo_place_spell_tokens("Warding Chant", [foe], {"kind": "buff", "modifier": {"def_mod": 1}})
	assert_int(_main._solo_defense_vs(foe, AiCombatMath.HIT_SOURCE_SHOOTING)).is_equal(3)
	assert_int(_main._solo_defense_vs(foe, AiCombatMath.HIT_SOURCE_MELEE)).is_equal(3)
	await _door_fire(shooter, foe)
	var text := _log_text()
	assert_str(text) \
		.override_failure_message("the token must keep working on the shooting path, untouched by NML-104 (log: %s)" % text.strip_edges()) \
		.contains("Grunts saves on 3+")
	assert_str(text) \
		.override_failure_message("a shot is not a spell — the spell-scope lines belong to the cast path only") \
		.not_contains("vs spell damage")
	await E2EBoot.settle(get_tree())
