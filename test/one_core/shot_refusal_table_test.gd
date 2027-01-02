extends GdUnitTestSuite
## H1 + H2 table half: the refused shot reads the core's `refusal.guns` rows and words them.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const ShotFacade := preload("res://test/support/shot_facade.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.5,
	"game_system": "gf", "faction_folder": "goblin_reclaimers", "rules": []}
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)


func after_test() -> void:
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	if _main != null:
		CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(player: int, name: String, x_in: float, extra := {}, weapons: Array = []) -> GameUnit:
	var w0: Dictionary = weapons[0] if not weapons.is_empty() else {}
	var g := ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": name, "models": 1, "x_in": x_in}, true)
		.merged(extra, true), w0)
	if weapons.size() > 1 and g.source_data is OPRApiClient.OPRUnit:
		var list: Array[OPRApiClient.OPRWeapon] = []
		for wd in weapons:
			var w := OPRApiClient.OPRWeapon.new()
			w.name = str(wd["name"])
			w.range_value = int(wd["range_in"])
			w.attacks = int(wd["attacks"])
			w.count = int(wd["count"])
			w.special_rules.assign(wd["rules"])
			list.append(w)
		(g.source_data as OPRApiClient.OPRUnit).weapons.assign(list)
	return g


func _guns(v: Dictionary) -> Array:
	return (v.get("refusal", {}) as Dictionary).get("guns", [])


func _shot(att: GameUnit, foe: GameUnit) -> Dictionary:
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	assert_bool(CoreActivation.open_session(_main, att)).override_failure_message("no session").is_true()
	return CoreActivation.shoot_verdict(_main, att, foe)


func test_aircraft_20_with_a_spent_24_gun_names_the_near_gun_first() -> void:
	var rifle := {"name": "Rifle", "range_in": 20, "attacks": 2, "count": 1, "rules": []}
	var missile := {"name": "Missile", "range_in": 24, "attacks": 2, "count": 1, "rules": ["Limited"]}
	var att := _unit(1, "Gunners", 0.0, {}, [rifle, missile])
	var foe := _unit(2, "Foe", 12.0, {"rules": ["Aircraft"]})
	_main.solo_controller.mark_limited_used(att, {"name": "Missile"})
	var v := _shot(att, foe)
	assert_bool(bool(v.get("ok", false))).override_failure_message("the aircraft is out of reach: %s" % [v]).is_false()
	var guns := _guns(v)
	assert_int(guns.size()).override_failure_message("refusal rows: %s" % [v]).is_equal(2)
	var rifle_row: Dictionary = guns.filter(func(g: Dictionary) -> bool: return str(g["weapon"]) == "Rifle")[0]
	assert_str(ShotFacade.target_refusal(_main, att, foe, v)).override_failure_message("sentence").is_equal(
		"no weapon can fire: Rifle is out of range (%.1f\" > %d\", Aircraft -12\"); Missile is used up"
		% [float(rifle_row["distance_in"]), int(float(rifle_row["range_in"]))])
	Harness._free_units(_main, [att, foe])


func test_a_firing_volley_with_a_short_flamer_keeps_its_rows_and_says_nothing() -> void:
	var rifle := {"name": "Rifle", "range_in": 24, "attacks": 2, "count": 1, "rules": []}
	var flamer := {"name": "Flamer", "range_in": 6, "attacks": 2, "count": 1, "rules": []}
	var att := _unit(1, "Gunners", 0.0, {}, [rifle, flamer])
	var foe := _unit(2, "Foe", 12.0)
	var v := _shot(att, foe)
	assert_bool(bool(v.get("ok", false))).override_failure_message("the rifle fires: %s" % [v]).is_true()
	assert_int(_guns(v).size()).override_failure_message("the dropped flamer row: %s" % [v]).is_equal(1)
	assert_str(ShotFacade.target_refusal(_main, att, foe, v)).is_equal("")
	Harness._free_units(_main, [att, foe])


func test_joined_hero_against_aircraft_uses_the_nearest_row() -> void:
	var host := _unit(1, "Host", 0.0, {}, [{"name": "Host Gun", "range_in": 18, "attacks": 2, "count": 1, "rules": []}])
	var hero := _unit(1, "Hero", -2.0, {"rules": ["Hero"]}, [{"name": "Hero Gun", "range_in": 24, "attacks": 2, "count": 1, "rules": []}])
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	var foe := _unit(2, "Foe", 13.0, {"rules": ["Aircraft"]})
	var v := _shot(host, foe)
	assert_bool(bool(v.get("ok", false))).override_failure_message("both are cut by Aircraft: %s" % [v]).is_false()
	var guns := _guns(v)
	assert_int(guns.size()).override_failure_message("host and hero rows: %s" % [v]).is_equal(2)
	var near: Dictionary = guns[0]
	for g in guns:
		if float(g["shortfall_in"]) < float(near["shortfall_in"]): near = g
	assert_str(ShotFacade.target_refusal(_main, host, foe, v)).override_failure_message("sentence").is_equal(
		"out of range (%.1f\" edge to edge > %d\", Aircraft -12\")" % [float(near["distance_in"]), int(float(near["range_in"]))])
	Harness._free_units(_main, [host, hero, foe])


