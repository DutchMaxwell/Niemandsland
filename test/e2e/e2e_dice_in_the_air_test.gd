extends GdUnitTestSuite
## Dice in the air belong to the table they were thrown for. When that table is cleared, loaded over, sorted or replaced by the host's, they
## land without a word: no line in either log, nothing sent, no re-roll, no take-back that ends. The dice log goes with its table.
## Real: the main scene, the buttons of the dice window, a shot, a cast, a roll another table asks for, dice that stay in the air until the
## test lets them land, Clear Table, a load, Sort Table and the host's table.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Replaced := preload("res://test/support/replaced_table_facade.gd")
const RollLog := preload("res://test/support/roll_log_facade.gd")
const SAVE := "user://e2e_dice_in_the_air.json"
const ROLL_OFF := {"p1": 5, "p2": 2, "winner": 1, "ties": []}
const GUN := {"name": "Gun", "range_in": 24, "attacks": 4, "count": 1, "rules": []}
const TEMPEST := {"name": "Electric Tempest", "threshold": 2, "range_in": 18, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 4, "weapon_rules": ["Surge"]}}

var _t: SkirmishTable
var _tray: DiceTray
var _mine: GameUnit
var _foe: GameUnit
var _thrown := 0
var _landed := 0


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## Only the spell needs a caster: a caster is asked before it shoots whether it casts first. "a recovery" is the unit's own, at a round's start.
func _table(seat: String, throw := "") -> void:
	_t = await SkirmishTable.boot(self, seat)
	(_t.main.get_node("UI/HUD/ToolRail") as ToolRail).set_open(&"dice", true)
	_mine = _t.unit("gff", 1, "Alpha", 1, 18, 0.0, 6.0, GUN, {"a spell": ["Caster(2)"], "a recovery": ["Battleborn"]}.get(throw, []))
	_mine.unit_properties["faction_folder"] = "human_inquisition"
	_mine.casts_current = 2 if throw == "a spell" else 0
	_foe = _t.unit("gff", 2, "Robot", 1, 18, 0.0, -6.0, GUN)
	await E2EBoot.settle(get_tree())
	SoloHarness.instant(_t.main, false)
	_t.main.save_manager.save_game(SAVE)
	_tray = _t.main.dice_roller_control
	_thrown = 0
	_landed = 0
	_tray.roll_started.connect(func() -> void: _thrown += 1)
	_tray.roll_finnished.connect(func(_total: int) -> void: _landed += 1)


func _until(done: Callable, what: String) -> void:
	var end := Time.get_ticks_msec() + 20000
	while not done.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	assert_bool(done.call()).override_failure_message("never came: %s\n%s" % [what, "\n".join(_t.lines)]).is_true()


## The dice of `throw` are in the air and stay there.
func _throw(throw: String) -> void:
	_t.main.quick_roll_button.pressed.emit()   # a throw of the old table that has landed and is listed
	var before := _thrown
	_tray.set_physics_process(false)
	match throw:
		"by hand":
			_t.main.roll_button.pressed.emit()
		"a re-roll by hand":
			assert_bool(_t.press_button("All")).override_failure_message("fixture: no re-roll button").is_true()
		"an attack":
			await _t.start(_mine)
			_t.aim(_mine, _foe)
		"a spell":
			await _t.start(_mine)
			SoloHarness.cast(_t.main, _mine, TEMPEST, [_foe])
		"a recovery":
			_mine.is_shaken = true
			Replaced.battleborn_recovery(_t.main)
		"a Morale test another table asks for", "a recovery another table asks for":
			_t.net.command_received.emit("request_roll", {"req": 7, "rs": "x", "unit": _mine.unit_id, "count": 1, "target": 4, "ask": {},
				"kind": "morale" if "Morale" in throw else "battleborn", "purpose": "Morale" if "Morale" in throw else "Battleborn recovery"}, 2)
	await _until(func() -> bool: return _thrown > before, "the throw")


