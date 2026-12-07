extends GdUnitTestSuite
## AI-G4 row F-H1a (rules 3.6, EPOCH_73_V36): the recorder names the LEG of every tray roll.
##
## The table's activation is [movement] -> dangerous-terrain test -> spell cast -> volley. The core prices a
## cast as an expectation and rolls no cast die, so the replay gates CUT the cast and spell legs. The cast-leg
## half of this suite drove the table's deleted `_solo_resolve_ai_casts` (one-core-cast D4/D5) and went with it;
## the `pre` block it asserted is written by `CoreActivation._cast_leg_end` (`_solo_record_pre_leg`) and pinned in
## `test/one_core/cast_door_test.gd` (each `_run` returns the `pre` lines the door wrote). Until now they found the legs by
## re-parsing the battle log. From EPOCH_73_V36 dice.jsonl stamps `leg` (cast / spell / dangerous /
## main) on every roll, and acts.jsonl gets a `kind:"pre"` line joined by `act` (the act line itself is
## flushed before the activation runs) with the units the cast leg changed: {uid: {alive, shaken}}.
## Below 73 nothing is written, byte-identical. Every test drives the live resolvers over main.tscn.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const _DUMP_DIR := "user://g4_h1a_test_tmp"

var _runner: GdUnitSceneRunner
var _main: Node
var _roots: Array
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	Boot.arm_harness_mode()
	_roots = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	DirAccess.make_dir_recursive_absolute(_DUMP_DIR)
	# Both recorders cache their env check + stream in statics — reset per test (the idiom of
	# e2e_dice_recorder_roll_kind_test.gd and ai_planner_act_recorder_test.gd).
	AiDiceRecorder._checked = false
	AiDiceRecorder._stream = null
	AiDiceRecorder._count = 0
	AiActRecorder._checked = false
	AiActRecorder._stream = null
	AiActRecorder._header_written = false
	AiActRecorder._count = 0
	OS.set_environment("NML_DICE_DUMP", ProjectSettings.globalize_path(_DUMP_DIR))
	OS.set_environment("NML_ACT_DUMP", ProjectSettings.globalize_path(_DUMP_DIR))


func after_test() -> void:
	AiDiceRecorder.close()
	AiActRecorder.close()
	OS.set_environment("NML_DICE_DUMP", "")
	OS.set_environment("NML_ACT_DUMP", "")
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests - restore
	var d := DirAccess.open(_DUMP_DIR)
	if d != null:
		for f in d.get_files():
			d.remove(f)
	DirAccess.remove_absolute(_DUMP_DIR)
	Boot.free_stray_root_nodes(get_tree(), _roots)
	_main = null
	_runner = null


func _lines(file: String) -> Array:
	var out: Array = []
	var f := FileAccess.open(_DUMP_DIR.path_join(file), FileAccess.READ)
	if f == null:
		return out
	while not f.eof_reached():
		var line := f.get_line()
		if line != "":
			out.append(JSON.parse_string(line))
	f.close()
	return out


func _legs() -> Array:
	var legs: Array = []
	for rec in _lines("dice.jsonl"):
		legs.append(str((rec as Dictionary).get("leg", "<none>")))
	return legs


func _foe() -> GameUnit:
	var positions: Array = []
	for i in range(5):
		positions.append(Vector3(6.0 * INCH, 0, 0.03 * i))
	var u := Boot.make_unit(_main, 2, "Brutes", positions)
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = []
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	for m in u.models:
		(m as ModelInstance).wounds_max = 1
		(m as ModelInstance).wounds_current = 1
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func test_a_dangerous_terrain_test_is_its_own_leg() -> void:
	var u := _foe()
	await _main._run_ai_dangerous(u, 3)
	assert_array(_legs()).is_equal(["dangerous"])
