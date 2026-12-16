extends GdUnitTestSuite
## The morale and Dangerous doors land an AoF:R regiment's wounds the way they land every other unit's: through the core's
## landings (`CoreActivation.land_step` -> `_land_regiment`, the regiment's pool). Before, the doors sent `land: false`
## for a regiment and the table put the wounds on the pool counter itself, so:
## (a) Split, army books 3.6.1: "When this unit is fully destroyed, you may place a new unit of X fully within 6" of it
##     before removing the last model." A Dangerous wipe of a Split regiment placed no new unit.
## (b) No Retreat, army books 3.6.1: "roll as many dice as the number of wounds it would take to fully destroy it, and for
##     each result of 1-3 the unit takes one wound". The wounds past the regiment's last model never reached its joined
##     Hero (AoF:R advanced rules 3.5.1, Tough: "heroes must be assigned wounds last, even if already wounded"), so the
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


## A two-model AoF:R regiment of the AI with Split(Hatchlings [3]) (the Split fixture of e2e_split_test, as a regiment).
func _split_regiment(tough := false) -> GameUnit:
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
	profile.size = 2
	profile.quality = 4
	profile.defense = 4
	profile.game_system = "aofr"
	profile.base_size_round = 25
	profile.special_rules.assign(["Split(Hatchlings [3])"])
	if tough:
		profile.special_rules.append("Tough(2)")
	var gu := manager.create_runtime_unit({"opr_unit": profile, "faction_folder": "daemons_of_change"},
		2, [Vector3.ZERO, Vector3(0.05, 0, 0)], "fixture")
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