## The dice in the air land, and what waited for them is through.
func _land() -> void:
	_tray.set_physics_process(true)
	await _until(func() -> bool: return _landed > 1 and not _t.main._solo_tray_busy, "the dice on the table")
	await get_tree().create_timer(1.0).timeout


func _replace(how: String) -> void:
	match how:
		"Clear Table":
			await Replaced.clear_table(_t.main)
		"a load":
			await SoloHarness.load_file(_t.main, SAVE)
		"Sort Table":
			Replaced.sort_table(_t.main)
		"a load by the host", "a load by the host with a roll-off":
			_t.net.is_host = false
			await Replaced.receive_table(_t.main, true, 1, Replaced.ROOM, ROLL_OFF if "roll-off" in how else {})
		"a return to the same table", "a return to the same table with its roll-off":
			_t.net.is_host = false
			_t.net.table_number.take_over([Replaced.ROOM, 1])
			await Replaced.receive_table(_t.main, false, 1, Replaced.ROOM, ROLL_OFF if "roll-off" in how else {})
		"Clear Table by the host":
			_t.net.is_host = false
			Replaced.remote_clear(_t)


## The button `text` in a row of the dice window. Those of the re-roll are always there, and dead while there is nothing to throw again.
func _dice_button(row: String, text: String) -> Button:
	return _t.main.get_node("UI/HUD/DiceRollerPanel").find_child(row, true, false).find_children("*", "Button", true, false).filter(
		func(b: Button) -> bool: return b.text == text)[0]


## The dice lines of the battle log since line `from`: "You: 5 3 1", "Robot defends: 6 2 → 1 block (4+)".
func _dice_lines(from: int) -> Array:
	var dice := RegEx.create_from_string(": [1-6]( [1-6])*( →|$)")
	return _t.lines.slice(from).filter(func(l: String) -> bool: return dice.search(l) != null)


## What the other tables were told of throws: how each is to be read.
func _dice_words() -> Array:
	return [] if _t.net == null else _t.net.wire.filter(func(f: Dictionary) -> bool:
		return f.p is Dictionary and str(f.p.get("m", "")) == "sync_dice_roll").map(func(f: Dictionary) -> Dictionary: return f.p["a"][1])


## The faces this table has sent to a table that asked for them.
func _answers() -> Array:
	return [] if _t.net == null else _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result").map(
		func(f: Dictionary) -> Array: return f.p.faces)


