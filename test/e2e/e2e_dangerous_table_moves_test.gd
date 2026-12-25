extends GdUnitTestSuite
## The moves the table makes itself cross Dangerous terrain like any other (GF / AoF Core Rules v3.6.1 p. 1): a player's step after
## a shot, a player's Dash and the computer's Dash. The core counts and rolls the unit's test from the way the table reports.
## Real: the main scene, the terrain overlay, the card's Activate and End, the shot, the drags, the computer's activation.

const INCH := 0.0254
const BASE_IN := 32.0 / 25.4
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const SAVE := "user://test_dangerous_table_moves.json"
const GROUND := "%s takes one Dangerous terrain test for the whole unit"

var _t: SkirmishTable
var _runner: GameUnit
var _guard: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## `seat`: "H" two players at one table, "S" against the computer, "O" online as the host, "G" online as the guest. The Runner
## (`models` of Tough `tough`, a row that ends at the origin), the Guard `gap` inches away; Dangerous ground from 3" to 6" beside
## the Runner.
func _table(seat: String, sys: String, rules: Array, models := 1, tough := 9, gun := RIFLE, gap := 12.0, epoch := 199) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	_t.need_epoch(epoch)
	if seat == "G":
		_t.net.is_host = false
	_t.main.child_entered_tree.connect(func(node: Node) -> void:
		if node is PromptCard:   # the questions of other rules are answered with no
			node.call_deferred("resolve", false))
	_runner = _t.unit(sys, 1, "Runner", models, tough, 0.0, -1.2 * (models - 1), gun, rules)
	_runner.unit_properties["faction_folder"] = {"aof": "high_elves", "aofs": "dark_elves"}.get(sys, "custodian_brothers")
	_guard = _t.unit(sys, 2, "Guard", 1, 18, gap, 0.0, BLADE)
	_t.unit(sys, 1, "Spare", 1, 3, -16.0, 14.0)
	_t.unit(sys, 2, "Far", 1, 1, 16.0, 20.0, BLADE)
	for x in range(-6, 12, 3):
		_mine(x + 1.5, 4.5)


func _mine(x_in: float, z_in: float) -> void:
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(x_in * INCH, 0, z_in * INCH))] = TerrainRules.TerrainType.DANGEROUS


func _said() -> String:
	return "\n".join(_t.lines)


