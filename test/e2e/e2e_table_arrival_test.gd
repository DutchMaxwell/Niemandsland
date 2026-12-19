extends GdUnitTestSuite
## E2E — what greets the player when the table is revealed (menu steps 49.4-49.7), on the real main.tscn in harness
## mode. The host of an online room gets the invite card once the relay has given the room its code.
## Red before 49.4: there is no res://scripts/hud/table_arrival.gd.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const SCRIPT := "res://scripts/hud/table_arrival.gd"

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
	PendingOpponent.who = "local"
	PendingOpponent.label = ""
	PendingOpponent.file = ""
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _start(mode: String) -> bool:
	assert_bool(ResourceLoader.exists(SCRIPT)).override_failure_message("no table arrival").is_true()
	if not ResourceLoader.exists(SCRIPT):
		return false
	(load(SCRIPT) as GDScript).call("start", _main, mode)
	return true


func _invite() -> Control:
	var cards := _main.find_children("*", "InviteCard", true, false)
	return null if cards.is_empty() else cards[0] as Control


func test_the_host_gets_the_invite_card_once_per_code_and_the_chip_reopens_it() -> void:
	_main.network_manager.is_host = true
	if not _start("new"):
		return
	_main.internet_lobby.room_code_ready.emit("ABC123")
	await _runner.simulate_frames(2)
	var card := _invite()
	assert_object(card).override_failure_message("no invite card on the code").is_not_null()
	if card == null:
		return
	assert_bool(card.visible).is_true()
	assert_bool(card.find_children("*", "Label", true, false).any(func(l: Label) -> bool: return l.text == "ABC-123")).is_true()
	(card.find_child("KeepSettingUp", true, false) as Button).pressed.emit()
	_main.internet_lobby.room_code_ready.emit("ABC123")   # a relay reconnect re-announces the same code
	await _runner.simulate_frames(2)
	assert_bool(card.visible).override_failure_message("the same code raised the card again").is_false()
	_main.find_child("TopBar", true, false).link_pressed.emit()
	await _runner.simulate_frames(2)
	assert_bool(card.visible).override_failure_message("the ONLINE chip did not reopen it").is_true()


## A guest knows the code it joined with: no card by itself, the ONLINE chip opens it.
func test_a_guest_gets_the_card_only_from_the_chip() -> void:
	_main.network_manager.is_host = false
	_main.internet_lobby.room_code = "ABC123"
	if not _start("join"):
		return
	await _runner.simulate_frames(2)
	var card := _invite()
	assert_bool(card != null and card.visible).override_failure_message("a guest got the card by itself").is_false()
	_main.find_child("TopBar", true, false).link_pressed.emit()
	await _runner.simulate_frames(2)
	card = _invite()
	assert_bool(card != null and card.visible).override_failure_message("the chip did not open it").is_true()


func _arrival() -> Control:
	var cards := _main.find_children("*", "ArrivalCard", true, false)
	return null if cards.is_empty() else cards[0] as Control


## Step 49.6: a new, empty table greets the player with the arrival card; a loaded game does not; an army moves it
## on; leaving deployment takes it away (red before: no card).
func test_a_new_empty_table_shows_the_arrival_card_and_follows_the_armies() -> void:
	if not _start("new"):
		return
	await _runner.simulate_frames(10, 100)   # it stands 400 ms after the HUD has arrived
	var card := _arrival()
	assert_object(card).override_failure_message("no arrival card on a new table").is_not_null()
	if card == null:
		return
	assert_bool(card.is_visible_in_tree()).is_true()
	assert_str(String(card.call("state", 0))).is_equal("now")
	_main.opr_army_manager.armies[1] = OPRApiClient.OPRArmy.new()
	_main.opr_army_manager.army_spawned.emit(_main.opr_army_manager.armies[1], [] as Array[Node3D])
	assert_str(String(card.call("state", 1))).is_equal("now")
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	await _runner.simulate_frames(2)
	assert_bool(is_instance_valid(card) and card.is_inside_tree()).override_failure_message("the card outlived deployment").is_false()


func test_a_loaded_game_gets_no_arrival_card() -> void:
	if not _start("load"):
		return
	await _runner.simulate_frames(10, 100)
	assert_object(_arrival()).is_null()