@warning_ignore("unused_parameter")
func test_dice_land_at_their_own_table_only(throw: String, how: String, seat: String, test_parameters := [
		["by hand", "Clear Table", "O"], ["by hand", "a load", "S"], ["by hand", "Sort Table", "O"], ["by hand", "a load by the host", "O"],
		["by hand", "Clear Table by the host", "O"], ["by hand", "a return to the same table", "O"], ["a re-roll by hand", "Clear Table", "O"], ["an attack", "Clear Table", "S"],
		["an attack", "a load", "S"], ["a spell", "Clear Table", "S"], ["a Morale test another table asks for", "Clear Table", "O"],
		["a recovery another table asks for", "a load by the host", "O"], ["a recovery", "Sort Table", "S"],
		["by hand", "nothing", "O"]]) -> void:
	await _table(seat, throw)
	await _throw(throw)
	await _replace(how)
	var gone := how != "nothing"
	var lines: int = _t.lines.size()
	var listed := Replaced.dice_log_lines(_t.main)
	var words := _dice_words().size()
	var recorded: Array = _t.main.solo_controller.decision_log.filter(func(r: Dictionary) -> bool: return r.get("kind") == "dice")
	assert_int(listed).override_failure_message("the throw that had landed").is_equal(1 if how in ["Sort Table", "a return to the same table", "nothing"] else 0)
	assert_int(_landed).override_failure_message("fixture: the dice have landed before").is_equal(1)
	await _land()
	assert_array(_dice_lines(lines)).override_failure_message("the battle log: %s" % str(_dice_lines(lines))).has_size(0 if gone else 1)
	assert_int(_t.count("Battleborn: ")).override_failure_message("a recovery that was not rolled is decided: %s" % str(_t.lines)).is_equal(0)
	assert_array([Replaced.dice_log_lines(_t.main) - listed, _dice_words().size() - words]).override_failure_message(
		"the dice log and the word to the others").is_equal([0, 0] if gone else [1, 1])
	assert_array(_t.main.solo_controller.decision_log.filter(func(r: Dictionary) -> bool: return r.get("kind") == "dice")).is_equal(recorded)
	assert_array(_answers()).override_failure_message("a question that has ended is answered").is_empty()
	assert_bool(_dice_button("RerollRow", "All").disabled).override_failure_message("is there nothing to throw again").is_equal(gone)
	assert_bool(_t.main.roll_button.disabled).override_failure_message("the Roll button").is_false()
	if not gone:
		return
	assert_dict(_tray.per_dice_result()).override_failure_message("faces of a throw that does not count").is_empty()
	# the next throw is the player's own again, with their own dice and their own success number
	lines = _t.lines.size()
	_t.main.quick_roll_button.pressed.emit()
	assert_int(Replaced.dice_log_lines(_t.main)).override_failure_message("the next throw is not listed").is_equal(listed + 1)
	assert_array(_dice_lines(lines)).override_failure_message("the next throw: %s" % str(_t.lines.slice(lines))).has_size(1)
	assert_str(str(_dice_lines(lines))).contains("You: ").not_contains("defend").not_contains("passed").not_contains("failed")
	if seat == "O":
		assert_dict(_dice_words().back()).override_failure_message("the next throw inherits something").is_equal(_dice_words().front())


## A throw that has landed lies in the tray and can be thrown again. The next table has no such throw.
@warning_ignore("unused_parameter")
func test_a_throw_that_has_landed_goes_with_its_table(how: String, seat: String, test_parameters := [
		["Clear Table", "O"], ["a load", "S"], ["a load by the host", "O"], ["Clear Table by the host", "O"], ["nothing", "O"]]) -> void:
	await _table(seat)
	_t.main.quick_roll_button.pressed.emit()
	assert_bool(_dice_button("RerollRow", "All").disabled).override_failure_message("fixture: nothing to throw again").is_false()
	await _replace(how)
	var gone := how != "nothing"
	assert_bool(_dice_button("RerollRow", "All").disabled).override_failure_message("a throw of the old table can be thrown again").is_equal(gone)
	assert_bool(_tray.per_dice_result().is_empty()).override_failure_message("the faces in the tray are gone").is_equal(gone)


## A throw that begins while discarded dice are still rolling is a throw of its own. Nothing says any more that it is a re-roll.
@warning_ignore("unused_parameter")
func test_a_new_throw_takes_nothing_from_the_dice_it_ends(next: String, kind: String, test_parameters := [
		["by hand", "attack"], ["of the rules", "defense"]]) -> void:
	await _table("O")
	await _throw("a re-roll by hand")
	await _replace("Clear Table")
	var words := _dice_words().size()
	if next == "by hand":
		_t.main.quick_roll_button.pressed.emit()
	else:
		await RollLog.show_faces_of_kind(_t.main, [6, 3], 4, "Alpha", "defense", "Defense save")
	assert_int(_dice_words().size()).override_failure_message("the new throw is told once").is_equal(words + 1)
	var said: Dictionary = _dice_words().back()
	assert_array([said[DiceRules.CTX_REROLL_MODE], said[DiceRules.CTX_REROLL_COUNT], said[DiceRules.CTX_ROLL_KIND]]).override_failure_message(
		"the new throw is told as: %s" % said).is_equal([DiceRules.REROLL_NONE, 0, kind])


