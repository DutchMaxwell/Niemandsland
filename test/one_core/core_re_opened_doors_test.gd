extends GdUnitTestSuite
## One-core-beats 2.3: a re-opened activation (the core resolved the End, then the player un-marks and re-marks the unit)
## is not a new activation, so the core doors refuse it with one battle-log line. A unit activates once per round, and
## casts once per activation (GF 3.6.1, Caster(X)).
## Real: the main scene, NmlCore, a hot-seat Automatic table, the card's Activate, the radial End (`_toggle_activation`),
## the Auto charge door, the split prompt's Fire! (`_solo_split_commit`) and the human cast (`_run_human_cast`).
## Constructed: P1's Healer (Mend) with a Tough(6) patient 5 wounds down, so a second Mend would heal again; P2 is spent.
## RED (each door without its guard): the charge heals a second time and the core charges again; the split prompt's one
## group fires a second volley and Mend heals again (the shot door); the cast rolls a second cast and spends a second
## token. The two-group split (both groups fire, one core call) is not covered: no setup reached it.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "battle_brothers", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	_main.solo_ai_slots = {}
	SoloHarness.fresh_hotseat_turn(_main)
	SoloHarness.controller(_main)
	SoloHarness.turn_token(_main, 1)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, x_in: float, rules: Array, tough := 1, models := 1) -> GameUnit:
	var u := ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": unit_name, "x_in": x_in, "rules": rules,
		"tough": tough, "models": models}, true), RIFLE)
	for m in u.models:
		(m as ModelInstance).node.set_meta("model_instance", m)
	return u


## A second weapon for `u` (2 attacks): the split prompt's second group.
func _weapon(u: GameUnit, weapon_name: String, range_in: int) -> void:
	var w := OPRApiClient.OPRWeapon.new()
	w.name = weapon_name
	w.range_value = range_in
	w.attacks = 2
	w.count = 1
	(u.source_data as OPRApiClient.OPRUnit).weapons.append(w)


## The table for every probe: P1 Healer (Mend, `rules` extra) with a Tough(6) patient 5 wounds down and a spare unit, P2 spent.
func _table(rules: Array, models := 1) -> Dictionary:
	var healer := _unit(1, "Healer", 0.0, ["Mend"] + rules, 1, models)
	var patient: ModelInstance = _unit(1, "Ally", 1.0, [], 6).models[0]
	patient.wounds_current = 1
	_unit(1, "Second", -3.0, [])
	var near := _unit(2, "Near", 1.0, [], 1, 5)
	var foe := _unit(2, "Foe", 10.0, [], 1, 5)
	for u in [near, foe]:
		u.is_activated = true
	_main.seed_tray_rng(5)
	return {"healer": healer, "patient": patient, "near": near, "foe": foe}


func _lines_since(start: int) -> Array:
	var out: Array = []
	var all: Array = _main.battle_log.entries()
	for i in range(start, all.size()):
		out.append(str((all[i] as Dictionary).get("text", "")))
	return out


## Resolve the Healer's activation by its End (the core), then un-mark and re-mark it.
func _re_open(healer: GameUnit) -> bool:
	await E2EBoot.start_activation(_main, healer)
	await _main.radial_menu_controller._toggle_activation({"game_unit": healer})
	await E2EBoot.settle(get_tree(), 8)
	var resolved := healer.is_activated and CoreActivation.resolved_by_core(_main, healer)
	await _main.radial_menu_controller._toggle_activation({"game_unit": healer})   # un-mark
	await E2EBoot.settle(get_tree(), 4)
	var reopened: bool = await E2EBoot.start_activation(_main, healer)
	return resolved and reopened


func _mends(lines: Array) -> int:
	return lines.filter(func(l: String) -> bool: return l.begins_with("Mend: Healer heals")).size()


func _refusals(lines: Array, what: String) -> int:
	return lines.filter(func(l: String) -> bool: return l.begins_with("Healer already activated this round") \
		and l.ends_with("the %s is refused" % what)).size()


