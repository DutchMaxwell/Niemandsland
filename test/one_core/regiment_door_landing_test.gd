extends GdUnitTestSuite
## The morale and Dangerous doors land an AoF:R regiment's wounds the way they land every other unit's: through the core's
## landings (`CoreActivation.land_step` -> `_land_regiment`, the regiment's pool). Before, the doors sent `land: false`
## for a regiment and the table put the wounds on the pool counter itself, so:
## (a) Split, army books 3.6.1: a destroyed unit may place a new unit of X fully within 6" of it
##     before the last model is removed. A Dangerous wipe of a Split regiment placed no new unit.
## (b) No Retreat, army books 3.6.1: roll one die per wound needed to destroy the unit; each 1-3
##     deals one wound. Wounds past the regiment's last model never reached its joined
##     Hero (AoF:R advanced rules 3.5.1, Tough: heroes take wounds last, even if already wounded), so the
##     Hero stood alone after the unit died.
## Real: the main scene, NmlCore, the two doors, the regiment tray. Constructed: the units; the tray dice are seeded.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The tray's next dice are `want`, in order (the first seed whose stream starts with them).
func _seed_faces(want: Array) -> void:
	for cand in range(20000):
		var rng := RandomNumberGenerator.new()
		rng.seed = cand
		var ok := true
		for w in want:
			if rng.randi_range(1, 6) != int(w):
				ok = false
				break
		if ok:
			_main.seed_tray_rng(cand)
			return
	fail("no seed for faces %s" % str(want))


func _form(gu: GameUnit) -> Regiment:
	gu.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	return _main.opr_army_manager.form_regiment(gu)


## An AoF:R regiment of the AI with Split(Hatchlings [3]) (the Split fixture of e2e_split_test, as a regiment).
func _split_regiment(tough := false, models := 2) -> GameUnit:
	var manager: OPRArmyManager = _main.opr_army_manager
	var army := OPRApiClient.OPRArmy.new()
	army.army_id = "split_fixture"
	army.game_system_abbrev = "aofr"
	army.faction_folder = "daemons_of_change"
	manager.armies[2] = army
	manager.api_client._army_books[army.army_id] = {"units": [{"id": "hatchlings",
		"name": "Hatchlings", "size": 3, "quality": 5, "defense": 5, "specialRules": [],
		"equipment": [{"name": "Claws", "range": 0, "attacks": 1}]}]}
	var profile := OPRApiClient.OPRUnit.new()
	profile.name = "Carrier"
	profile.size = models
	profile.quality = 4
	profile.defense = 4
	profile.game_system = "aofr"
	profile.base_size_round = 25
	profile.special_rules.assign(["Split(Hatchlings [3])"])
	if tough:
		profile.special_rules.append("Tough(2)")
	var spots: Array[Vector3] = []
	for i in models:
		spots.append(Vector3(0.05 * i, 0, 0))
	var gu := manager.create_runtime_unit({"opr_unit": profile, "faction_folder": "daemons_of_change"},
		2, spots, "fixture")
	_form(gu)
	return gu


func test_a_nonlethal_hit_on_the_last_model_does_not_split(timeout := 120000) -> void:
	var gu := _split_regiment(true)
	SoloHarness.pooled_wounds(_main, gu, 2)
	assert_int(gu.get_alive_count()).is_equal(1)
	var last := gu.get_alive_models()[0] as ModelInstance
	assert_int(last.wounds_current).is_equal(2)
	_seed_faces([1])
	var r: Dictionary = await CoreActivation.run_dangerous(_main, gu, 1)
	assert_str(str(r.get("step", ""))).is_equal("done")
	assert_int(last.wounds_current).is_equal(1)
	assert_int(gu.get_alive_count()).is_equal(1)
	assert_array(_main.opr_army_manager.get_all_game_units()).has_size(1)


