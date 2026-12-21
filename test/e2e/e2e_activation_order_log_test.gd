extends GdUnitTestSuite
## The solo opponent's activation pick by deployment-edge sections (pending rules epoch 188) reaches the real battle
## log through main's wiring: one "Activation Order" line per pick, in table words.
## Real: scenes/main.tscn with its real _ready() and the real solo controller wiring; the units are bare e2e units.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const IN2M := 0.0254
const SECTIONS_EPOCH := 188

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _saved_epoch: int


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])
	_saved_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _saved_epoch
	SoloController.ai_deploy_edge = ""
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _register(unit_name: String, x_in: float) -> GameUnit:
	var u := E2EBoot.make_unit(_main, 2, unit_name, [Vector3(x_in * IN2M, 0, 0)])
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## The battle log's newest sequence number: the panel ring is capped, so a full ring keeps its size when a line lands.
func _last_seq() -> int:
	var entries: Array = _main.battle_log.entries()
	return -1 if entries.is_empty() else int((entries.back() as Dictionary)["seq"])


func _activation_lines(after_seq: int) -> Array:
	var out: Array = []
	for e in _main.battle_log.entries():
		var text := str((e as Dictionary)["text"])
		if int((e as Dictionary)["seq"]) > after_seq and text.begins_with("Activation Order:"):
			out.append(text)
	return out


func test_the_activation_pick_writes_its_rule_line_to_the_battle_log(timeout := 120000) -> void:
	var left := _register("Left", -20.0)
	var right := _register("Right", 20.0)
	SoloController.ai_deploy_edge = "pos_z"
	var sc: SoloController = _main.solo_controller
	# The harness's default grade plans its own pick (planner, lookahead); a grade without either takes the official one.
	sc.set_difficulty(2, SoloDifficulty.new())
	var start := _last_seq()
	AiActRecorder.rules_epoch = SECTIONS_EPOCH
	sc._rng.seed = 1
	var picked: GameUnit = sc._select_ai_unit([left, right])
	var lines := _activation_lines(start)
	assert_array(lines).override_failure_message("the pick wrote no Activation Order line: %s" % [lines]).has_size(1)
	if lines.size() == 1:
		assert_str(str(lines[0])).starts_with("Activation Order: D3 rolls section ")
		assert_str(str(lines[0])).contains("along NACHTMAHR's table edge")
		assert_str(str(lines[0])).ends_with("the die picks %s" % picked.get_name())
	# Below the sections epoch the recorded pick writes no such line.
	start = _last_seq()
	AiActRecorder.rules_epoch = SECTIONS_EPOCH - 1
	sc._select_ai_unit([left, right])
	assert_array(_activation_lines(start)).is_empty()
