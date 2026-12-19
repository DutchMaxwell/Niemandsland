extends GdUnitTestSuite
## A human Takedown shot at a ONE-model host with a joined Hero asks the shooter's pick (GF Advanced Rules v3.6.0,
## Takedown: "pick any model in the target unit"; the core's `takedown_choice` lists the host's slot and `hero:<key>`).
## The table probes the shot's Takedown pick for every Takedown shooter and the core decides whether 2+ options exist;
## before, the table counted the HOST's living models and never probed here, so the Hero could not be picked at all.
## Real: the main scene, NmlCore, `CoreActivation.pending_choices` and `drive`, the owner-choice door, the pick prompt.
## Constructed: the units (ParityTable) and the hit die in the transcript.
## RED (on main): no `takedown_model` probe for the one-model host, so the prompt never opens and the host is hit.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.5, "game_system": "gf",
	"faction_folder": "battle_brothers", "rules": []}
const TAKEDOWN_HERO_EPOCH := 180   # the core's EPOCH_180_TAKEDOWN_HERO

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int
var _lines: Array = []


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, false)   # the pick prompt waits for the click, as on the table
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	assert_int(AiActRecorder.rules_epoch).is_greater_equal(TAKEDOWN_HERO_EPOCH)
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	_main.battle_log.entry_added.disconnect(_tap)
	SoloHarness.instant(_main)
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = _epoch_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


## [sniper (human, one Takedown rifle), host (AI, one model), hero (AI, joined to the host)].
func _table() -> Array[GameUnit]:
	var sniper := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Sniper", "models": 1, "x_in": 0.0}, true),
		{"name": "Long Rifle", "range_in": 30, "attacks": 1, "count": 1, "rules": ["Takedown"]})
	var host := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Guard", "models": 1, "x_in": 12.0}, true), {})
	var hero := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Captain", "models": 1, "x_in": 13.0,
		"rules": ["Hero"]}, true), {})
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	return [sniper, host, hero]


@warning_ignore('unused_parameter')
func test_a_one_model_host_with_a_joined_hero_asks_the_pick_and_the_hero_click_lands(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var units := _table()
	var sniper: GameUnit = units[0]
	var host: GameUnit = units[1]
	var hero: GameUnit = units[2]
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": host.unit_id}]
	var key := "takedown_model:%s:%s" % [sniper.unit_id, host.unit_id]
	assert_array(CoreActivation.pending_choices(_main, sniper, intent)).override_failure_message(
		"the seam never probes the one-model host's pick").contains([key])
	var h := CoreActivation.capture(_main)
	var done := [null]
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_main, h, sniper, intent + [{"t": "faces", "faces": [6]}], false)
	go.call()
	var clicked := false
	var until := Time.get_ticks_msec() + 20000   # a time budget: the prompt waits on real-time pacing, not on frames
	while Time.get_ticks_msec() < until and done[0] == null:
		if not clicked:
			clicked = SoloHarness.click_model_pick(_main, hero, 0)
		await get_tree().process_frame
	assert_bool(clicked).override_failure_message("the pick prompt never opened: %s" % [_lines]).is_true()
	assert_bool(done[0] != null).override_failure_message("the activation never finished: %s" % [_lines]).is_true()
	var picks: Array = _lines.filter(func(l: String) -> bool: return l.contains("Takedown") and l.contains("Captain"))
	assert_array(picks).override_failure_message("no Takedown line names the Hero: %s" % [_lines]).is_not_empty()
	RosterSweep.free_units(_main, units)