func test_a_dangerous_wipe_of_a_split_regiment_splits(timeout := 120000) -> void:
	var gu := _split_regiment()
	assert_bool(_main.opr_army_manager.regiments.has(gu.unit_id)).is_true()
	var observed: Array = []   # the carrier's living models when the new unit is placed: the last one stays (`_land_regiment`)
	_main.opr_army_manager.runtime_unit_created.connect(func(_unit: GameUnit, origin: String) -> void:
		if origin == "split":
			observed.append(gu.get_alive_count()))
	_seed_faces([1, 1])
	var r: Dictionary = await CoreActivation.run_dangerous(_main, gu, 2)
	assert_str(str(r.get("step", ""))).override_failure_message("the Dangerous door did not finish: %s" % r).is_equal("done")
	assert_int(gu.get_alive_count()).override_failure_message("the Dangerous dice did not wipe the regiment").is_equal(0)
	var spawned: Array = _main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return str(u.unit_properties.get("origin", "")) == "split")
	assert_array(spawned).override_failure_message("a Split regiment wiped by Dangerous terrain placed no new unit").has_size(1)
	assert_array(observed).override_failure_message("Split must place before the last model leaves").contains_exactly([1])


func test_no_retreat_self_wounds_of_a_regiment_reach_its_joined_hero(timeout := 120000) -> void:
	# Vampiric Undead field No Retreat in the AoF:R rules registry (the core reads the rule only where the registry has it).
	var side := {"game_system": "aofr", "faction_folder": "vampiric_undead", "defense": 5, "tough": 1, "z_step_in": 1.0}
	var gu := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Block", "quality": 5, "models": 4,
		"x_in": 12.0, "rules": ["No Retreat"]}, true), {})
	var reg := _form(gu)
	var hero := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Captain", "quality": 5, "models": 1,
		"x_in": 14.0, "rules": ["Hero", "No Retreat"]}, true), {})
	hero.unit_properties["attached_to"] = gu
	gu.unit_properties["attached_heroes"] = [hero]
	var snap: Array = SoloHarness.morale_snapshot(_main, gu)   # the door's snapshot counts the joined Hero (C12)
	var alive_before: int = snap[0]
	var wounds_before: int = snap[1]
	_main.opr_army_manager.apply_regiment_wounds(reg, 3)   # Dangerous terrain took the back rows: 2 of 5 left with the Hero
	assert_int(gu.get_alive_count()).is_equal(1)
	# Morale 2 vs 5+ fails; No Retreat passes it and rolls one die per wound left (1 model + the Hero): 1 1.
	_seed_faces([2, 1, 1])
	var r: Dictionary = await CoreActivation.run_wound_morale(_main, gu, alive_before, wounds_before, {"cause": "Dangerous terrain"})
	assert_str(str(r.get("step", ""))).override_failure_message("the morale door did not finish: %s" % r).is_equal("done")
	assert_int(int(r.get("self_wounds", 0))).override_failure_message("No Retreat rolled %s" % r).is_equal(2)
	assert_int(gu.get_alive_count()).override_failure_message("the regiment kept models").is_equal(0)
	assert_int(hero.get_alive_count()).override_failure_message(
		"the second self-wound never reached the joined Hero (it takes wounds last, not none)").is_equal(0)


## GF 3.6.1 p. 1 Shooting (each wound removes one model), p. 2 Hero (a joined Hero is part of the unit) and
## Daemons of Change, Split ("before removing the last model"): the live landing and the core answer on one input.
class RegimentProbe extends "res://scripts/main.gd":
	var offers: Array = []

	func _solo_create_rule_unit(carrier: GameUnit, _anchor: ModelInstance, _raw: String,
			_reach_in: float, _origin: String, pooled_casualty := false) -> bool:
		offers.append([carrier.get_alive_count(), pooled_casualty])
		return false

	func watch_regiment_wounds() -> void:
		opr_army_manager.regiment_wounds_applied.connect(_on_battle_log_regiment_wounds)

	func unwatch_regiment_wounds() -> void:
		opr_army_manager.regiment_wounds_applied.disconnect(_on_battle_log_regiment_wounds)