func test_hotseat_a_re_opened_activation_cannot_charge_again(timeout := 240000) -> void:
	var t := _table([])
	var start: int = _main.battle_log.entries().size()
	assert_bool(await _re_open(t["healer"])).override_failure_message("the core's End or the re-mark did not happen").is_true()
	var charges := CoreActivation.human_charges
	await SoloHarness.human_charge(_main, t["healer"], t["near"], true)   # Auto: the engine walks the charge
	await E2EBoot.settle(get_tree(), 8)
	var lines := _lines_since(start)
	var text := "\n".join(lines)
	assert_int(CoreActivation.human_charges - charges).override_failure_message("the core charged again\n%s" % text).is_equal(0)
	assert_int(_mends(lines)).override_failure_message("Mend did not heal exactly once\n%s" % text).is_equal(1)
	assert_int(_refusals(lines, "charge")).override_failure_message("no refusal line\n%s" % text).is_equal(1)


func test_hotseat_a_re_opened_activation_cannot_fire_one_split_group_again(timeout := 240000) -> void:
	var t := _table([], 2)
	_weapon(t["healer"], "Cannon", 24)
	var start: int = _main.battle_log.entries().size()
	assert_bool(await _re_open(t["healer"])).override_failure_message("the core's End or the re-mark did not happen").is_true()
	var near_alive: int = (t["near"] as GameUnit).get_alive_count()
	await SoloHarness.split_fire(_main, t["healer"], t["near"], t["foe"], ["Cannon"])   # one group fires: the shot door
	await E2EBoot.settle(get_tree(), 8)
	var lines := _lines_since(start)
	var text := "\n".join(lines)
	assert_int(lines.filter(func(l: String) -> bool: return l.begins_with("Healer fires ")).size()) \
		.override_failure_message("the re-opened activation fired again\n%s" % text).is_equal(0)
	assert_int((t["near"] as GameUnit).get_alive_count()).is_equal(near_alive)
	assert_int(_mends(lines)).override_failure_message("Mend did not heal exactly once\n%s" % text).is_equal(1)
	assert_int(_refusals(lines, "shot")).override_failure_message("no refusal line\n%s" % text).is_equal(1)


func test_hotseat_a_re_opened_activation_cannot_cast_again(timeout := 240000) -> void:
	var spell: Dictionary = SpellsRegistry.entry_for("gf", "battle_brothers", "Protective Dome")
	var t := _table(["Caster(1)"])
	var healer: GameUnit = t["healer"]
	healer.set_caster_points(int(spell["threshold"]))   # the cast spends it all: no token left, so no boost prompt
	var start: int = _main.battle_log.entries().size()
	assert_bool(await _re_open(healer)).override_failure_message("the core's End or the re-mark did not happen").is_true()
	var tokens := healer.casts_current
	await SoloHarness.cast(_main, healer, spell, [healer])
	await E2EBoot.settle(get_tree(), 8)
	var lines := _lines_since(start)
	var text := "\n".join(lines)
	assert_int(lines.filter(func(l: String) -> bool: return l.begins_with("Healer casts ")).size()) \
		.override_failure_message("the re-opened activation cast again\n%s" % text).is_equal(0)
	assert_int(healer.casts_current).override_failure_message("a second token was spent").is_equal(tokens)
	assert_int(_mends(lines)).override_failure_message("Mend did not heal exactly once\n%s" % text).is_equal(1)
	assert_int(_refusals(lines, "spell")).override_failure_message("no refusal line\n%s" % text).is_equal(1)