## In-game Open keeps the existing card. A save restores units and trays without importing army lists.
func test_open_follows_the_restored_seats() -> void:
	var card := await _arrival_with("local")
	assert_object(card).is_not_null()
	if card == null:
		return
	var manager: OPRArmyManager = _main.opr_army_manager
	var saves: Array[String] = []
	for count in 3:
		if count > 0:
			var squad := OPRApiClient.OPRUnit.new()
			squad.name = "Squad"
			squad.size = 1
			squad.base_size_round = 32
			manager.create_runtime_unit({"opr_unit": squad}, count, [Vector3(count * 0.1, 0, 0)], "spawn")
		saves.append("user://arrival_%d.nml" % Time.get_ticks_usec())
		assert_int(_main.save_manager.save_game(saves[count])).is_equal(OK)

	for count in [2, 1, 0]:
		_main.load_game_dialog.call_deferred("emit_signal", &"file_selected", saves[count])
		await _main.save_manager.load_completed
		DirAccess.remove_absolute(saves[count])
		await _runner.simulate_frames(2)
		assert_int(manager.game_units.size()).is_equal(count)
		assert_bool(manager.armies.is_empty()).is_true()
		assert_str(String(card.call("state", count))).override_failure_message(
			"After Open (armies present = %d), step %d should be current" % [count, count + 1]).is_equal("now")


func _pieces() -> Array:
	var hud := _main.get_node("UI/HUD") as Control
	return hud.get_children().filter(func(c: Node) -> bool: return c is CanvasItem and (c as CanvasItem).visible)


## Step 49.7: the HUD arrives piece by piece - 60 ms in, the first piece is ahead of the last; by 900 ms every
## piece stands; with Reduce Motion all stand after 120 ms (red before: one block, no play_hud).
func test_the_hud_arrives_piece_by_piece() -> void:
	var script: GDScript = load(SCRIPT) if ResourceLoader.exists(SCRIPT) else null
	assert_bool(script != null and script.has_method("play_hud")).override_failure_message("no play_hud").is_true()
	if script == null or not script.has_method("play_hud"):
		return
	await _runner.simulate_frames(10, 100)   # the boot's own arrival (harness starts reveal too) has settled
	var hud := _main.get_node("UI/HUD") as Control
	script.call("play_hud", hud)
	await _runner.simulate_frames(6, 10)
	var pieces := _pieces()
	assert_float((pieces[0] as CanvasItem).modulate.a).is_greater((pieces[-1] as CanvasItem).modulate.a)
	await _runner.simulate_frames(10, 100)
	for piece: CanvasItem in _pieces():
		assert_float(piece.modulate.a).override_failure_message(piece.name).is_equal_approx(1.0, 0.001)


func test_with_reduce_motion_the_hud_stands_after_120_ms() -> void:
	var settings: Node = get_tree().root.get_node_or_null("GraphicsSettings")
	var script: GDScript = load(SCRIPT) if ResourceLoader.exists(SCRIPT) else null
	if settings == null or script == null or not script.has_method("play_hud"):
		fail("no play_hud")
		return
	await _runner.simulate_frames(10, 100)   # the boot's own arrival has settled
	var before: bool = settings.reduce_motion
	settings.reduce_motion = true
	var hud := _main.get_node("UI/HUD") as Control
	script.call("play_hud", hud)
	await _runner.simulate_frames(4, 50)
	settings.reduce_motion = before
	assert_float(hud.modulate.a).is_equal_approx(1.0, 0.001)
	for piece: CanvasItem in _pieces():
		assert_float(piece.modulate.a).is_equal_approx(1.0, 0.001)


## Spec 97 (step 97.13): line 2 knows who the setup put at the table. Solo: "NACHTMAHR brings <faction>", done once
## NACHTMAHR's army stands (line 1 stays the player's); two players: "Bring the second army" opens the import on
## Player 2. No line opens the old AI Opponent dialog (red before: "Pick an opponent" opened it).
func _arrival_with(who: String) -> Control:
	PendingOpponent.who = who
	PendingOpponent.label = "NACHTMAHR · Alien Hives · 3000" if who == "solo" else "Two players, one screen"
	PendingOpponent.slot = 2
	if not _start("new"):
		return null
	await _runner.simulate_frames(10, 100)
	return _arrival()


func _line_text(card: Control, index: int) -> String:
	return (card.find_child("Line%d" % (index + 1), true, false).find_children("*", "Label", true, false)[0] as Label).text