func _landing_case(probe: RegimentProbe, gu: GameUnit, models: Array, all_start := false) -> Dictionary:
	var reg: Regiment = probe.opr_army_manager.regiments[gu.unit_id]
	var start_models: Array = []
	for m in (gu.models if all_start else gu.get_alive_models()):
		start_models.append({"model": m, "at": (m as ModelInstance).node.global_position})
	var alive: Array = gu.get_alive_models()
	var pool_left := 0
	for m in alive:
		pool_left += (m as ModelInstance).wounds_current
	var core_w := PackedInt64Array()
	for e in start_models:
		core_w.append(int((e["model"] as ModelInstance).wounds_current))
	var taken := int(reg.wounds_taken)
	var joined: int = SoloController.combined_alive(gu)
	var split_rule := bool(RulesRegistry.unit_rule_active(gu, "Split"))
	var applied: Array = []
	var running := [taken]
	var record := func(_name: String, delta: int, _remaining: int, _pool: int) -> void:
		running[0] += delta
		applied.append(running[0])
	probe.opr_army_manager.regiment_wounds_applied.connect(record)
	probe.offers.clear()
	var done := {}
	await CoreActivation.land_step(probe, gu, [{"unit": gu.unit_id, "models": models,
		"loss_line": false, "moved_to": []}], start_models, done)
	probe.opr_army_manager.regiment_wounds_applied.disconnect(record)
	var answer: Dictionary = CoreActivation.rules_core().regiment_split_wound(
		core_w, models, taken, pool_left, alive.size(), joined, split_rule)
	var pool := Regiment.pool_max(gu.models.map(func(m: ModelInstance) -> int: return maxi(m.wounds_max, 1)))
	return {"answer": answer, "applied": applied, "offers": probe.offers.duplicate(),
		"final": int(reg.wounds_taken), "pool": pool, "core_w": done.get("regw:%s" % gu.unit_id, [])}


func _check_landing(name: String, got: Dictionary, want: Array, applied: Array, offers: int) -> void:
	var a: Dictionary = got["answer"]
	var why := "%s: %s" % [name, got]
	assert_int(int(a.landed)).override_failure_message(why).is_equal(int(want[0]))
	assert_bool(bool(a.lethal)).override_failure_message(why).is_equal(bool(want[1]))
	assert_bool(bool(a.check_split)).override_failure_message(why).is_equal(bool(want[2]))
	assert_int(int(a.keep_wounds)).override_failure_message(why).is_equal(int(want[3]))
	assert_int(int(a.final_taken)).override_failure_message(why).is_equal(int(want[4]))
	assert_array(got["applied"]).override_failure_message(why).is_equal(applied)
	assert_int(got["offers"].size()).override_failure_message(why).is_equal(offers)
	assert_int(int(got["final"])).override_failure_message(why) \
		.is_equal(clampi(int(a.final_taken), 0, int(got["pool"])))
	assert_array(Array(a.core_w)).override_failure_message(why).is_equal(got["core_w"])


func test_regiment_split_wound_matches_the_live_landing() -> void:
	var core := CoreActivation.rules_core()
	assert_bool(core.has_method("regiment_split_wound")).override_failure_message(
		"NmlCore.regiment_split_wound is missing").is_true()
	if not core.has_method("regiment_split_wound"):
		return
	var probe := auto_free(RegimentProbe.new()) as RegimentProbe
	probe.opr_army_manager = _main.opr_army_manager
	var dead := func(slot: int) -> Dictionary: return {"slot": slot, "dead": true, "wounds_left": 0}
	var gu := _split_regiment()
	_check_landing("pool just short", await _landing_case(probe, gu, [dead.call(0)]), [1, false, false, -1, 1], [1], 0)
	gu = _split_regiment()
	var wipe := await _landing_case(probe, gu, [dead.call(0), dead.call(1)])
	_check_landing("exact wipe", wipe, [2, true, true, 1, 2], [1, 2], 1)
	assert_array(wipe["offers"]).is_equal([[1, true]])
	gu = _split_regiment(false, 3)
	gu.models[2].is_alive = false   # it had left before: the block loses two now, not three
	_check_landing("overkill", await _landing_case(probe, gu, [dead.call(0), dead.call(1), dead.call(2)], true),
		[3, true, true, 1, 3], [1, 2], 1)
	gu = _split_regiment()
	_check_landing("duplicate slot", await _landing_case(probe, gu, [dead.call(0), dead.call(0)]),
		[1, false, false, -1, 1], [1], 0)


