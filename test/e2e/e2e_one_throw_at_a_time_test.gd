extends GdUnitTestSuite
## One throw at a time, one side at a time. There is one dice tray, and each side's attack is judged on the board its
## activation began with. So while the computer acts, nothing of the player begins (a line says so, and the same click works
## afterwards), what the computer asks the player is still answered, and a throw waits until the tray is free: every volley
## counts the dice of its own throw, and no volley is lost.
## Real: the main scene, the card's Activate and End, the click on the target, real drags, real dice that stay in the air
## until the test lets them land.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Replaced := preload("res://test/support/replaced_table_facade.gd")
const INCH := 0.0254
const WAIT := "Wait for the computer to finish its activation."

var _t: SkirmishTable
var _tray: DiceTray
var _said: Array[String] = []
var _throws := 0   # how often dice were thrown or laid out on the tray


func after_test() -> void:
	CoreActivation.finish_replace_pick(false)
	if _t != null:
		_t.teardown()
	_t = null
	_said.clear()


func _gun(dice: int, name := "Gun", range_in := 24, rules := []) -> Dictionary:
	return {"name": name, "range_in": range_in, "attacks": dice, "count": 1, "rules": rules}


## Two one-model units on each side, `gap` inches apart: the player's weapons throw `mine` dice, the others' `theirs`. Tough 18:
## no volley here brings a unit to half strength, where a morale test could make it Shaken.
func _game(mine: Dictionary, theirs: Dictionary, seat := "S", gap := 14.0) -> Array[GameUnit]:
	_t = await SkirmishTable.boot(self, seat)
	var units: Array[GameUnit] = [_t.unit("gff", 1, "Alpha", 1, 18, -10.0, gap / 2, mine), _t.unit("gff", 1, "Bravo", 1, 18, 0.0, gap / 2, mine),
		_t.unit("gff", 2, "Robot One", 1, 18, -10.0, -gap / 2, theirs), _t.unit("gff", 2, "Robot Two", 1, 18, 0.0, -gap / 2, theirs)]
	await _ready_table()
	return units


func _ready_table() -> void:
	await E2EBoot.settle(get_tree())
	SoloHarness.instant(_t.main, false)
	SoloHarness.auto_saves(_t.main)
	CoreActivation.ai_refusals = 0
	_t.main.battle_log.entry_added.connect(func(e: Dictionary) -> void: _said.append(str(e.text)))
	_tray = _t.main.dice_roller_control
	_throws = 0
	_tray.roll_started.connect(func() -> void: _throws += 1)


func _until(done: Callable, what: String) -> void:
	var end := Time.get_ticks_msec() + 20000
	while not done.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	assert_bool(done.call()).override_failure_message("never came: %s\n%s" % [what, "\n".join(_said)]).is_true()


func _acts() -> bool:
	return Replaced.computer_busy(_t.main)


## Alpha ends its activation and the computer answers: its first dice are in the air and stay there.
func _computer_throws(alpha: GameUnit) -> void:
	await _t.start(alpha)
	_tray.set_physics_process(false)
	_t.end(alpha)
	await _until(func() -> bool: return _throws == 1, "the computer's throw")


## The dice land, and everything that was begun comes to its end. The computer's question of the melee is answered.
func _land() -> void:
	_tray.set_physics_process(true)
	await _until(func() -> bool:
		_t.press_button("Strike back")
		return not _acts() and not _t.main._solo_tray_busy and CoreActivation._charging == null and CoreActivation._shooting == null,
		"the end of the computer's turn")
	await _t.runner.simulate_frames(20)


func _lines(needle: String) -> Array:
	return _said.filter(func(l: String) -> bool: return l.contains(needle))


func _nothing_stopped() -> void:
	var log := "\n".join(_said)
	assert_array(_lines("by hand")).override_failure_message("an attack of the player stopped:\n" + log).is_empty()
	assert_int(CoreActivation.ai_refusals).override_failure_message("an attack of the computer stopped:\n" + log).is_equal(0)