func _until(what: String, done: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	assert_bool(done.call()).override_failure_message("%s:\n%s" % [what, _said()]).is_true()


func _shoot() -> void:
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	_t.main.seed_tray_rng(1)
	await _t.shoot(_runner, _guard)


func _drag(dz: float, only: Array = []) -> void:
	await _t.walk(_runner, 0.0, dz, int(_t.main.object_manager._movement_cap), only)


func _end(seed := 1) -> void:
	_t.main.seed_tray_rng(seed)
	assert_bool(await _t.press(_runner, "End activation")).override_failure_message("no End button:\n" + _said()).is_true()


func _over() -> void:
	await _until("the activation does not end", func() -> bool: return _runner.is_activated)


## The dice lines of the Runner's Dangerous tests: how many dice, and how many 1s.
func _tests() -> Array:
	return _t.lines.filter(func(l: String) -> bool: return l.ends_with("(each 1)")).map(func(l: String) -> Array:
		var faces: PackedStringArray = l.split(": ")[1].split(" → ")[0].split(" ")
		return [faces.size(), Array(faces).count("1")])


func _lost() -> int:
	return _runner.models.reduce(func(sum: int, m: ModelInstance) -> int: return sum + m.wounds_max - m.wounds_current, 0)


func _one_test(dice: int) -> void:
	var tests := _tests()
	assert_int(tests.size()).override_failure_message("one Dangerous test, not %d:\n%s" % [tests.size(), _said()]).is_equal(1)
	if tests.size() == 1:
		assert_int(tests[0][0]).is_equal(dice)
		assert_int(_lost()).override_failure_message("each 1 is a wound:\n" + _said()).is_equal(tests[0][1])
	assert_int(_t.count(GROUND % "Runner")).override_failure_message("the log does not name the test:\n" + _said()).is_equal(1)
	assert_array(_t.lines.filter(func(l: String) -> bool: return l.contains("from dangerous terrain"))).override_failure_message(_said()) \
		.is_equal([] if _lost() == 0 else ["Runner takes %d wound%s from dangerous terrain" % [_lost(), "" if _lost() == 1 else "s"]])


func test_the_players_step_after_a_shot_is_tested(seat: String, sys: String, test_parameters := [["H", "gf"], ["S", "gff"], ["O", "aof"], ["G", "aofs"]]) -> void:
	await _table(seat, sys, ["Harassing" if sys == "aofs" else "Hit & Run"])
	await _shoot()
	await _drag(3.0)
	await _end()
	await _over()
	_one_test(9)


## Clear ground, a Flying unit and a game of the older rules roll nothing.
func test_what_owes_no_test(rules: Array, dz: float, epoch: int, test_parameters := [
		[["Hit & Run"], -3.0, 199], [["Hit & Run", "Flying"], 3.0, 199], [["Hit & Run"], 3.0, 198]]) -> void:
	await _table("H", "gf", rules, 1, 9, RIFLE, 12.0, epoch)
	await _shoot()
	await _drag(dz)
	await _end()
	await _over()
	assert_array(_tests()).override_failure_message(_said()).is_empty()


## A model that stands in the mines and stays there owes nothing while the others step over clear ground.
func test_a_model_that_stays_in_the_mines_owes_nothing(all: bool, test_parameters := [[false], [true]]) -> void:
	await _table("H", "gf", ["Hit & Run"], 3, 1)
	_runner.models[0].node.global_position.z -= 0.7 * INCH
	await _shoot()
	_mine(-1.5, -4.5)   # under the last model only, after the activation's own test
	_mine(1.5, -4.5)
	await _t.walk(_runner, 1.0, 0.0, int(_t.main.object_manager._movement_cap), [] if all else _runner.models.slice(1))
	await _end()
	await _over()
	assert_int(_t.count("Hit & Run: Runner steps up to")).override_failure_message("no step:\n" + _said()).is_equal(1)
	assert_int(_tests().size()).override_failure_message(_said()).is_equal(1 if all else 0)


## Two of three models lost on the way: one Morale Test when the activation ends.
func test_the_wounds_count_for_morale_at_the_end() -> void:
	await _table("H", "gf", ["Hit & Run"], 3, 1)
	await _shoot()
	await _drag(2.5)
	await _end(3)   # its first two dice are 1s
	await _over()
	_one_test(3)
	assert_int(_runner.get_alive_count()).override_failure_message("the dice of this case have two 1s:\n" + _said()).is_equal(1)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("morale") and l.contains("Runner")).size()) \
		.override_failure_message("one Morale Test:\n" + _said()).is_equal(1)


## One Morale Test for an activation: the unit's own move and its Dash both cross mines. `own` / `late` = their dice, `at_dash` = the
## test comes only after the Dash, because the losses of both together leave half of the unit.
func test_one_morale_test_for_the_own_move_and_the_dash(own: Array, late: Array, left: int, at_dash: bool, test_parameters := [
		[[1, 1, 0, 0, 6], [1, 0], 1, false], [[1, 1, 0, 0, 6], [0, 0], 2, false], [[1, 0, 0, 0], [1, 0, 0, 6], 2, true]]) -> void:
	await _table("H", "gf", ["Dash"], 4, 1, {})
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 0.0, 4.0, CoreActivation.CAP_ADVANCE)
	await _end_with(own)
	await _until("no Dash", func() -> bool: return _t.count("Dash: Runner rolled") == 1)
	assert_int(_morale_tests("Runner")).override_failure_message(_said()).is_equal(0 if at_dash else 1)
	await _drag(1.0)
	await _end_with(late)
	await _over()
	assert_int(_tests().size()).override_failure_message("one Dangerous test for each of the two moves:\n" + _said()).is_equal(2)
	assert_int(_runner.get_alive_count()).override_failure_message(_said()).is_equal(left)
	assert_int(_morale_tests("Runner")).override_failure_message("one Morale Test:\n" + _said()).is_equal(1)


