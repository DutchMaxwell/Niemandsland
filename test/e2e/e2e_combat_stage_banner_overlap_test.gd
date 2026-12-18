extends GdUnitTestSuite
## E2E — uifix2 (30.09.): in solo the Combat Stage card sat on top of NACHTMAHR's turn banner (both
## are top-centre). The banner must stay readable while the card is up: their rects must not meet.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	GraphicsSettings.combat_stage_hold_s = 2.5
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func test_combat_stage_card_leaves_the_ai_banner_readable() -> void:
	_main._show_solo_ai_banner()
	var stage: CombatStage = _main.combat_stage
	stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 30.0   # the card stays up while we measure
	stage.activation_begin("Tank shoots")
	stage.collect("Rifle: 4 shots, 2 hits")
	stage.phase("Declaration")   # not awaited: the hold runs on while the test measures
	await _runner.simulate_frames(6)
	var banner: Label = _main._solo_ai_banner
	var card: Control = stage._panel
	assert_bool(is_instance_valid(banner) and banner.is_visible_in_tree()).is_true()
	assert_bool(is_instance_valid(card) and card.is_visible_in_tree()).is_true()
	var b := banner.get_global_rect()
	var c := card.get_global_rect()
	assert_bool(b.intersects(c)) \
		.override_failure_message("the combat stage card %s covers the NACHTMAHR banner %s" % [c, b]) \
		.is_false()
	stage.skip()
	await E2EBoot.settle(get_tree())


func test_stage_keeps_the_open_battle_log_readable_until_dragged() -> void:
	var log_panel: BattleLogPanel = _main.battle_log_panel
	log_panel.set_open(true)
	var stage: CombatStage = _main.combat_stage
	stage.force_for_tests = true
	stage.hold_s = 30.0
	stage.activation_begin("Tripod Walker shoots")
	stage.collect("Heavy Exo-Suit is the target")
	stage.phase("Declaration")
	await _runner.simulate_frames(6)
	var card := stage._panel
	assert_bool(log_panel.is_visible_in_tree() and card.is_visible_in_tree()).is_true()
	assert_bool(card.get_global_rect().intersects(log_panel.get_global_rect())).is_false()
	assert_bool(card.get_viewport_rect().encloses(card.get_global_rect())).is_true()
	var original := log_panel.get_rect()
	assert_float(card.position.y).is_equal(CombatStage.DEFAULT_TOP)
	assert_float(card.get_rect().end.x).is_less(original.position.x)
	log_panel.position.x = 0
	stage._place_default()
	assert_float(card.position.y).is_equal(CombatStage.DEFAULT_TOP)
	assert_float(card.position.x).is_greater(log_panel.get_rect().end.x)
	log_panel.size.x = card.get_viewport_rect().size.x
	stage._place_default()
	assert_float(card.position.y).is_greater(log_panel.get_rect().end.y)
	log_panel.size = original.size
	log_panel.position = original.position
	log_panel.set_open(false)
	await _runner.simulate_frames(3)
	assert_float(card.position.y).is_equal(CombatStage.DEFAULT_TOP)
	log_panel.set_open(true)
	await _runner.simulate_frames(3)
	assert_bool(card.get_global_rect().intersects(log_panel.get_global_rect())).is_false()
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	stage._card_input(press)
	stage._drag_start -= Vector2(30, 20)
	stage._card_input(InputEventMouseMotion.new())
	press.pressed = false
	stage._card_input(press)
	var moved := card.position
	log_panel.set_open(false)
	await _runner.simulate_frames(3)
	assert_vector(card.position).is_equal(moved)
	stage.skip()
	await E2EBoot.settle(get_tree())


func test_wider_melee_result_clears_the_open_dice_tray_with_the_log_closed() -> void:
	# The table starts with the dice window closed; this case needs it open.
	(_main.get_node("UI/HUD/ToolRail") as ToolRail).set_open(&"dice", true)
	_main.battle_log_panel.set_open(false)
	var stage: CombatStage = _main.combat_stage
	stage.force_for_tests = true
	stage.hold_s = 0.0
	stage.activation_begin("Tripod Walker charges Heavy Exo-Suit")
	stage.collect("Tripod Walker strikes")
	await stage.phase("Declaration")
	await _runner.simulate_frames(6)
	var card := stage.get_node("CombatStageCard") as Control
	var dice := _main.get_node("UI/HUD/DiceRollerPanel") as Control
	assert_bool(card.is_visible_in_tree() and dice.is_visible_in_tree()).is_true()
	assert_bool(card.get_global_rect().intersects(dice.get_global_rect())).is_false()
	stage.collect("Melee result: Tripod Walker took 3 (Fear: 1), "
		+ "Heavy Exo-Suit took 1 (Fear: 1) — Tripod Walker loses the melee")
	await stage.phase("Result")
	await _runner.simulate_frames(6)
	var result := card.get_global_rect()
	assert_bool(result.intersects(dice.get_global_rect())).override_failure_message(
		"Melee result %s covers dice controls %s" % [result, dice.get_global_rect()]).is_false()
	assert_bool(card.get_viewport_rect().encloses(result)).is_true()
	assert_float(result.position.y).is_equal(CombatStage.DEFAULT_TOP)
