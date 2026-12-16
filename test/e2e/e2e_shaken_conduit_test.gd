extends GdUnitTestSuite
## NML-936 (BUG B2) / NML-981 — the Spell Conduit sweep that reads `requires_not_shaken` and measures its
## 12" base edge to base edge. It reads `SoloController.caster_conduit`, the function every cast input still
## goes through (the cast itself is a vehicle only; retargeted here from the deleted table resolver,
## one-core-cast D4/D5). Registry data comes from the same RulesRegistry._cache injection pattern
## test/rules_registry_test.gd's _inject_gf_map uses.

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
	SoloHarness.start(_main, [2])   # plan 2.2: no implicit NACHTMAHR — this table designates player 2 explicitly
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)   # instant, non-physics dice — see e2e_defense_log_labels_test.gd


func after_test() -> void:
	RulesRegistry.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A caster (pid 1) and a SHAKEN conduit (pid 1) 6" apart — well inside the rule's 12" range — both registered
## in opr_army_manager.game_units (the sweep reads get_game_units_for_player, not a scene walk).
func _caster_and_shaken_conduit() -> Dictionary:
	var caster := E2EBoot.make_unit(_main, 1, "Caster", [Vector3.ZERO])
	caster.unit_properties["game_system"] = "gf"
	caster.unit_properties["faction_folder"] = "testfac"
	_main.opr_army_manager.game_units[caster.unit_id] = caster
	var conduit := E2EBoot.make_unit(_main, 1, "Conduit", [Vector3(6.0 * INCH, 0, 0)])
	conduit.unit_properties["game_system"] = "gf"
	conduit.unit_properties["faction_folder"] = "testfac"
	conduit.unit_properties["special_rules"] = ["Spell Conduit"]
	conduit.is_shaken = true
	_main.opr_army_manager.game_units[conduit.unit_id] = conduit
	return {"caster": caster, "conduit": conduit}


func _inject_shaken_conduit_map(requires_not_shaken: bool) -> void:
	RulesRegistry.reset_cache()
	RulesRegistry._cache["gf"] = {"factions": {"testfac": {
		"Spell Conduit": {"primitive": "Spell Conduit",
			"params": {"casting_mod": 1, "range_in": 12.0, "requires_not_shaken": requires_not_shaken}},
	}}, "common": {}}


## NML-936: the rule's own param decides. With `requires_not_shaken: false` the Shaken conduit still relays
## (mod 1, named as the conduit); with `true` it is named in `shaken` and no unit relays.
func test_a_shaken_spell_conduit_follows_its_own_param(timeout := 240000) -> void:
	_inject_shaken_conduit_map(false)
	var fixture := _caster_and_shaken_conduit()
	var out: Dictionary = _main.solo_controller.caster_conduit(fixture["caster"])
	assert_int(int(out.get("mod", 0))).override_failure_message("requires_not_shaken: false must still relay: %s" % str(out)).is_equal(1)
	assert_bool(out.get("unit") == fixture["conduit"]).override_failure_message("the conduit is not named: %s" % str(out)).is_true()
	_inject_shaken_conduit_map(true)
	var out2: Dictionary = _main.solo_controller.caster_conduit(fixture["caster"])
	assert_bool(out2.get("unit") == null).override_failure_message("requires_not_shaken: true must not relay: %s" % str(out2)).is_true()
	assert_int((out2.get("shaken", []) as Array).size()).is_equal(1)
	await E2EBoot.settle(get_tree())


## NML-981 — the 12" is measured base edge to base edge (nearest models). Two 60 mm bases 13" apart at the
## CENTRES stand ~10.6" apart at the EDGES — in range by the book; 15" at the centres (~12.6" at the edges)
## stays out.
func _caster_and_wide_conduit(centre_gap_in: float) -> GameUnit:
	var caster := E2EBoot.make_unit(_main, 1, "Caster", [Vector3.ZERO])
	caster.unit_properties["game_system"] = "gf"
	caster.unit_properties["faction_folder"] = "testfac"
	caster.unit_properties["base_size_round"] = 60
	_main.opr_army_manager.game_units[caster.unit_id] = caster
	var conduit := E2EBoot.make_unit(_main, 1, "Conduit", [Vector3(centre_gap_in * INCH, 0, 0)])
	conduit.unit_properties["game_system"] = "gf"
	conduit.unit_properties["faction_folder"] = "testfac"
	conduit.unit_properties["base_size_round"] = 60
	conduit.unit_properties["special_rules"] = ["Spell Conduit"]
	_main.opr_army_manager.game_units[conduit.unit_id] = conduit
	return caster


func test_a_wide_based_conduit_at_13in_centres_gives_the_plus_one(timeout := 240000) -> void:
	_inject_shaken_conduit_map(true)
	var out: Dictionary = _main.solo_controller.caster_conduit(_caster_and_wide_conduit(13.0))
	assert_int(int(out.get("mod", 0))).override_failure_message(
		"NML-981 — 60 mm pair, 13\" at the centres = ~10.6\" at the edges: IN range by the book: %s" % str(out)).is_equal(1)
	await E2EBoot.settle(get_tree())


func test_a_pair_beyond_12in_at_the_edges_stays_out_of_range(timeout := 240000) -> void:
	_inject_shaken_conduit_map(true)
	var out: Dictionary = _main.solo_controller.caster_conduit(_caster_and_wide_conduit(15.0))
	assert_int(int(out.get("mod", 0))).override_failure_message(
		"NML-981 — 15\" at the centres = ~12.6\" at the edges: OUT of range: %s" % str(out)).is_equal(0)
	assert_bool(out.get("unit") == null).is_true()
	await E2EBoot.settle(get_tree())


func test_ordered_shaken_sources_stop_at_the_first_ready_conduit(timeout := 240000) -> void:
	_inject_shaken_conduit_map(true)
	var fixture := _caster_and_shaken_conduit()
	var caster: GameUnit = fixture.caster
	var units: Array[GameUnit] = [fixture.conduit]
	for name in ["Second", "Ready", "Later"]:
		var other := E2EBoot.make_unit(_main, 1, name, [Vector3(0, 0, units.size() * INCH)])
		other.unit_properties.merge({"game_system": "gf", "faction_folder": "testfac", "special_rules": ["Spell Conduit"]}, true)
		other.is_shaken = name != "Ready"
		_main.opr_army_manager.game_units[other.unit_id] = other
		units.append(other)
	var solo: SoloController = _main.solo_controller
	var result := solo.caster_conduit(caster)
	assert_bool(result.get("unit") == units[2]).is_true()
	assert_array(result.shaken.map(func(entry): return entry.unit)).is_equal([units[0], units[1]])
	assert_int(result.get("mod", 0)).is_equal(1)
	assert_int(solo.caster_cast_target(caster)).is_equal(3)
	_inject_shaken_conduit_map(false)
	result = solo.caster_conduit(caster)
	assert_bool(result.get("unit") == units[0]).is_true()
	assert_array(result.shaken).is_empty()
	await E2EBoot.settle(get_tree())