func _end_with(dice: Array) -> void:
	assert_bool(SkirmishTable.next_dice(_t.main, dice)).is_true()
	assert_bool(await _t.press(_runner, "End activation")).override_failure_message("no End button:\n" + _said()).is_true()


func _morale_tests(who: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.begins_with(who + " passes morale") or l.begins_with(who + " fails morale")).size()


## A second End while the dice of the Morale Test roll waits for them, as it does for those of the test before it: after the step,
## and after an own test that was rolled before a spell (`own`: its session note, two of three models lost).
func test_a_second_end_waits_for_the_morale_test(own: bool, test_parameters := [[false], [true]]) -> void:
	await _table("H", "gf", [] if own else ["Hit & Run"], 3, 1, {} if own else RIFLE)
	if own:
		assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
		for i in 2:
			_runner.models[i].wounds_current = 0
			_runner.models[i].is_alive = false
		CoreActivation._sessions[_runner.unit_id]["ground_before"] = [3, 3]
	else:
		await _shoot()
		await _drag(2.5)
	SoloHarness.instant(_t.main, false)
	var rolls := [0]
	_t.main.dice_roller_control.roll_started.connect(func() -> void:
		rolls[0] += 1
		if not own and rolls[0] == 1:
			_t.main.dice_roller_control.show_faces.call_deferred([1, 1, 6]))   # two of three models fall; counts as a roll too
	_t.press(_runner, "End activation")
	await _until("no Morale Test", func() -> bool: return rolls[0] == (1 if own else 3))
	assert_int(_t.count("Runner takes 2 wounds from dangerous terrain")).override_failure_message(_said()).is_equal(0 if own else 1)
	assert_int(_morale_tests("Runner")).override_failure_message("its dice still roll:\n" + _said()).is_equal(0)
	await _t.end(_runner)
	assert_bool(_runner.is_activated).override_failure_message("the second End closed the activation under the dice:\n" + _said()).is_false()
	await _over()
	assert_int(_morale_tests("Runner")).override_failure_message(_said()).is_equal(1)
	assert_int(_t.count("Runner activated")).override_failure_message(_said()).is_equal(1)


## Online the other player reads the wounds of the step and the Morale Test they cause.
func test_the_other_player_reads_it(seat: String, test_parameters := [["O"], ["G"]]) -> void:
	await _table(seat, "gf", ["Hit & Run"], 3, 1)
	await _shoot()
	await _drag(2.5)
	await _end(3)
	await _over()
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_log_event").map(
		func(f: Dictionary) -> String: return str(f.p.a[1]))
	for line: String in ["Runner takes 2 wounds from dangerous terrain", "Runner passes morale", "Runner fails morale"]:
		assert_int(sent.filter(func(l: String) -> bool: return l.begins_with(line)).size()) \
			.override_failure_message("%s, sent to the other player: %s" % [line, sent]).is_equal(_t.lines.filter(func(l: String) -> bool: return l.begins_with(line)).size())
	assert_int(_morale_tests("Runner")).override_failure_message(_said()).is_equal(1)


## The round ends, or a load replaces the table, while the dice of the step roll: the old End ends nothing there.
func test_an_end_does_not_outlive_its_table(event: String, test_parameters := [["round"], ["load"]]) -> void:
	await _table("G" if event == "round" else "H", "gf", ["Hit & Run"])
	if event == "load":
		assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await _shoot()
	await _drag(3.0)
	SoloHarness.instant(_t.main, false)
	var seen := {"roll": false, "over": false}
	_t.main.dice_roller_control.roll_started.connect(func() -> void: seen["roll"] = true, CONNECT_ONE_SHOT)
	(func() -> void:
		await _t.press(_runner, "End activation")
		seen["over"] = true).call()
	await _until("no dice", func() -> bool: return seen["roll"])
	if event == "round":
		_t.net.sync_round_advance()   # the host pressed Next Round
	else:
		assert_int(await _t.main.save_manager.load_game(SAVE)).override_failure_message(_said()).is_equal(OK)
	await _until("the End never returns", func() -> bool: return seen["over"])
	assert_bool(_runner.is_activated).override_failure_message("the old End ends an activation that is gone:\n" + _said()).is_false()
	assert_int(_t.count("Runner activated")).override_failure_message(_said()).is_equal(0)