## The only six was the last of six dice, and two dice lie on the tray by now: nothing is thrown again, and the next throw is a fresh one.
func test_a_re_roll_without_a_die_leaves_nothing_behind() -> void:
	await _table("O")
	RollLog.lay(_t.main, [1, 1, 1, 1, 1, 6])
	_dice_button("DiceCountSelector", "2").pressed.emit()
	var before := _thrown
	_dice_button("RerollRow", "6s").pressed.emit()
	assert_int(_thrown).override_failure_message("fixture: a die was tossed").is_equal(before)
	_t.main.quick_roll_button.pressed.emit()
	var said: Dictionary = _dice_words().back()
	assert_array([said[DiceRules.CTX_REROLL_MODE], said[DiceRules.CTX_REROLL_COUNT]]).override_failure_message(
		"the new throw is told as: %s" % said).is_equal([DiceRules.REROLL_NONE, 0])


## A start that hands no record over is a fault of the program: it says so and counts as a throw by hand, never as the one before it.
func test_a_start_without_a_record_is_a_throw_by_hand(before: String, test_parameters := [["a throw of the rules"], ["a re-roll without a die"]]) -> void:
	await _table("O")
	if before == "a throw of the rules":
		await RollLog.show_faces_of_kind(_t.main, [6, 3], 4, "Alpha", "defense", "Defense save")
	else:
		RollLog.lay(_t.main, [1, 1, 1, 1, 1, 6])
		_dice_button("DiceCountSelector", "2").pressed.emit()
		_dice_button("RerollRow", "6s").pressed.emit()
	await assert_error(func() -> void: _tray.show_faces([4])).is_push_error("a throw started without a record: it counts as thrown by hand")
	var said: Dictionary = _dice_words().back()
	assert_array([said[DiceRules.CTX_REROLL_MODE], said[DiceRules.CTX_REROLL_COUNT], said[DiceRules.CTX_ROLL_KIND]]).override_failure_message(
		"the throw is told as: %s" % said).is_equal([DiceRules.REROLL_NONE, 0, "attack"])


## The host asks for a recovery die. The guest's table comes again while it rolls, and a six lies on the tray: the host gets that six, and the
## unit is no longer Shaken at both tables. An empty answer would leave it Shaken, with a line that says the guest has rolled.
@warning_ignore("unused_parameter")
func test_a_die_the_host_waits_for_outlives_the_return_to_the_same_table(how: String, test_parameters := [
		["a return to the same table"], ["a return to the same table with its roll-off"]]) -> void:
	await _table("O")
	await _throw("a recovery another table asks for")
	await _replace(how)
	for die: Node in _tray.find_children("*", "RigidBody3D", true, false):
		(die as DiceD6).settle_to_face(6)
	await _land()
	var answers := _answers()
	assert_array(answers).override_failure_message("what the host is told: %s" % str(answers)).is_equal([[6]])
	assert_int(_dice_words().size()).override_failure_message("the other tables see the die").is_equal(2)
	if answers.is_empty():
		return
	_t.teardown()
	await _table("O")   # the host's side of the same question
	var asked := _t.unit("gff", 2, "Guards", 1, 18, 8.0, -6.0, GUN, ["Battleborn"])
	asked.is_shaken = true
	_t.seat_guest(20.0)
	Replaced.battleborn_recovery(_t.main)
	var questions := func() -> Array: return _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_roll")
	await _until(func() -> bool: return not questions.call().is_empty(), "the host's question")
	_t.answer_owner(int(questions.call()[0].p.req), answers[0])
	await _until(func() -> bool: return _t.count("Battleborn: Guards") > 0, "the host's line")
	assert_bool(asked.is_shaken).override_failure_message("\n".join(_t.lines)).is_false()
	var told: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f).contains("ShakenMarker"))
	assert_array(told).override_failure_message("the guest's table is not told").is_not_empty()


