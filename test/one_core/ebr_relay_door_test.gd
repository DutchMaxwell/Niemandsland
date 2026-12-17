extends GdUnitTestSuite
## Extended Buff Range (Human Defense Force 3.6.1 army book: "If this unit is within 24" of another friendly unit with
## this rule that has a Hero in it, then that Hero may use special rules that allow it to pick friendly units within 12"
## (except for spells) on this unit as if it was in range."). The cast door names the one thing the relay does not do:
## `main._solo_log_ebr_spell_exclusion` logs a relayed friend the spell cannot reach. WHO the relay reaches is the rules
## core's answer (`CoreActivation.ebr_relayed` -> `NmlCore.ebr_relayed`).
## Real: the main scene, NmlCore, the caller in main.gd. Constructed: a gf Human Defense Force Hero carrying the rule and
## one friendly carrier at a planted distance and height; a far foe.
## RED (on main): the table measured the 24" link with the melee strike reach (3" up or down, GF Advanced Rulebook v3.6.0
## p.9), so a carrier 16" away on a 5" ledge was not relayed and the line stayed silent. Distances are closest base to
## closest base with no height clause (p.5 Measuring Distances): the core relays it and the line is written.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const EbrFacade := preload("res://test/support/ebr_facade.gd")
const INCH := 0.0254
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.5, "game_system": "gf",
	"faction_folder": "human_defense_force", "rules": []}
const SPELL := "Test Spell"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## One cast door call: the Hero `caster_rules` at the origin, the friend `friend_rules` at `x_in` and `y_in` (inches),
## a foe 40" behind. Returns the log lines the caller wrote.
func _door(caster_rules: Array, friend_rules: Array, x_in: float, y_in: float, in_cands := false) -> Array:
	var caster := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Commander", "models": 1, "x_in": 0.0,
		"rules": caster_rules}, true), {})
	var friend := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Riflemen", "models": 1, "x_in": x_in,
		"rules": friend_rules}, true), {})
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Foe", "models": 1, "x_in": -40.0,
		"faction_folder": "robot_legions"}, true), {})
	for m in friend.models:
		var n: Node3D = (m as ModelInstance).node
		n.global_position = Vector3(n.global_position.x, y_in * INCH, n.global_position.z)
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	EbrFacade.log_spell_exclusion(_main, caster, SPELL, 6.0, [friend] if in_cands else [])
	_main.battle_log.entry_added.disconnect(tap)
	for u in [caster, friend, foe]:
		_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
		for m in (u as GameUnit).models:
			if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.free()
	await _main.get_tree().process_frame
	return lines.filter(func(l: String) -> bool: return l.contains("Extended Buff Range"))


func _says(lines: Array) -> bool:
	return lines.any(func(l: String) -> bool:
		return l.contains("Riflemen stays out of reach for %s" % SPELL) and l.contains("the relay excludes spells"))


@warning_ignore('unused_parameter')
func test_the_cast_door_names_the_relayed_friend_the_core_reaches(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var hero := ["Hero", "Extended Buff Range"]
	var carrier := ["Extended Buff Range"]
	var flat: Array = await _door(hero, carrier, 16.0, 0.0)
	assert_bool(_says(flat)).override_failure_message("16\" flat: relayed, the line is written %s" % [flat]).is_true()
	var ledge: Array = await _door(hero, carrier, 16.0, 5.0)
	assert_bool(_says(ledge)) \
		.override_failure_message("16\" away on a 5\" ledge: the 24\" link has no height clause (p.5) %s" % [ledge]) \
		.is_true()
	var far: Array = await _door(hero, carrier, 30.0, 0.0)
	assert_bool(_says(far)).override_failure_message("30\": beyond the 24\" link, silent %s" % [far]).is_false()
	var bare: Array = await _door(hero, [], 16.0, 0.0)
	assert_bool(_says(bare)).override_failure_message("the friend lacks the rule, silent %s" % [bare]).is_false()
	var no_hero: Array = await _door(["Extended Buff Range"], carrier, 16.0, 0.0)
	assert_bool(_says(no_hero)).override_failure_message("no Hero in the relay, silent %s" % [no_hero]).is_false()
	var in_range: Array = await _door(hero, carrier, 16.0, 0.0, true)
	assert_bool(_says(in_range)).override_failure_message("the spell reaches it anyway, silent %s" % [in_range]).is_false()