## A block's last figure waits for the place of its Split, one wound before its end, when the link breaks. The attack goes on: the Split is
## offered again, and the block ends with its whole count.
func test_a_split_is_offered_again_after_a_cut() -> void:
	var probe := auto_free(RegimentProbe.new()) as RegimentProbe
	probe.opr_army_manager = _main.opr_army_manager
	var gu := _split_regiment(true)
	var reg: Regiment = probe.opr_army_manager.regiments[gu.unit_id]
	var start := gu.models.map(func(m: ModelInstance) -> Dictionary: return {"model": m, "at": m.node.global_position})
	probe.opr_army_manager.apply_regiment_wounds(reg, 3)
	assert_int(gu.get_alive_count()).override_failure_message("fixture").is_equal(1)
	await CoreActivation.land_step(probe, gu, [{"unit": gu.unit_id, "loss_line": false, "moved_to": [], "models": [0, 1].map(func(i: int) -> Dictionary:
		return {"slot": i, "dead": true, "wounds_left": 0})}], start, {"again": true, "regw:%s" % gu.unit_id: [2, 2]})
	assert_array(probe.offers).is_equal([[1, true]])
	assert_int(int(reg.wounds_taken)).is_equal(4)
	assert_int(gu.get_alive_count()).is_equal(0)


## The live landing takes its Split verdict from the rules core; no GDScript landing loop decides it.
func test_live_regiment_landing_takes_the_split_verdict_from_the_rules_core() -> void:
	var body := FileAccess.get_file_as_string("res://scripts/solo/core_activation.gd") \
		.get_slice("\nstatic func _land_regiment(", 1).get_slice("\nstatic func ", 0)
	assert_bool(body.contains("rules_core().regiment_split_wound(")) \
		.override_failure_message("the live regiment landing still derives the Split verdict in GDScript").is_true()
	assert_bool(body.contains("landed +=") or body.contains("var lethal :=") \
		or body.contains("core_w[slot] = now")) \
		.override_failure_message("the old GDScript landing ruling is still in _land_regiment").is_false()


## The caller witness tape: back-row losses, final wound pool, one creation, quiet loss line and no repeated delta.
func test_live_regiment_landing_keeps_the_witness_tape() -> void:
	var probe := auto_free(RegimentProbe.new()) as RegimentProbe
	var log := BattleLog.new()
	add_child(log)
	auto_free(log)
	probe.opr_army_manager = _main.opr_army_manager
	probe.battle_log = log
	probe.watch_regiment_wounds()
	var gu := _split_regiment(false, 3)
	var reg: Regiment = probe.opr_army_manager.regiments[gu.unit_id]
	var start_models: Array = []
	for m in gu.get_alive_models():
		start_models.append({"model": m, "at": (m as ModelInstance).node.global_position})
	var dead := func(slot: int) -> Dictionary: return {"slot": slot, "dead": true, "wounds_left": 0}
	var entry := {"unit": gu.unit_id, "models": [dead.call(0), dead.call(1), dead.call(2)],
		"loss_line": true, "moved_to": []}
	var done := {}
	var applied: Array = []
	var running := [0]
	var record := func(_name: String, delta: int, _remaining: int, _pool: int) -> void:
		running[0] += delta
		applied.append(running[0])
	probe.opr_army_manager.regiment_wounds_applied.connect(record)
	var said: Array = []
	var tap := func(e: Dictionary) -> void: said.append(str(e["text"]))
	probe.battle_log.entry_added.connect(tap)
	probe.offers.clear()
	await CoreActivation.land_step(probe, gu, [entry], start_models, done)
	await CoreActivation.land_step(probe, gu, [entry], start_models, done)
	probe.opr_army_manager.regiment_wounds_applied.disconnect(record)
	probe.battle_log.entry_added.disconnect(tap)
	probe.unwatch_regiment_wounds()
	assert_array(applied).override_failure_message("anchor then final wound, no repeated delta").is_equal([2, 3])
	assert_int(int(reg.wounds_taken)).override_failure_message("the final wound pool").is_equal(3)
	assert_int(gu.get_alive_count()).override_failure_message("the back row left the tray").is_equal(0)
	assert_array(probe.offers).override_failure_message("one creation before the last model leaves") \
		.is_equal([[1, true]])
	assert_array(said.filter(func(l: String) -> bool: return l.contains(gu.get_name()))) \
		.override_failure_message("the core's loss line stays quiet").is_empty()