## The host asks for a recovery die and loads another game before it lies. That game's roll-off comes with it, and its dice are shown as soon as
## the tray is free, or not at all. The player's next throw is their own: both logs have it, and the host hears of it.
func test_a_roll_off_that_comes_with_the_next_table_hides_no_throw() -> void:
	await _table("O")
	await _throw("a recovery another table asks for")
	await _replace("a load by the host with a roll-off")
	_tray.set_physics_process(true)
	await _until(func() -> bool: return not _t.main._solo_tray_busy, "the tray is free")
	var listed := Replaced.dice_log_lines(_t.main)
	var words := _dice_words().size()
	var lines: int = _t.lines.size()
	_t.main.quick_roll_button.pressed.emit()
	assert_array([Replaced.dice_log_lines(_t.main) - listed, _dice_words().size() - words]).override_failure_message(
		"the dice log and the word to the host").is_equal([1, 1])
	assert_array(_dice_lines(lines)).override_failure_message("the battle log: %s" % str(_t.lines.slice(lines))).has_size(1)
	assert_array(_answers()).is_empty()


## The table goes while a cast rolls. That cast has neither failed nor worked: its ring only fades, and a card of the next activation, which stands
## by then, goes on.
@warning_ignore("unused_parameter")
func test_a_cast_of_a_table_that_is_gone_ends_nothing(how: String, test_parameters := [["Clear Table"], ["a load"]]) -> void:
	await _table("S", "a spell")
	var rings: Array = []
	_t.main.spell_seal.force_for_tests = true
	_t.main.spell_seal.enabled = true
	_t.main.spell_seal.child_entered_tree.connect(func(ring: Node) -> void: rings.append(ring))
	var stage: CombatStage = _t.main.combat_stage
	stage.force_for_tests = true
	await _throw("a spell")
	assert_array(rings).override_failure_message("fixture: the cast shows no ring").has_size(1)
	var look: ShaderMaterial = rings[0].material_override
	await _replace(how)
	assert_bool(_stage_holds(stage)).override_failure_message("the stage of the old cast is still open").is_false()
	stage.activation_begin("The next activation")
	await _land()
	assert_array([look.get_shader_parameter("crack"), look.get_shader_parameter("flare")]).override_failure_message(
		"the ring shows a failed or a cast spell").is_equal([0.0, 0.0])
	assert_int(_t.main.spell_seal.get_child_count()).override_failure_message("the ring stays").is_equal(0)
	assert_bool(_stage_holds(stage)).override_failure_message("the old cast has closed the stage of the next activation").is_true()


## Whether an activation is on the stage: then a line of a rule makes a card, and the card holds.
func _stage_holds(stage: CombatStage) -> bool:
	stage.collect("A line")
	var over := [false]
	(func() -> void:
		await stage.phase("Attack")
		over[0] = true).call()
	stage.skip()
	return not over[0]


## The player's dice window keeps its own settings when a throw of the rules lands after its table is gone, and a move made on the new table can
## still be taken back: only dice of that table would end it.
@warning_ignore("unused_parameter")
func test_the_players_settings_and_take_back_stay(how: String, test_parameters := [["Sort Table"], ["nothing"]]) -> void:
	await _table("S")
	await _throw("by hand")
	await _replace(how)
	await _t.start(_mine)
	await _t.walk(_mine, 0.0, 2.0, CoreActivation.CAP_ADVANCE)
	assert_bool(_t.main.undo_manager.can_undo()).override_failure_message("fixture: no take-back").is_true()
	_tray.set_physics_process(true)
	await _until(func() -> bool: return _landed > 1, "the dice on the table")
	await _t.runner.simulate_frames(3)
	assert_bool(_t.main.undo_manager.can_undo()).override_failure_message("the take-back of the move").is_equal(how != "nothing")


func test_the_rules_give_the_dice_window_back() -> void:
	await _table("S")
	_dice_button("DiceCountSelector", "5").pressed.emit()
	_dice_button("SuccessRow", "3+").pressed.emit()
	await _throw("an attack")
	await _replace("a load")
	await _land()
	var lines: int = _t.lines.size()
	_t.main.quick_roll_button.pressed.emit()
	var said := str(_dice_lines(lines))
	assert_str(said).override_failure_message("five dice against 3+: " + said).contains("(3+)")
	assert_int(_tray.per_dice_result().size()).is_equal(5)