## The number behind `mark` in a battle-log line.
func _number(line: Variant, mark: String) -> int:
	return str(line).get_slice(mark, 1).strip_edges().get_slice(" ", 0).to_int()


## Every volley has a throw of its own, with its own number of dice and its own hits.
func _each_volley_its_own_dice(shooters: Array) -> void:
	_nothing_stopped()
	var log := "\n".join(_said)
	var throws := _said.filter(func(l: String) -> bool: return l.contains(" hit (") or l.contains(" hits ("))   # "3 5 1 → 1 hit (4+)"
	var volleys := _lines(" fires Gun at ")
	assert_int(throws.size()).override_failure_message("%d throws for %d volleys:\n%s" % [throws.size(), volleys.size(), log]).is_equal(volleys.size())
	for shooter: String in shooters:
		assert_array(volleys.filter(func(l: String) -> bool: return l.begins_with(shooter))).override_failure_message(
			"the volley of %s is lost:\n%s" % [shooter, log]).is_not_empty()
	for i in mini(throws.size(), volleys.size()):
		assert_int(_number(volleys[i], "—")).override_failure_message("a volley did not count its own dice:\n" + log).is_equal(_number(throws[i], "→"))


## The player does not wait: Activate and the click on the target.
func _shoot(unit: GameUnit, target: GameUnit) -> void:
	await _t.start(unit)
	await _t.aim(unit, target)


func test_a_shot_during_the_computers_throw(mine: int, theirs: int, test_parameters := [[3, 5], [4, 4]]) -> void:
	var units := await _game(_gun(mine), _gun(theirs))
	await _computer_throws(units[0])
	await _shoot(units[1], units[3])
	assert_bool(_t.toast_shows(WAIT)).override_failure_message("nothing says why the shot has to wait").is_true()
	assert_int(_throws).override_failure_message("the player threw while the computer's dice were in the air").is_equal(1)
	await _land()
	assert_array(_lines("Bravo fires Gun")).is_empty()
	await _shoot(units[1], units[3])
	await _land()
	_each_volley_its_own_dice(["Bravo", "Robot One"])


func test_a_shot_during_the_computers_charge() -> void:
	var units := await _game(_gun(3), _gun(5, "Blade", 0), "S", 8.0)
	await _computer_throws(units[0])
	assert_array(_lines("charges")).override_failure_message("fixture: the computer does not charge").is_not_empty()
	await _shoot(units[1], units[3])
	assert_int(_throws).override_failure_message("the player threw while the computer's dice were in the air").is_equal(1)
	await _land()
	_nothing_stopped()
	assert_array(_lines("Bravo fires Gun")).override_failure_message("the shot was judged on the board from before the charge").is_empty()
	await _shoot(units[1], units[3])
	await _land()
	_nothing_stopped()
	assert_array(_lines("Bravo fires Gun")).is_not_empty()


## The round button under the computer's volley used to count the game first, and the volley hit after the result.
func test_the_last_round_is_not_counted_under_the_computers_volley() -> void:
	var units := await _game(_gun(3), _gun(5))
	_t.main.opr_army_manager.current_round = 4
	await _computer_throws(units[0])
	_t.main._on_next_round()
	await _t.runner.simulate_frames(3)
	assert_bool(_t.press_button(_t.main.next_round_button_label(4, true))).override_failure_message("fixture: the button's question is not open").is_true()
	await _t.runner.simulate_frames(5)
	assert_array(_lines("GAME OVER")).override_failure_message("the game was counted while the computer's dice were in the air").is_empty()
	assert_bool(_t.toast_shows(WAIT)).override_failure_message("the button did nothing and nothing says why").is_true()
	await _land()
	_each_volley_its_own_dice(["Robot One"])


