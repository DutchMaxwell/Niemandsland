extends GdUnitTestSuite
## Rules 3.6 wave, row MOR-15: a WEAPON-borne "Spell Amplifier" adds +1 to the bearer's own
## casting rolls from EPOCH_73_V36 (4+ -> 3+). The cast-log half drove the table's deleted
## `_solo_resolve_one_cast` (one-core-cast D4/D5) and went with it; the core's twin
## `mod mor_15` in core/nml-core/src/tests/unit/v36_morale.rs covers the cast line itself. It is a static, weapon-borne rule: it rides the
## weapon's rule list, is not a token and not a unit special rule, and only helps the bearer.
## The core's twin is core/nml-core/src/tests/unit/v36_morale.rs (`mod mor_15`).

const Boot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _roots: Array
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	Boot.arm_harness_mode()
	_roots = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests — restore
	Boot.free_stray_root_nodes(get_tree(), _roots)
	_main = null
	_runner = null


## A real OPR unit whose weapon carries `weapon_rules`; `special_rules` goes on the unit itself.
func _armed(pid: int, unit_name: String, weapon_rules: Array, special_rules: Array) -> GameUnit:
	var u: GameUnit = Boot.make_unit(_main, pid, unit_name, [Vector3.ZERO])
	var opr := OPRApiClient.OPRUnit.new()
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rod"
	w.range_value = 12
	w.attacks = 1
	w.special_rules.assign(weapon_rules)
	var ws: Array[OPRApiClient.OPRWeapon] = [w]
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	u.unit_properties["game_system"] = "gf"
	u.unit_properties["faction_folder"] = "blessed_sisters"
	u.unit_properties["special_rules"] = special_rules
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## The table's no-board read of the core door (`CoreActivation.spell_amplifier_mod`): the same weapon-borne
## rule and the same 73 gate.
func test_the_ai_prices_only_the_weapon_borne_rule() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var caster := _armed(1, "AiAmplified", ["Spell Amplifier"], ["Caster(1)"])
	assert_int(CoreActivation.spell_amplifier_mod(caster)).is_equal(1)
	var plain := _armed(1, "AiPlain", [], ["Caster(1)"])
	assert_int(CoreActivation.spell_amplifier_mod(plain)).is_equal(0)
	var special := _armed(1, "AiSpecial", [], ["Caster(1)", "Spell Amplifier"])
	assert_int(CoreActivation.spell_amplifier_mod(special)).is_equal(0)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_int(CoreActivation.spell_amplifier_mod(caster)).is_equal(0)