func test_a_players_dash_is_tested() -> void:
	await _table("H", "gf", ["Dash"], 1, 9, {})
	_runner.models[0].node.global_position.z = 2.0 * INCH   # any Dash reaches the mines
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _end()
	await _until("no Dash", func() -> bool: return _t.count("Dash: Runner rolled") == 1)
	await _drag(1.0)
	await _end()
	await _over()
	_one_test(9)


## The step's test destroys the unit: the Dash it would still have is not offered.
func test_a_destroyed_unit_does_not_dash() -> void:
	await _table("H", "gf", ["Hit & Run", "Dash"], 1, 1)
	await _shoot()
	await _drag(3.0)
	assert_bool(SkirmishTable.next_dice(_t.main, [1])).is_true()
	assert_bool(await _t.press(_runner, "End activation")).override_failure_message(_said()).is_true()
	await _over()
	assert_int(_runner.get_alive_count()).override_failure_message(_said()).is_equal(0)
	assert_int(_t.count("Dash: Runner rolled")).override_failure_message(_said()).is_equal(0)


## A unit that was in melee takes no Morale Test from wounds at the end of its activation.
func test_no_morale_test_after_a_melee() -> void:
	await _table("H", "gf", ["Dash"], 3, 1, BLADE, 6.0 + BASE_IN)
	for m: ModelInstance in _runner.models + _guard.models:
		m.node.global_position.z += 2.0 * INCH   # any Dash reaches the mines
	(_guard.source_data as OPRApiClient.OPRUnit).weapons.clear()   # it cannot strike back
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 6.0, 0.0, CoreActivation.CAP_CHARGE)
	_t.main.seed_tray_rng(1)
	_t.aim(_runner, _guard, true)
	await _until("no Dash", func() -> bool: return _t.count("Dash: Runner rolled") == 1)
	await _drag(1.0)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0])).is_true()
	assert_bool(await _t.press(_runner, "End activation")).override_failure_message(_said()).is_true()
	await _over()
	assert_int(_runner.get_alive_count()).override_failure_message("the dice of this case have two 1s:\n" + _said()).is_equal(1)
	assert_array(_t.lines.filter(func(l: String) -> bool: return l.contains("morale") and l.contains("Runner"))).override_failure_message(_said()).is_empty()


## The wounds a unit ignores are not in the sentence after its test, here that of its own move before the shot.
func test_the_log_tells_the_wounds_the_unit_takes() -> void:
	await _table("H", "gf", ["Regeneration"])
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 0.0, 3.0, CoreActivation.CAP_ADVANCE)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0, 0, 0, 0, 0, 0, 0, 6, 2])).is_true()   # two 1s, and it ignores one of the two wounds
	await _t.shoot(_runner, _guard)
	assert_int(_lost()).override_failure_message(_said()).is_equal(1)
	assert_array(_t.lines.filter(func(l: String) -> bool: return l.contains(" takes ") and l.ends_with("from dangerous terrain"))) \
		.override_failure_message(_said()).is_equal(["Runner takes 1 wound from dangerous terrain"])