func test_solo_names_nachtmahr_and_its_army_ticks_line_2() -> void:
	var card := await _arrival_with("solo")
	if card == null:
		fail("no arrival card")
		return
	assert_str(_line_text(card, 1)).is_equal("NACHTMAHR brings Alien Hives")
	var opponent := card.find_child("Line2", true, false) as Button
	assert_bool(opponent.disabled).is_false()   # a missing list can be retried
	_main.solo_ai_slots[2] = true
	_main.opr_army_manager.armies[2] = OPRApiClient.OPRArmy.new()
	_main.opr_army_manager.army_spawned.emit(_main.opr_army_manager.armies[2], [] as Array[Node3D])
	assert_array([card.call("state", 0), card.call("state", 1)]).is_equal([&"now", &"done"])
	assert_bool(opponent.disabled).is_true()
	assert_int(opponent.focus_mode).is_equal(Control.FOCUS_NONE)
	assert_bool((card.find_child("Line1", true, false) as Button).disabled).is_false()
	(card.find_child("Line1", true, false) as Button).pressed.emit()
	assert_int(_main.opr_import_dialog.player_option.get_selected_id()).is_equal(1)
	assert_object(_main.find_child("AiOpponentLayer", true, false)).is_null()
	_main.opr_army_manager.armies.clear()
	_main.opr_army_manager.armies_cleared.emit()
	assert_str(String(card.call("state", 1))).is_equal("next")
	assert_bool(opponent.disabled).is_false()
	assert_int(opponent.focus_mode).is_equal(Control.FOCUS_ALL)


## Acceptance 0.3.16 nml-i44j: the player's own list can also be marked AI-controlled ("AI plays P1"), so both
## seats are AI-controlled. "Bring your army" is about a seat that is not NACHTMAHR's, not about who plays it.
func test_bring_your_army_ticks_when_the_ai_also_plays_your_seat() -> void:
	var card := await _arrival_with("solo")
	if card == null:
		fail("no arrival card")
		return
	_main.solo_ai_slots[2] = true
	_main.opr_army_manager.armies[2] = OPRApiClient.OPRArmy.new()
	_main.solo_ai_slots[1] = true
	_main.opr_army_manager.armies[1] = OPRApiClient.OPRArmy.new()
	_main.opr_army_manager.army_spawned.emit(_main.opr_army_manager.armies[1], [] as Array[Node3D])
	assert_array([card.call("state", 0), card.call("state", 1)]).is_equal([&"done", &"done"])


func test_two_players_bring_the_second_army_on_player_2() -> void:
	var card := await _arrival_with("local")
	if card == null:
		fail("no arrival card")
		return
	assert_str(_line_text(card, 1)).is_equal("Bring the second army")
	for seat in [1, 2]:
		_main.opr_army_manager.armies[seat] = OPRApiClient.OPRArmy.new()
	_main.opr_army_manager.army_spawned.emit(_main.opr_army_manager.armies[2], [] as Array[Node3D])
	assert_str(String(card.call("state", 1))).is_equal("done")
	assert_bool((card.find_child("Line2", true, false) as Button).disabled).is_false()
	(card.find_child("Line2", true, false) as Button).pressed.emit()
	await _runner.simulate_frames(2)
	assert_bool(_main.opr_import_dialog.visible).is_true()
	assert_int(_main.opr_import_dialog.player_option.get_selected_id()).is_equal(2)
	assert_object(_main.find_child("AiOpponentLayer", true, false)).is_null()


class MissingLists extends AiLists:
	var requests: Array[String] = []

	func list_text(file: String) -> String:
		requests.append(file)
		return ""


func test_a_missing_solo_army_names_the_retry_before_or_after_the_card(early: bool, test_parameters := [[true], [false]]) -> void:
	var source := _main.find_children("*", "AiLists", true, false)[0] as AiLists
	source.set_script(MissingLists)
	var lists := source as MissingLists
	var choice := {"who": "solo", "label": "NACHTMAHR · Alien Hives · 1000", "file": "alien_hives_1000.json", "slot": 2}
	if early:
		PendingOpponent.store(choice)
		PendingOpponent.apply(_main)
	var card := await _arrival_with("solo")
	if not early:
		PendingOpponent.store(choice)
		PendingOpponent.apply(_main)
	var toast := _main.get_node("UI/SoloActionToast") as Label
	assert_str(toast.text).contains("Alien Hives").contains("First Steps").contains("Opponent").not_contains(".json")
	assert_str(_line_text(card, 1)).is_equal("Retry Alien Hives")
	(card.find_child("Line2", true, false) as Button).pressed.emit()
	assert_array(lists.requests).is_equal([choice.file, choice.file])
	_main.solo_ai_slots[2] = true
	_main.opr_army_manager.armies[2] = OPRApiClient.OPRArmy.new()
	_main.opr_army_manager.army_spawned.emit(_main.opr_army_manager.armies[2], [] as Array[Node3D])
	assert_str(_line_text(card, 1)).is_equal("NACHTMAHR brings Alien Hives")
	assert_str(card.call("state", 1)).is_equal("done")
