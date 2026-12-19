extends GdUnitTestSuite
## E2E - the solo Next Round question names the player's open activations (acceptance 0.3.16). Next Round in a solo game
## ends the round at once; a player who still had units to activate lost them without a word. The question now says how
## many activations moving on skips. Display only: Next Round still advances. Real: main.tscn, the top bar's Next Round
## button and its confirmation card. Constructed: two small units.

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
	SoloHarness.start(_main)   # player 2 = NACHTMAHR
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, at: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at])
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## Clicks the top bar's Next Round and returns the text of the question it opens ("" = none).
func _question() -> String:
	(_main.get_node("UI/HUD/TopBar").items()["next"] as Button).pressed.emit()
	await _runner.simulate_frames(3)
	for n: Node in _main.find_children("*", "", true, false):
		if n is PromptCard and (n as PromptCard).visible:
			var texts := PackedStringArray()
			for l: Node in n.find_children("*", "Label", true, false):
				texts.append((l as Label).text)
			return "\n".join(texts)
	return ""


func test_the_question_names_the_players_open_activations() -> void:
	_unit(1, "Wardens", Vector3(-0.5, 0.0, 0.4))
	_unit(1, "Rangers", Vector3(-0.4, 0.0, 0.4))
	_unit(2, "Raiders", Vector3(0.5, 0.0, -0.4))
	var text := await _question()
	assert_str(text).contains("Round 2")
	assert_str(text).contains("You still have 2 activations left this round")


func test_a_loaded_game_counts_before_its_first_activation() -> void:
	# A game continued from a save builds its solo controller lazily, on the first activation; the question comes first.
	_unit(1, "Wardens", Vector3(-0.5, 0.0, 0.4))
	_unit(2, "Raiders", Vector3(0.5, 0.0, -0.4))
	_main.solo_controller = null
	assert_str(await _question()).contains("You still have 1 activation left this round")


func test_no_open_activation_no_extra_line() -> void:
	var mine := _unit(1, "Wardens", Vector3(-0.5, 0.0, 0.4))
	_unit(2, "Raiders", Vector3(0.5, 0.0, -0.4))
	mine.activate(1)
	var text := await _question()
	assert_str(text).contains("Round 2")
	assert_str(text).not_contains("activation left")
	assert_str(text).not_contains("activations left")


func test_the_body_text_counts_one_and_many() -> void:
	var MainScript: GDScript = load("res://scripts/main.gd")
	assert_str(MainScript.next_round_confirm_body(2, false, 1)).ends_with("1 activation left this round; moving on skips it.")
	assert_str(MainScript.next_round_confirm_body(4, true, 3)).contains("the game ends")
	assert_str(MainScript.next_round_confirm_body(4, true, 3)).ends_with("3 activations left this round; moving on skips them.")
	assert_str(MainScript.next_round_confirm_body(2, false)).not_contains("left this round")
