extends GdUnitTestSuite
## A volley NAMED at a joined Hero hits its host's unit from the core's EPOCH_181_JOINED_HERO_TARGET_HOST (acceptance
## defect nml-6bqq). GF / AoF Advanced Rulebook v3.6.0 p.14 (Hero: a joined Hero is part of the unit) and p.15 (Tough:
## Heroes are assigned wounds last). The table sends the Hero's own key when the target is the Hero (the AI's pick, or a
## click on the Hero's model), and it never stamps the `hero_last` header knob, so below 181 the Hero took every hit alone.
## Real: the main scene, NmlCore, `CoreActivation.capture` and `drive`, the battle log.
## Constructed: the units (ParityTable) and the hit dice in the transcript; AP(4) leaves a save only on a natural 6.
## RED (on main, epoch 180): the wounds land on the Hero and the host keeps its three models.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.5, "game_system": "gf",
	"faction_folder": "battle_brothers", "rules": []}
const JOINED_HERO_TARGET_HOST_EPOCH := 181   # the core's EPOCH_181_JOINED_HERO_TARGET_HOST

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
	SoloHarness.instant(_main)
	_main.seed_tray_rng(7)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	_main.battle_log.entry_added.disconnect(_tap)
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = _epoch_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


## [rifles (human, two AP(4) shots), guard (AI host, three models), captain (AI Hero, Tough(3), joined to the guard)].
func _table() -> Array[GameUnit]:
	var rifles := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Rifles", "models": 1, "x_in": 0.0}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 2, "count": 1, "rules": ["AP(4)"]})
	var guard := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Guard", "models": 3, "x_in": 12.0}, true), {})
	var captain := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Captain", "models": 1, "x_in": 13.0,
		"tough": 3, "rules": ["Hero", "Tough(3)"]}, true), {})
	EquipmentDistributor.attach_hero_to_unit(captain, guard)
	return [rifles, guard, captain]


## Fires the rifles at the CAPTAIN's own key at `epoch`; both dice hit. Returns [guard alive, captain wounds left].
func _volley_at_the_hero(epoch: int) -> Array:
	AiActRecorder.rules_epoch = epoch
	var units := _table()
	var rifles: GameUnit = units[0]
	var guard: GameUnit = units[1]
	var captain: GameUnit = units[2]
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": captain.unit_id},
		{"t": "faces", "faces": [6, 6]}]
	var h := CoreActivation.capture(_main)
	var done: Variant = await CoreActivation.drive(_main, h, rifles, intent, false)
	assert_bool(done != null).override_failure_message("the volley never finished: %s" % [_lines]).is_true()
	var out := [guard.get_alive_count(), captain.models[0].wounds_current if captain.get_alive_count() > 0 else 0]
	RosterSweep.free_units(_main, units)
	return out


@warning_ignore('unused_parameter')
func test_a_volley_named_at_a_joined_hero_hits_the_host_from_epoch_181(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	assert_int(AiActRecorder.rules_epoch).is_greater_equal(JOINED_HERO_TARGET_HOST_EPOCH)
	var got := await _volley_at_the_hero(JOINED_HERO_TARGET_HOST_EPOCH)
	assert_bool(got[0] < 3 and got[1] == 3).override_failure_message(
		"the Hero was hit before its unit (guard alive, captain wounds): %s / %s" % [got, _lines]).is_true()
	var named: Array = _lines.filter(func(l: String) -> bool: return l.begins_with("Hero: Captain is part of Guard"))
	assert_array(named).override_failure_message("no Hero line names the redirect: %s" % [_lines]).is_not_empty()


@warning_ignore('unused_parameter')
func test_a_volley_named_at_a_joined_hero_stays_on_the_hero_at_epoch_180(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var got := await _volley_at_the_hero(JOINED_HERO_TARGET_HOST_EPOCH - 1)
	assert_bool(got[0] == 3 and got[1] < 3).override_failure_message(
		"a recorded 180 game must replay as recorded (the Hero alone): %s / %s" % [got, _lines]).is_true()
	var named: Array = _lines.filter(func(l: String) -> bool: return l.begins_with("Hero: Captain is part of Guard"))
	assert_array(named).override_failure_message("a 181 line leaked into 180: %s" % [_lines]).is_empty()