func test_a_missing_number_stays_missing_and_is_never_zero() -> void:
	var att := _unit(1, "Gunners", 0.0, {}, [{"name": "Rifle", "range_in": 12, "attacks": 2, "count": 1, "rules": []}])
	var foe := _unit(2, "Foe", 12.0)
	var one := {"ok": false, "shots": [], "refusal": {"guns": [
		{"weapon": "Rifle", "why": "out of range", "range_in": null, "distance_in": 10.0, "shortfall_in": null, "cut": ""}]}}
	var said: String = ShotFacade.target_refusal(_main, att, foe, one)
	assert_str(said).is_equal("out of range")
	assert_str(said).not_contains("0")
	var mixed := {"ok": false, "shots": [], "refusal": {"guns": [
		{"weapon": "Rifle", "why": "out of range", "range_in": null, "distance_in": null, "shortfall_in": null, "cut": ""},
		{"weapon": "Missile", "why": "Limited: used up", "range_in": null, "distance_in": null, "shortfall_in": null, "cut": ""}]}}
	assert_str(ShotFacade.target_refusal(_main, att, foe, mixed)).is_equal("no weapon can fire: Rifle is out of range; Missile is used up")
	Harness._free_units(_main, [att, foe])


func test_the_cumbersome_sentence_is_added_once_in_a_mixed_refusal() -> void:
	var att := _unit(1, "Gunners", 0.0, {}, [{"name": "Rifle", "range_in": 24, "attacks": 2, "count": 1, "rules": []}])
	var foe := _unit(2, "Foe", 12.0)
	var mixed := {"ok": false, "shots": [], "refusal": {"guns": [
		{"weapon": "Rifle", "why": "Cumbersome: Gunners moved, so it cannot shoot this activation", "range_in": null, "distance_in": null, "shortfall_in": null, "cut": ""},
		{"weapon": "Pistol", "why": "Cumbersome: Gunners moved, so it cannot shoot this activation", "range_in": null, "distance_in": null, "shortfall_in": null, "cut": ""},
		{"weapon": "Mortar", "why": "out of range", "range_in": 6.0, "distance_in": 10.0, "shortfall_in": 4.0, "cut": ""}]}}
	assert_str(ShotFacade.target_refusal(_main, att, foe, mixed)).is_equal(
		"no weapon can fire: Mortar is out of range (10.0\" > 6\"); Cumbersome: Gunners moved, so it cannot shoot this activation")
	Harness._free_units(_main, [att, foe])


func test_a_near_miss_prints_two_decimals_when_one_would_match_the_range() -> void:
	var att := _unit(1, "Gunners", 0.0, {}, [{"name": "Rifle", "range_in": 8, "attacks": 2, "count": 1, "rules": []}])
	var foe := _unit(2, "Foe", 12.0)
	var all_close := {"ok": false, "shots": [], "refusal": {"guns": [
		{"weapon": "Rifle", "why": "out of range", "range_in": 8.0, "distance_in": 8.04, "shortfall_in": 0.04, "cut": ""}]}}
	assert_str(ShotFacade.target_refusal(_main, att, foe, all_close)).is_equal("out of range (8.04\" edge to edge > 8\")")
	var all_far := {"ok": false, "shots": [], "refusal": {"guns": [
		{"weapon": "Rifle", "why": "out of range", "range_in": 8.0, "distance_in": 8.6, "shortfall_in": 0.6, "cut": ""}]}}
	assert_str(ShotFacade.target_refusal(_main, att, foe, all_far)).is_equal("out of range (8.6\" edge to edge > 8\")")
	var mixed_close := {"ok": false, "shots": [], "refusal": {"guns": [
		{"weapon": "Rifle", "why": "out of range", "range_in": 8.0, "distance_in": 8.04, "shortfall_in": 0.04, "cut": ""},
		{"weapon": "Missile", "why": "Limited: used up", "range_in": null, "distance_in": null, "shortfall_in": null, "cut": ""}]}}
	assert_str(ShotFacade.target_refusal(_main, att, foe, mixed_close)).is_equal(
		"no weapon can fire: Rifle is out of range (8.04\" > 8\"); Missile is used up")
	var mixed_far := {"ok": false, "shots": [], "refusal": {"guns": [
		{"weapon": "Rifle", "why": "out of range", "range_in": 8.0, "distance_in": 8.6, "shortfall_in": 0.6, "cut": ""},
		{"weapon": "Missile", "why": "Limited: used up", "range_in": null, "distance_in": null, "shortfall_in": null, "cut": ""}]}}
	assert_str(ShotFacade.target_refusal(_main, att, foe, mixed_far)).is_equal(
		"no weapon can fire: Rifle is out of range (8.6\" > 8\"); Missile is used up")
	Harness._free_units(_main, [att, foe])
