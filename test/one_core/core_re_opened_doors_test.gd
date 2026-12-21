extends GdUnitTestSuite
## PROBE (not for merge): a re-opened activation (the core resolved the End, then un-mark and re-mark) on a hot-seat table,
## then a charge, a declared split shot or a cast. Prints what each door does, so the double run is measured before any
## guard is written.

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


## A two-model Healer (Mend) armed like the split suite's shooter: an OPR unit with a Rifle and a Cannon, 2 attacks each.
func _armed_healer() -> GameUnit:
	var u := E2EBoot.make_unit(_main, 1, "Healer", [Vector3.ZERO, Vector3(0, 0, 1.2 * 0.0254)])
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for wn in ["Rifle", "Cannon"]:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = wn
		w.range_value = 24
		w.attacks = 2
		ws.append(w)
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	u.unit_properties.merge({"special_rules": ["Mend"], "faction_folder": "battle_brothers", "game_system": "gf"}, true)
	_main.opr_army_manager.game_units[u.unit_id] = u
	for m in u.models:
		(m as ModelInstance).node.set_meta("model_instance", m)
	return u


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


func _report(tag: String, t: Dictionary, start: int, extra: String) -> void:
	var lines := _lines_since(start)
	var mends := lines.filter(func(l: String) -> bool: return l.begins_with("Mend: Healer heals")).size()
	print("PROBE %s: mend_lines=%d patient_wounds=%d near_alive=%d foe_alive=%d %s" % [tag, mends,
		(t["patient"] as ModelInstance).wounds_current, (t["near"] as GameUnit).get_alive_count(),
		(t["foe"] as GameUnit).get_alive_count(), extra])
	for l in lines:
		print("PROBE %s line: %s" % [tag, l])


func test_probe_charge_after_a_re_open(timeout := 240000) -> void:
	var t := _table([])
	var start: int = _main.battle_log.entries().size()
	var ok := await _re_open(t["healer"])
	var charges := CoreActivation.human_charges
	var mid: int = _main.battle_log.entries().size()
	await SoloHarness.human_charge(_main, t["healer"], t["near"], true)   # Auto: the engine walks the charge
	await E2EBoot.settle(get_tree(), 8)
	_report("charge", t, start, "re_open=%s charges_delta=%d after_line=%d" % [ok, CoreActivation.human_charges - charges, mid - start])


func test_probe_split_after_a_re_open(timeout := 240000) -> void:
	var t := _table([], 2)
	_weapon(t["healer"], "Cannon", 24)
	var start: int = _main.battle_log.entries().size()
	var ok := await _re_open(t["healer"])
	var mid: int = _main.battle_log.entries().size()
	await SoloHarness.split_fire(_main, t["healer"], t["near"], t["foe"], ["Cannon"])
	await E2EBoot.settle(get_tree(), 8)
	_report("split", t, start, "re_open=%s after_line=%d last_target=%s" % [ok, mid - start, CoreActivation.last_target])


func test_probe_true_split_after_a_re_open(timeout := 240000) -> void:
	var t := _table([])
	(t["healer"] as GameUnit).models[0].is_alive = false   # the plain Healer steps aside: the armed one heals
	_main.opr_army_manager.game_units.erase((t["healer"] as GameUnit).unit_id)
	t["healer"] = _armed_healer()
	for m in (t["foe"] as GameUnit).models:   # Foe off Near's line: the Cannon group has its own target in sight
		(m as ModelInstance).node.global_position += Vector3(0, 0, 8.0 * 0.0254)
	var start: int = _main.battle_log.entries().size()
	var ok := await _re_open(t["healer"])
	var mid: int = _main.battle_log.entries().size()
	await SoloHarness.split_fire(_main, t["healer"], t["near"], t["foe"], ["Cannon"])
	await E2EBoot.settle(get_tree(), 8)
	_report("tsplit", t, start, "re_open=%s after_line=%d last_target=%s" % [ok, mid - start, CoreActivation.last_target])


func test_probe_cast_after_a_re_open(timeout := 240000) -> void:
	var spell: Dictionary = SpellsRegistry.entry_for("gf", "battle_brothers", "Protective Dome")
	var t := _table(["Caster(1)"])
	(t["healer"] as GameUnit).set_caster_points(int(spell["threshold"]))   # the cast spends it all: no boost prompt
	var start: int = _main.battle_log.entries().size()
	var ok := await _re_open(t["healer"])
	var mid: int = _main.battle_log.entries().size()
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, t["healer"], spell, [t["healer"]])
		done[0] = true
	run.call()
	for i in 200:   # up to ~10 s at 20 frames a second
		if done[0]:
			break
		await get_tree().create_timer(0.05).timeout
	var kids: Array = []
	for c in _main.get_children():
		if c is InterferenceDialog or c is PromptCard or c is AcceptDialog or c is Window:
			kids.append("%s:%s" % [c.get_class(), c.name])
	_report("cast", t, start, "re_open=%s after_line=%d done=%s pending=%s dialogs=%s" % [ok, mid - start, done[0],
		CoreActivation.cast_pending(_main, t["healer"]), kids])
