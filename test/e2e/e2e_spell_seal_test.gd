extends GdUnitTestSuite
## E2E — VFX #3 rides the cast door: the seal forms at the caster with the purple preview ring's own radius
## (RangeRingController: base edge + spell range), flares when the core's cast roll is a SUCCESS and cracks when it
## FAILED, and a cast the core refuses before any die draws no seal. Retargeted from the deleted table resolver
## (`_solo_resolve_one_cast`, one-core-cast D4/D5): the seal cues are emitted by the door's `_cast_throw`.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const SEER := {"key": "seer", "player": 1, "name": "Seer", "models": 1, "quality": 4, "defense": 4, "tough": 1,
	"x_in": 0.1, "z_step_in": 1.2, "base_radius_in": 0.63, "game_system": "gf", "faction_folder": "alien_hives",
	"rules": ["Caster"]}
const FOE := {"key": "foe", "player": 2, "name": "Mark", "models": 1, "quality": 4, "defense": 4, "tough": 1,
	"x_in": 8.0, "z_step_in": 1.3, "base_radius_in": 0.63, "game_system": "gf", "faction_folder": "alien_hives",
	"rules": []}
const PSYCHIC_BLAST := {"name": "Psychic Blast", "threshold": 1, "range_in": 18,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 3, "weapon_rules": []}}
const UNKNOWN_BOLT := {"name": "Unknown Bolt", "threshold": 1, "range_in": 18,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 3, "weapon_rules": []}}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _seals: Array = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	CoreActivation._env = 1
	_main.spell_seal.force_for_tests = true
	_main.spell_seal.enabled = true
	_seals.clear()
	_main.spell_seal.child_entered_tree.connect(func(n: Node) -> void: _seals.append(n))


func after_test() -> void:
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _caster() -> GameUnit:
	return ParityTable._make_unit(_main, SEER, {})


func _foe() -> GameUnit:
	return ParityTable._make_unit(_main, FOE, {})


func _started(caster: GameUnit) -> void:
	caster.casts_current = 1
	assert_bool(CoreActivation.open_session(_main, caster)).override_failure_message("no session").is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)


func _param(seal: Node, key: String) -> float:
	return float(((seal as MeshInstance3D).material_override as ShaderMaterial).get_shader_parameter(key))


func test_the_seal_sits_on_the_preview_ring_and_follows_the_roll(timeout := 240000) -> void:
	var caster := _caster()
	var target := _foe()
	for attempt in 4:   # 4+ casts: both outcomes show up within a few tries, each one is checked
		_started(caster)
		var before: int = _main.battle_log.entries().size()
		_main.seed_tray_rng(attempt + 1)
		await SoloHarness.cast(_main, caster, PSYCHIC_BLAST, [target])
		CoreActivation.close_session(_main, caster.unit_id)
		if _seals.size() <= attempt:
			continue
		var seal: Node3D = _seals[attempt]
		var node: Node3D = caster.models[0].node
		var radius: float = _main.range_ring_controller.ring_outer_radius_for_props(
			_main.range_ring_controller._props_of(node), int(PSYCHIC_BLAST["range_in"]))
		assert_float(SpellSeal.BAND_M / _param(seal, "band")).override_failure_message(
			"the seal is not the preview ring's radius").is_equal_approx(radius, 0.001)
		assert_float(Vector2(seal.global_position.x, seal.global_position.z).distance_to(
			Vector2(node.global_position.x, node.global_position.z))).override_failure_message(
			"the seal is not on the caster's base").is_less(0.001)
		var lines: String = ""
		for e in _main.battle_log.entries().slice(before):
			lines += str(e["text"]) + "\n"
		await get_tree().create_timer(0.2).timeout
		if lines.contains("— SUCCESS"):
			assert_float(_param(seal, "flare")).override_failure_message(lines).is_greater(0.5)
			assert_float(_param(seal, "crack")).is_equal(0.0)
		else:
			assert_str(lines).override_failure_message("no outcome word in: %s" % lines).contains("— FAILED")
			assert_float(_param(seal, "crack")).override_failure_message(lines).is_greater(0.3)
			assert_float(_param(seal, "flare")).is_equal(0.0)
	assert_int(_seals.size()).override_failure_message("every cast must draw its seal").is_greater(0)
	await get_tree().create_timer(1.0).timeout
	assert_int(_main.spell_seal.get_child_count()).override_failure_message("every seal must leave").is_equal(0)
	await E2EBoot.settle(get_tree())


func test_a_refused_cast_draws_no_seal(timeout := 240000) -> void:
	var caster := _caster()
	var target := _foe()
	_started(caster)
	await SoloHarness.cast(_main, caster, UNKNOWN_BOLT, [target])   # the core refuses it before any die
	CoreActivation.close_session(_main, caster.unit_id)
	assert_int(_seals.size()).override_failure_message("a refused cast drew a seal").is_equal(0)
	await E2EBoot.settle(get_tree())