func test_hotseat_a_re_opened_activation_cannot_fire_a_two_group_split_again(timeout := 240000) -> void:
	var t := _table([], 2)
	_weapon(t["healer"], "Cannon", 24)
	for m in (t["foe"] as GameUnit).models:   # Foe off to the side, out of Near's way: the Cannon group has its own target
		var n: Node3D = (m as ModelInstance).node
		n.global_position = Vector3(n.global_position.z, 0, -10.0 * 0.0254)
	var start: int = _main.battle_log.entries().size()
	assert_bool(await _re_open(t["healer"])).override_failure_message("the core's End or the re-mark did not happen").is_true()
	var alive := [(t["near"] as GameUnit).get_alive_count(), (t["foe"] as GameUnit).get_alive_count()]
	# the door itself, both groups firing (one core call): the prompt reaches it only with both targets in sight
	var refused: bool = await CoreActivation.human_shoot_split(_main, t["healer"], t["near"], t["foe"], ["Cannon"])
	await E2EBoot.settle(get_tree(), 8)
	var lines := _lines_since(start)
	var text := "\n".join(lines)
	assert_bool(refused).override_failure_message("the door handed the split back to the table").is_true()
	assert_int(lines.filter(func(l: String) -> bool: return l.begins_with("Healer fires ")).size()) \
		.override_failure_message("the re-opened activation fired again\n%s" % text).is_equal(0)
	assert_array([(t["near"] as GameUnit).get_alive_count(), (t["foe"] as GameUnit).get_alive_count()]).is_equal(alive)
	assert_int(_mends(lines)).override_failure_message("Mend did not heal exactly once\n%s" % text).is_equal(1)
	assert_int(_refusals(lines, "shot")).override_failure_message("no refusal line\n%s" % text).is_equal(1)


## Every alive model of `att` 6" along +x through the defender line: the player's drop, then the drop door's strike.
func _drop(att: GameUnit) -> void:
	var moves: Array = []
	for m in att.get_alive_models():
		var from: Vector3 = (m as ModelInstance).node.global_position
		var to := Vector3(from.x + 6.0 * 0.0254, from.y, from.z)
		(m as ModelInstance).node.global_position = to
		moves.append({"node": (m as ModelInstance).node, "inches": 6.0, "path": PackedVector2Array([Vector2(from.x, from.z),
			Vector2(to.x, to.z)])})
	att.unit_properties["moved_round"] = _main.opr_army_manager.current_round   # what the drop door stamps
	await CoreActivation.human_strafing(_main, moves)


## Strafing needs no guard of its own: with an open activation the drop door holds the trails (no table strike), and the
## core strikes with the activation's Fire or End, both refused for a re-opened activation. Can fail: drop the End
## door's `_resolved_before` check -> the core strikes a second time.
func test_solo_a_re_opened_strafing_activation_does_not_strike_again(timeout := 240000) -> void:
	SoloHarness.start(_main, [2], 1)
	var gun := {"name": "Strafe Gun", "range_in": 24, "attacks": 2, "count": 10, "rules": ["Crossing Strike"]}
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Att", "models": 10, "x_in": 0.0}, true), gun)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Def", "models": 20, "x_in": 3.0}, true),
		RIFLE.merged({"count": 20}, true))
	foe.is_activated = true
	ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Spare", "x_in": 40.0}, true), {})
	for m in att.models:
		m.node.set_meta("network_id", 901 + att.models.find(m))
		m.node.set_meta("model_instance", m)
	_main.seed_tray_rng(3)
	var start: int = _main.battle_log.entries().size()
	assert_bool(await _main.core_activation_start(att)).override_failure_message("no Start").is_true()
	await _drop(att)
	assert_bool(await CoreActivation.end(_main, att)).override_failure_message("the End stayed open").is_false()
	var alive := foe.get_alive_count()
	var struck := _lines_since(start).filter(func(l: String) -> bool: return l.contains("passes over Def")).size()
	await _main.radial_menu_controller._toggle_activation({"game_unit": att})   # un-mark
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(await _main.core_activation_start(att)).override_failure_message("no re-opened Start").is_true()
	await _drop(att)
	await CoreActivation.end(_main, att)
	await E2EBoot.settle(get_tree(), 8)
	var lines := _lines_since(start)
	var text := "\n".join(lines)
	assert_int(struck).override_failure_message("the first activation did not strike\n%s" % text).is_equal(1)
	assert_int(lines.filter(func(l: String) -> bool: return l.contains("passes over Def")).size()) \
		.override_failure_message("the re-opened activation struck again\n%s" % text).is_equal(1)
	assert_int(foe.get_alive_count()).override_failure_message("the defender lost models again\n%s" % text).is_equal(alive)
