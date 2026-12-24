extends GdUnitTestSuite
## GF / AoF / GFF / AoFS Core Rules v3.6.1, Dangerous Terrain: the test is due as the models cross the ground (or activate
## in it), so it is rolled BEFORE the player's shot is declared. Otherwise the weapon list (volley card, tracers, Split fire
## offer) is read before that die and comes out empty. Real main scene, real doors; units built by hand.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const Shot := preload("res://test/support/shot_facade.gd")
const INCH := 0.0254
const TEST_LINE := "Dangerous terrain test"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _painted: Dictionary = {}


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)   # physical dice ignore the seed
	_main.seed_tray_rng(7)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0


func after_test() -> void:
	CoreActivation.reset_all(_main)
	Harness._unpaint_cover(_main, _painted)
	GraphicsSettings.combat_stage_hold_s = 2.5
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A unit of `models` with one model-line at `pos`; each weapon is [name, range].
func _unit(pid: int, unit_name: String, pos: Vector3, models: int, weapons: Array) -> GameUnit:
	var positions: Array = []
	for i in models:
		positions.append(pos + Vector3(0.0, 0.0, 0.03 * i))
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for spec in weapons:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = str(spec[0])
		w.range_value = int(spec[1])
		w.attacks = 2
		ws.append(w)
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## The shooter stands in Dangerous terrain with an Advance declared and its activation open: a test is owed.
func _owing_shooter(models: int) -> Array:
	var shooter := _unit(1, "Tank", Vector3.ZERO, models, [["Rifle", 24], ["Pistol", 12]])
	var foe := _unit(2, "Foe", Vector3(8.0 * INCH, 0, 0), 3, [])
	_painted = Harness._paint_cover(_main, shooter, _main.terrain_overlay.TerrainType.DANGEROUS)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	assert_bool(CoreActivation.open_session(_main, shooter)).override_failure_message("no activation session").is_true()
	return [shooter, foe]


func _log_since(since: int) -> String:
	var text := ""
	var entries: Array = _main.battle_log.entries()
	for i in range(since, entries.size()):
		text += str((entries[i] as Dictionary)["text"]) + "\n"
	return text


func _phase_titles() -> Array:
	return _main.combat_stage._phases.map(func(p: Dictionary) -> String: return str(p["title"]))


func _fire(shooter: GameUnit, foe: GameUnit) -> void:
	assert_bool(await CoreActivation.human_shoot(_main, shooter, foe)).override_failure_message("the core did not take the shot").is_true()
	await E2EBoot.settle(get_tree())


func test_the_volley_card_opens_when_a_test_was_owed(timeout := 240000) -> void:
	var pair := _owing_shooter(5)
	var since: int = _main.battle_log.entries().size()
	await _fire(pair[0], pair[1])
	var said := _log_since(since)
	assert_str(said).override_failure_message("fixture: no test was rolled: " + said).contains(TEST_LINE)
	assert_array(_phase_titles()).override_failure_message("no volley card (got %s)" % str(_phase_titles())) \
		.contains(["Declaration", "Rifle"])


func test_split_fire_is_offered_when_a_test_was_owed(timeout := 240000) -> void:
	var pair := _owing_shooter(5)
	var since: int = _main.battle_log.entries().size()
	await Shot.ask_split(_main, pair[0], pair[1])
	assert_array(Shot.split_offer(_main, pair[0], pair[1])).override_failure_message(
		"Split fire offers no weapon: " + _log_since(since)).contains(["Rifle", "Pistol"])
	assert_int(_log_since(since).count(TEST_LINE)).is_equal(1)


func test_a_cancelled_shot_keeps_the_rolled_test_and_the_unit_may_still_fire(timeout := 240000) -> void:
	var pair := _owing_shooter(5)
	var since: int = _main.battle_log.entries().size()
	await Shot.ask_split(_main, pair[0], pair[1])
	await Shot.cancel_shot(_main, pair[0], pair[1])
	var said := _log_since(since)
	assert_int(said.count(TEST_LINE)).override_failure_message("the test was not rolled before the question: " + said).is_equal(1)
	assert_str(said).contains("Shot cancelled — Tank has not acted")
	await _fire(pair[0], pair[1])
	said = _log_since(since)
	assert_int(said.count(TEST_LINE)).override_failure_message("tested twice: " + said).is_equal(1)
	assert_str(said).contains("Tank fires at Foe")


func test_a_shooter_killed_by_its_test_fires_nothing_and_one_line_says_so(timeout := 240000) -> void:
	var pair := _owing_shooter(1)
	var since: int = _main.battle_log.entries().size()
	SoloHarness.instant(_main)   # seeded dice: the physical ones ignore the tray seed
	assert_bool(SkirmishTable.next_dice(_main, [1])).is_true()   # the lone shooter's own test kills it
	await Shot.ask_split(_main, pair[0], pair[1])
	var said := _log_since(since)
	assert_int((pair[0] as GameUnit).get_alive_count()).override_failure_message("the test was not rolled before the shot (or did not kill): " + said).is_equal(0)
	assert_int(said.count("is lost to Dangerous terrain")).override_failure_message(said).is_equal(1)
	assert_str(said).not_contains("Tank fires")