## A Hero whose unit fell: the log names him, before the dice and after them, in his own move and in his step after the shot.
func test_a_lone_hero_takes_the_test_under_his_own_name(late: bool, test_parameters := [[false], [true]]) -> void:
	await _table("H", "gf", [])
	var captain := _t.unit("gf", 1, "Captain", 1, 9, 0.0, 0.0, RIFLE, ["Hero", "Hit & Run"] if late else ["Hero"])
	captain.unit_properties["faction_folder"] = "custodian_brothers"
	EquipmentDistributor.attach_hero_to_unit(captain, _runner)
	_runner.models[0].is_alive = false
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	if not late:
		await _t.walk(_runner, 0.0, 3.0, CoreActivation.CAP_ADVANCE, captain.models)
	_t.main.seed_tray_rng(1)
	await _t.shoot(_runner, _guard)
	if late:
		await _drag(3.0, captain.models)
		await _end()
		await _over()
	var ones: int = _tests()[0][1] if not _tests().is_empty() else 0
	assert_int(ones).override_failure_message("the dice of this case hold a 1:\n" + _said()).is_greater(0)
	assert_array(_t.lines.filter(func(l: String) -> bool: return l.contains("Dangerous terrain test") or l.contains("from dangerous terrain"))) \
		.override_failure_message(_said()).is_equal([GROUND % "Captain" + " (9 dice)", "Captain takes %d wound%s from dangerous terrain" % [ones, "" if ones == 1 else "s"]])


## The wounds of the computer's Dash count for a Morale Test at the end of its activation.
func test_the_computers_dash_is_followed_by_morale() -> void:
	var raider := await _raider(3)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0])).is_true()
	assert_object(await SoloHarness.activate_one_ai(_t.main)).is_same(raider)
	assert_int(raider.get_alive_count()).override_failure_message("the dice of this case have two 1s:\n" + _said()).is_equal(1)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("morale") and l.contains("Raider")).size()) \
		.override_failure_message("one Morale Test:\n" + _said()).is_equal(1)


## Its own test and its Dash's in one activation: the core makes both moves and asks for one Morale Test.
func test_the_computer_takes_one_morale_test_for_both() -> void:
	var raider := await _raider(4)
	for m: ModelInstance in raider.models:
		m.node.global_position.z = -19.5 * INCH   # it activates in the mines
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0, 0])).is_true()
	assert_object(await SoloHarness.activate_one_ai(_t.main)).is_same(raider)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.begins_with(GROUND % "Raider")).size()).override_failure_message(_said()).is_greater(0)
	assert_int(raider.get_alive_count()).override_failure_message(_said()).is_less_equal(2)
	if not raider.is_destroyed():
		assert_int(_morale_tests("Raider")).override_failure_message("one Morale Test:\n" + _said()).is_equal(1)


## The computer's Raider behind a strip of mines from edge to edge, next to act.
func _raider(models: int) -> GameUnit:
	await _table("S", "gf", [])
	var raider := _t.unit("gf", 2, "Raider", models, 1, 0.0, -21.7, BLADE, ["Dash"])
	raider.unit_properties["faction_folder"] = "custodian_brothers"
	for i in models:
		raider.models[i].node.global_position = Vector3(1.4 * i * INCH, 0.0, -21.7 * INCH)
	for u: GameUnit in _t.main.opr_army_manager.game_units.values():
		u.is_activated = int(u.unit_properties["player_id"]) == 2 and u != raider
	for x in range(-36, 36, 3):
		_mine(x + 1.5, -19.5)
	return raider


## The computer's Dash after an activation with no test and no shot, the only case where the table makes that step itself: it holds
## behind a strip of mines from edge to edge, and any Dash enters it.
func test_the_computers_dash_is_tested() -> void:
	var raider := await _raider(1)
	assert_object(await SoloHarness.activate_one_ai(_t.main)).is_same(raider)
	var dash := _t.lines.find_custom(func(l: String) -> bool: return l.begins_with("Dash: Raider rolled"))
	assert_int(dash).override_failure_message("the computer does not dash:\n" + _said()).is_not_equal(-1)
	var tests := _t.lines.filter(func(l: String) -> bool: return l.begins_with(GROUND % "Raider"))
	assert_int(tests.size()).override_failure_message("one test, for the Dash:\n" + _said()).is_equal(1)
	assert_bool(_t.lines.find(tests[0] if not tests.is_empty() else "") > dash).override_failure_message(
		"its own move was not clear:\n" + _said()).is_true()