## The computer's unit flies over Bravo to an objective and strikes at it on the way. A charge by hand during that flight used to
## wipe the route, and the strike was lost without a word.
func test_a_charge_by_hand_during_the_computers_flight() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var blade := _gun(2, "Blade", 0).merged({"count": 5}, true)
	var alpha := _t.unit("gff", 1, "Alpha", 1, 6, -16.0, 16.0)
	var bravo := _t.unit("gff", 1, "Bravo", 5, 1, 0.0, -2.0, blade)
	_t.unit("gff", 2, "Flyer", 1, 6, 0.0, -5.0, _gun(3, "Strafe Gun", 24, ["Crossing Strike"]), ["Flying"])
	var foe := _t.unit("gff", 2, "Foe", 5, 1, 5.0, -2.0, blade)
	foe.is_activated = true   # only the flyer is left to act
	await _ready_table()
	_t.main.solo_controller.objectives_provider = func() -> Array: return [Vector3(0, 0, 9.0 * INCH)]
	_t.main.solo_controller.objective_owner_of = func(_i: int) -> int: return 0
	await _t.start(alpha)
	_t.end(alpha)
	await _until(_acts, "the computer's turn")
	await _t.start(bravo)
	await _until(func() -> bool: return not _t.main.solo_controller.last_move_paths.is_empty(), "the flight")
	await _t.walk(bravo, 5.0 - 2.0 * SoloController.model_base_radius_m(foe.models[0]) / INCH, 0.0, CoreActivation.CAP_CHARGE)
	await _t.aim(bravo, foe, true)
	await _land()
	assert_array(_lines("Crossing Strike: Flyer passes over Bravo")).override_failure_message(
		"the strike of the flight is lost:\n" + "\n".join(_said)).is_not_empty()
	_nothing_stopped()


func test_the_buttons_of_the_dice_window(button: String, in_the_air: bool, test_parameters := [["Quick", true], ["Quick", false], ["Roll", false]]) -> void:
	var units := await _game(_gun(3), _gun(5))
	await _computer_throws(units[0])
	var pressed := []
	var press := func(_total := 0) -> void:
		pressed.append(button)
		var b: Button = _t.main.quick_roll_button if button == "Quick" else _t.main.roll_button
		if not b.disabled:
			b.pressed.emit()
	if in_the_air:
		press.call()
	else:
		_tray.roll_finnished.connect(press, CONNECT_ONE_SHOT | CONNECT_DEFERRED)
		_tray.set_physics_process(true)
		await _until(func() -> bool: return not pressed.is_empty(), "the end of the computer's throw")
		await _t.runner.simulate_frames(3)
	assert_int(_throws).override_failure_message("the button threw while the computer's dice were on the tray").is_equal(1)
	await _land()
	_each_volley_its_own_dice(["Robot One"])


## Two players, each at an own table: the other one plays with the dice window while this one's shot is in the air.
func test_dice_the_other_player_throws_by_hand() -> void:
	var units := await _game(_gun(4), _gun(4), "O")
	await _t.start(units[0])
	_tray.set_physics_process(false)
	_t.aim(units[0], units[2])
	await _until(func() -> bool: return _throws == 1, "the player's throw")
	_t.real_net().remote_dice_rolled.emit(2, [1, 1], {}, [])
	await _land()
	_each_volley_its_own_dice(["Alpha"])


