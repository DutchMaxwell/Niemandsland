extends GdUnitTestSuite
## Model-targeted damage spells ("Pick one enemy model ..., resolved as if the target was a unit of [1]"):
## A human caster probes `takedown_model:<caster>:<target>:cast:<seq>`, opens the existing model-pick prompt,
## and resolves all hits on the picked model (including a joined Hero at its own Defense) with zero carry-over.
## An AI caster does not probe and resolves automatically. Online routes the choice to the caster's seat.
## Real: the main scene, NmlCore, `CoreActivation.pending_choices` and `drive`, the owner-choice door, the pick prompt.
## Constructed: the units (ParityTable) and the cast/save dice in the transcript.
## RED before part 2: `pending_choices` emits no `takedown_model:...:cast:` probe, so the pick prompt never opens.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const SIDE := {"quality": 4, "defense": 5, "tough": 1, "z_step_in": 1.5, "game_system": "gf",
	"faction_folder": "alien_hives", "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _lines: Array = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	_main.battle_log.entry_added.disconnect(_tap)
	SoloHarness.instant(_main)
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


## [caster (player `caster_slot`), host (2 models Def 5+), hero (Tough 3 Def 3+ joined to host)].
func _table(caster_slot := 1) -> Array[GameUnit]:
	var def_slot := 3 - caster_slot
	var caster := ParityTable._make_unit(_main, SIDE.merged({"player": caster_slot, "name": "Psyker", "models": 1, "x_in": 0.0,
		"rules": ["Caster(3)"]}, true), {})
	caster.initialize_caster_points()
	caster.casts_current = 3
	var host := ParityTable._make_unit(_main, SIDE.merged({"player": def_slot, "name": "Guard", "models": 2, "x_in": 10.0,
		"defense": 5, "tough": 1}, true), {})
	var hero := ParityTable._make_unit(_main, SIDE.merged({"player": def_slot, "name": "Captain", "models": 1, "x_in": 11.0,
		"defense": 3, "tough": 3, "rules": ["Hero", "Tough(3)"]}, true), {})
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	return [caster, host, hero]


func _cast_transcript(caster: GameUnit, target: GameUnit) -> Array:
	return [
		{"t": "begin"},
		{"t": "intent", "kind": AiDecision.Action.HOLD},
		{"t": "cast", "seq": 0, "caster": caster.unit_id, "spell": "Hive Shriek", "targets": [target.unit_id],
			"base": 4, "threshold": 1, "boost": 0, "interference": 0, "open": false, "pools": [],
			"boost_sources": [], "interference_sources": [], "conduit": "", "conduit_shaken": [], "once": false},
	]


@warning_ignore("unused_parameter")
func test_human_caster_picks_joined_hero_for_model_spell_with_no_carryover(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var units := _table(1)
	var caster: GameUnit = units[0]
	var host: GameUnit = units[1]
	var hero: GameUnit = units[2]
	var transcript := _cast_transcript(caster, host)
	var key := "takedown_model:%s:%s:cast:0" % [caster.unit_id, host.unit_id]
	assert_array(CoreActivation.pending_choices(_main, caster, transcript)).override_failure_message(
		"human cast must probe model pick").contains([key])
	var h := CoreActivation.capture(_main)
	caster.casts_current -= 1   # table spends the cast's threshold before driving the core
	var done := [null]
	var go := func() -> void:
		# Cast roll [4] succeeds; Hive Shriek (2 hits AP(1)) vs Hero Def 3+ -> saves on 4+, [1, 1] wounds Hero 2/3.
		done[0] = await CoreActivation.drive(_main, h, caster, transcript + [{"t": "faces", "faces": [4]}, {"t": "faces", "faces": [1, 1]}], false)
	go.call()
	var clicked := false
	var until := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < until and done[0] == null:
		if not clicked:
			clicked = SoloHarness.click_model_pick(_main, hero, 0)
		await get_tree().process_frame
	assert_bool(clicked).override_failure_message("the model-pick prompt never opened: %s" % [_lines]).is_true()
	assert_bool(done[0] != null).override_failure_message("the cast never finished: %s" % [_lines]).is_true()
	assert_int(host.get_alive_count()).override_failure_message("host must stay untouched: %s" % [_lines]).is_equal(2)
	assert_int(hero.get_alive_count()).override_failure_message("Hero Tough(3) survives 2 wounds: %s" % [_lines]).is_equal(1)
	assert_int(hero.models[0].wounds_current).override_failure_message("Hero must take the 2 wounds").is_equal(1)
	assert_bool(_lines.any(func(l: String) -> bool: return "Hive Shriek" in l and "Captain" in l)) \
		.override_failure_message("log must name the picked Hero: %s" % [_lines]).is_true()
	RosterSweep.free_units(_main, units)


@warning_ignore("unused_parameter")
func test_ai_caster_does_not_probe_model_pick(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var units := _table(2)
	var caster: GameUnit = units[0]
	var host: GameUnit = units[1]
	var key := "takedown_model:%s:%s:cast:0" % [caster.unit_id, host.unit_id]
	assert_array(CoreActivation.pending_choices(_main, caster, _cast_transcript(caster, host))) \
		.override_failure_message("AI caster must not probe a human model pick").not_contains([key])
	RosterSweep.free_units(_main, units)