## The other table asks for a roll while this one's own shot is in the air: it waits for the tray, then it is thrown and sent.
func test_a_roll_the_other_table_asks_for_waits(cleared: bool, test_parameters := [[false], [true]]) -> void:
	var units := await _game(_gun(4), _gun(4), "O")
	await _t.start(units[0])
	_tray.set_physics_process(false)
	_t.aim(units[0], units[2])
	await _until(func() -> bool: return _throws == 1, "the player's throw")
	_t.main._on_network_command("request_roll", {"req": 7, "rs": "x", "unit": units[1].unit_id, "kind": "defense", "count": 2, "target": 4,
		"purpose": "Defense save", "ask": {}}, 2)
	await _t.runner.simulate_frames(5)
	assert_int(_throws).override_failure_message("the asked roll was thrown over the dice in the air").is_equal(1)
	if cleared:   # the table is replaced: the waiting roll is not thrown on the new one
		Replaced.replace_table(_t.main)
		_tray.set_physics_process(true)
		await get_tree().create_timer(4.0).timeout
		assert_int(_throws).override_failure_message("a roll of the old table was thrown on the new one").is_equal(1)
		return
	await _land()
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "roll_result")
	assert_int(sent.size()).override_failure_message("the asked roll was never answered").is_equal(1)
	assert_int((sent[0].p.faces as Array).size()).is_equal(2)
	_each_volley_its_own_dice(["Alpha"])


## F11 starts the computer's whole side. Neither a running shot nor an open activation of the player may lie under it.
func test_f11_waits_for_the_player(shot: bool, test_parameters := [[true], [false]]) -> void:
	var units := await _game(_gun(3), _gun(5))
	await _t.start(units[0])
	_tray.set_physics_process(false)
	if shot:
		_t.aim(units[0], units[2])
		await _until(func() -> bool: return _throws == 1, "the player's throw")
	var key := InputEventKey.new()
	key.keycode = KEY_F11
	key.pressed = true
	_t.main._unhandled_key_input(key)
	await _t.runner.simulate_frames(10)
	assert_bool(_acts()).override_failure_message("the computer's side began under the player's activation").is_false()
	assert_bool(_t.toast_shows("Finish the shot first." if shot else "Alpha")).override_failure_message("F11 did nothing and nothing says why").is_true()
	if shot:
		await _land()
		_each_volley_its_own_dice(["Alpha", "Robot One"])


## The computer's question is answered while it acts, by a drag: the unit it charged has Hit & Run and steps out of the melee.
func test_the_drag_the_computers_turn_asks_for_is_taken() -> void:
	var units := await _game(_gun(3), _gun(5, "Blade", 0), "S", 8.0)
	var alpha := units[0]
	alpha.unit_properties["faction_folder"] = "custodian_brothers"
	alpha.unit_properties["special_rules"] = ["Hit & Run"]
	# Seeded dice up to the result of the melee: Alpha passes its morale test. Then the table waits for its player.
	SoloHarness.instant(_t.main)
	_t.main.seed_tray_rng(1)
	_t.main.battle_log.entry_added.connect(func(e: Dictionary) -> void:
		if str(e.text).begins_with("Melee result:"):
			SoloHarness.instant(_t.main, false))
	await _t.start(alpha)
	_t.end(alpha)
	await _until(func() -> bool: return CoreActivation.replacing(alpha), "the question after the melee")
	if not CoreActivation.replacing(alpha):
		return
	assert_bool(_acts()).override_failure_message("fixture: the computer's turn is over").is_true()
	assert_bool(await _t.start(units[1])).override_failure_message("another unit was started under the question").is_false()
	var model: Node3D = (alpha.models[0] as ModelInstance).node
	var from := model.global_position
	await _t.walk(alpha, 0.0, 2.0, CoreActivation.CAP_ADVANCE)
	assert_float(model.global_position.distance_to(from) / INCH).override_failure_message("the drag was refused:\n" + "\n".join(_said)).is_greater(1.0)
	for down: bool in [true, false]:
		var enter := InputEventKey.new()
		enter.keycode = KEY_ENTER
		enter.pressed = down
		_t.main.get_viewport().push_input(enter)
	await _until(func() -> bool: return not CoreActivation.replacing(alpha), "the end of the question")
	await _until(func() -> bool: return not _acts(), "the end of the computer's turn")
	assert_float(model.global_position.distance_to(from) / INCH).override_failure_message("the answer did not count").is_greater(1.0)
