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
const FALL_LOCK := "Place the other models within 1 in of Runner's model that fell"
const JOURNAL := preload("res://scripts/activation_journal.gd")
const RollLog := preload("res://test/support/roll_log_facade.gd")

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
		if node is PromptCard and not (node as PromptCard).ok_button.text.begins_with("Next Round"):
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


## One Morale Test for an activation: the unit's own move and its Dash both cross mines. `own` / `late` = their dice; the
## test waits for the end of the activation, after both moves, so the losses of both together leave half of the unit.
func test_one_morale_test_for_the_own_move_and_the_dash(own: Array, late: Array, left: int, test_parameters := [
		[[1, 1, 0, 0, 6], [1, 0], 1], [[1, 1, 0, 0, 6], [0, 0], 2], [[1, 0, 0, 0], [1, 0, 0, 6], 2]]) -> void:
	await _table("H", "gf", ["Dash"], 4, 1, {}, 12.0, 244)
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 0.0, 4.0, CoreActivation.CAP_ADVANCE)
	await _end_with(own)
	await _until("no Dash", func() -> bool: return _t.count("Dash: Runner rolled") == 1)
	assert_int(_morale_tests("Runner")).override_failure_message(_said()).is_equal(0)
	await _drag(1.0)
	await _end_with(late)
	await _over()
	assert_int(_tests().size()).override_failure_message("one Dangerous test for each of the two moves:\n" + _said()).is_equal(2)
	assert_int(_runner.get_alive_count()).override_failure_message(_said()).is_equal(left)
	assert_int(_morale_tests("Runner")).override_failure_message("one Morale Test:\n" + _said()).is_equal(1)


## M15: the own move's failed Morale Test waits for the step after the shot and the Dash; neither is lost to the wounds.
func test_a_failed_morale_waits_for_the_step_and_the_dash() -> void:
	await _table("H", "gf", ["Hit & Run", "Dash"], 3, 1, {}, 12.0, 244)
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 0.0, 4.0, CoreActivation.CAP_ADVANCE)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0])).is_true()   # two of three fall: at half
	assert_bool(await CoreActivation.ground_test(_t.main, _runner)).override_failure_message(_said()).is_true()
	assert_int(_runner.get_alive_count()).override_failure_message(_said()).is_equal(1)
	_t.main.seed_tray_rng(1)
	await _t.shoot(_runner, _guard)
	assert_bool(CoreActivation.last_move_open(_runner)).override_failure_message("no step after the shot:\n" + _said()).is_true()
	assert_int(_morale_tests("Runner")).override_failure_message("the own wounds rolled morale before the step:\n" + _said()).is_equal(0)
	await _drag(-2.0)   # step back out of the mines
	await _t.end(_runner)
	await _until("no Dash", func() -> bool: return _t.count("Dash: Runner rolled") == 1)
	assert_int(_t.count("Hit & Run: Runner may step after its shot")).override_failure_message("the step did not open:\n" + _said()).is_equal(1)
	assert_int(_morale_tests("Runner")).override_failure_message("morale before the Dash:\n" + _said()).is_equal(0)
	await _drag(-1.0)   # Dash on clear ground
	await _end_with([1])   # morale fails on 4+
	await _over()
	assert_int(_morale_tests("Runner")).override_failure_message("one failed Morale Test:\n" + _said()).is_equal(1)
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.begins_with("Runner fails morale"))).override_failure_message(_said()).is_true()


## M16: a save before End stores the activation start, so a load rewinds the pending wounds and the replay asks once.
func test_a_load_before_the_end_rewinds_the_pending_morale() -> void:
	await _table("H", "gf", ["Hit & Run"], 3, 1, {}, 12.0, 244)
	for c in _t.main.terrain_overlay.grid_cells.keys():
		if _t.main.terrain_overlay.grid_cells[c] == TerrainRules.TerrainType.DANGEROUS:
			_t.main.terrain_overlay.grid_cells[c] = TerrainRules.TerrainType.NONE
	for x in range(-6, 6, 3):
		_mine(x + 1.5, 1.5)
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 0.0, 6.0, CoreActivation.CAP_ADVANCE)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0])).is_true()
	assert_bool(await CoreActivation.ground_test(_t.main, _runner)).override_failure_message(_said()).is_true()
	_t.main.seed_tray_rng(1)
	await _t.shoot(_runner, _guard)
	assert_bool(_runner.unit_properties.has("dangerous_morale_pending")).is_true()
	var runner_id := _runner.unit_id
	var guard_id := _guard.unit_id
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for m: ModelInstance in u.models:
			m.node.reparent(_t.main.object_manager)
			m.node.add_to_group("selectable")
			m.node.add_to_group("opr_unit")
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	assert_int(await _t.main.save_manager.load_game(SAVE)).override_failure_message(_said()).is_equal(OK)
	_runner = _t.main.opr_army_manager.get_game_unit_by_id(runner_id)
	_guard = _t.main.opr_army_manager.get_game_unit_by_id(guard_id)
	assert_object(_runner).is_not_null()
	assert_object(_guard).is_not_null()
	for c in _t.main.terrain_overlay.grid_cells.keys():
		if _t.main.terrain_overlay.grid_cells[c] == TerrainRules.TerrainType.DANGEROUS:
			_t.main.terrain_overlay.grid_cells[c] = TerrainRules.TerrainType.NONE
	for x in range(-6, 6, 3):
		_mine(x + 1.5, 1.5)
	assert_bool(_runner.unit_properties.has("dangerous_morale_pending")).override_failure_message("the load kept a pending snapshot").is_false()
	assert_int(_runner.get_alive_count()).is_equal(3)
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 0.0, 6.0, CoreActivation.CAP_ADVANCE)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0])).is_true()
	assert_bool(await CoreActivation.ground_test(_t.main, _runner)).override_failure_message(_said()).is_true()
	_t.main.seed_tray_rng(1)
	await _t.shoot(_runner, _guard)
	await _drag(2.0)
	await _end_with([6])
	await _over()
	assert_int(_morale_tests("Runner")).override_failure_message("one Morale Test after the load:\n" + _said()).is_equal(1)


## M16: a rejoin after the own test and the shot keeps the pending wounds; the final Morale Test comes once and no test rerolls.
func test_a_rejoin_after_the_shot_keeps_the_pending_morale_once() -> void:
	await _table("H", "gf", ["Hit & Run"], 3, 1, {}, 12.0, 244)
	for c in _t.main.terrain_overlay.grid_cells.keys():
		if _t.main.terrain_overlay.grid_cells[c] == TerrainRules.TerrainType.DANGEROUS:
			_t.main.terrain_overlay.grid_cells[c] = TerrainRules.TerrainType.NONE
	for x in range(-6, 6, 3):
		_mine(x + 1.5, 1.5)
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 0.0, 6.0, CoreActivation.CAP_ADVANCE)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0])).is_true()
	assert_bool(await CoreActivation.ground_test(_t.main, _runner)).override_failure_message(_said()).is_true()
	_t.main.seed_tray_rng(1)
	await _t.shoot(_runner, _guard)
	assert_bool(CoreActivation.last_move_open(_runner)).override_failure_message("no step after the shot:\n" + _said()).is_true()
	assert_bool(_runner.unit_properties.has("dangerous_morale_pending")).override_failure_message("no pending wound snapshot").is_true()
	CoreActivation.reset_all(_t.main)   # the table loses its session (rejoin)
	assert_bool(CoreActivation.session_open(_runner.unit_id)).is_false()
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	assert_int(_morale_tests("Runner")).override_failure_message("morale before the step:\n" + _said()).is_equal(0)
	await _t.end(_runner)
	assert_bool(CoreActivation.last_move_open(_runner)).override_failure_message("the step is lost:\n" + _said()).is_true()
	await _drag(2.0)
	await _end_with([6])
	await _over()
	assert_int(_morale_tests("Runner")).override_failure_message("one Morale Test:\n" + _said()).is_equal(1)
	assert_bool(_runner.unit_properties.has("dangerous_morale_pending")).override_failure_message("the pending snapshot was not cleared").is_false()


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
			RollLog.lay.call_deferred(_t.main, [1, 1, 6]))   # two of three models fall; counts as a roll too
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


func _solo_pending_danger(epoch: int) -> void:
	await _table("S", "gf", ["Hit & Run"], 3, 1, {}, 12.0, epoch)
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if int(u.unit_properties.get("player_id", 0)) == 2:
			u.is_activated = true
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 0.0, 4.0, CoreActivation.CAP_ADVANCE)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0])).is_true()
	assert_bool(await CoreActivation.ground_test(_t.main, _runner)).override_failure_message(_said()).is_true()
	assert_int(_runner.get_alive_count()).override_failure_message(_said()).is_equal(1)
	_t.main.seed_tray_rng(1)
	await _t.shoot(_runner, _guard)
	assert_bool(CoreActivation.last_move_open(_runner)).override_failure_message("no Hit & Run step after the shot:\n" + _said()).is_true()
	SoloHarness.hold_ai_reply(_t.main, true)


## Next Round does not skip the activation's Morale Test due from its Dangerous wounds; after End it advances.
func test_next_round_waits_for_the_pending_morale() -> void:
	await _solo_pending_danger(244)
	assert_bool(JOURNAL.dangerous_pending(_runner, 1).is_empty()).override_failure_message("no pending wound snapshot").is_false()
	SoloHarness.hold_ai_reply(_t.main, false)
	assert_bool(await _t.confirm_next_round()).override_failure_message("Next Round is unavailable").is_true()
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message(_said()).is_equal(1)
	assert_bool(CoreActivation.session_open(_runner.unit_id)).is_true()
	assert_bool(CoreActivation.last_move_open(_runner)).override_failure_message("the refused Next Round closed the step:\n" + _said()).is_true()
	assert_bool(_t.toast_shows("End the activation of Runner first: a Morale Test is due.")).override_failure_message(_said()).is_true()
	assert_int(_morale_tests("Runner")).override_failure_message("the refused Next Round rolled morale:\n" + _said()).is_equal(0)
	await _end_with([6])
	await _over()
	assert_int(_morale_tests("Runner")).override_failure_message("one Morale Test:\n" + _said()).is_equal(1)
	assert_bool(JOURNAL.dangerous_pending(_runner, 1).is_empty()).override_failure_message("the pending snapshot was not cleared").is_true()
	assert_bool(await _t.confirm_next_round()).override_failure_message("Next Round is unavailable after End").is_true()
	await _until("the round does not advance", func() -> bool: return _t.main.opr_army_manager.current_round == 2)


## The hold starts at epoch 244: the older rules let Next Round move on as they did.
func test_next_round_before_244_does_not_wait_for_the_pending_morale() -> void:
	await _solo_pending_danger(243)
	assert_bool(JOURNAL.dangerous_pending(_runner, 1).is_empty()).override_failure_message("the old epoch kept no pending snapshot").is_true()
	SoloHarness.hold_ai_reply(_t.main, false)
	assert_bool(await _t.confirm_next_round()).override_failure_message("Next Round is unavailable").is_true()
	await _until("the round does not advance", func() -> bool: return _t.main.opr_army_manager.current_round == 2)


func _solo_danger_roll(dice: Array, models: int) -> void:
	await _table("S", "gf", ["Hit & Run"], models, 1, {}, 12.0, 244)
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if u != _runner:
			u.is_activated = true
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 0.0, 4.0, CoreActivation.CAP_ADVANCE)
	assert_bool(SkirmishTable.next_dice(_t.main, dice)).is_true()
	assert_bool(await CoreActivation.ground_test(_t.main, _runner)).override_failure_message(_said()).is_true()
	SoloHarness.hold_ai_reply(_t.main, true)


func _next_round_goes_on() -> void:
	SoloHarness.hold_ai_reply(_t.main, false)
	assert_bool(CoreActivation.next_round_morale_hold(_t.main)).override_failure_message("Next Round is held for a test that is not due").is_false()
	assert_bool(await _t.confirm_next_round()).override_failure_message("Next Round is unavailable").is_true()
	await _until("the round does not advance", func() -> bool: return _t.main.opr_army_manager.current_round == 2)


## A Dangerous roll that wounds nobody keeps its pending snapshot, but the core says no test is due: Next Round goes on.
func test_a_unit_that_rolled_no_one_is_not_held() -> void:
	await _solo_danger_roll([0, 0, 0], 3)
	assert_int(_lost()).override_failure_message(_said()).is_equal(0)
	await _next_round_goes_on()


## Five models that lost one are still above half: the core says no test is due and Next Round goes on.
func test_five_models_that_lost_one_are_not_held() -> void:
	await _solo_danger_roll([1, 0, 0, 0, 0], 5)
	assert_int(_runner.get_alive_count()).override_failure_message(_said()).is_equal(4)
	assert_int(_lost()).override_failure_message(_said()).is_equal(1)
	await _next_round_goes_on()


func _fought_charge_table(rules: Array, danger_z := 0.0) -> void:
	await _table("H", "gf", rules, 3, 1, BLADE, 6.0 + BASE_IN, 244)
	if danger_z != 0.0:
		_mine(1.5, danger_z - 1.5)
		_mine(4.5, danger_z - 1.5)
	else:
		for m: ModelInstance in _runner.models + _guard.models:
			m.node.global_position.z += 2.0 * INCH   # any Dash reaches the mines
	(_guard.source_data as OPRApiClient.OPRUnit).weapons.clear()   # it cannot strike back
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	if danger_z != 0.0:
		_runner.unit_properties["reanimated_round"] = _t.main.opr_army_manager.current_round
	await _t.walk(_runner, 6.0, 0.0, CoreActivation.CAP_CHARGE)


## A unit that fought and then loses a model on its Dash is spent; its mark leaves with the End, so Next Round goes on.
func test_next_round_goes_on_after_a_fought_units_dash_wound() -> void:
	await _fought_charge_table(["Dash"])
	_t.main.seed_tray_rng(1)
	_t.aim(_runner, _guard, true)
	await _until("no Dash", func() -> bool: return _t.count("Dash: Runner rolled") == 1)
	await _drag(1.0)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0])).is_true()
	assert_bool(await _t.press(_runner, "End activation")).override_failure_message(_said()).is_true()
	await _over()
	assert_int(_runner.get_alive_count()).override_failure_message("the dice of this case have two 1s:\n" + _said()).is_equal(1)
	assert_array(_t.lines.filter(func(l: String) -> bool: return l.contains("morale") and l.contains("Runner"))).override_failure_message(_said()).is_empty()
	assert_bool(JOURNAL.dangerous_pending(_runner, 1).is_empty()).override_failure_message("the spent unit kept its pending mark").is_true()
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		u.is_activated = true
	await _next_round_goes_on()


## A charge through Dangerous ground takes a wound before the fight; the End clears that older mark, so Next Round goes on.
func test_next_round_goes_on_after_a_fought_charge_through_dangerous_ground() -> void:
	await _fought_charge_table(["Dash"], 1.5)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 0, 0])).is_true()
	_t.main.seed_tray_rng(1)
	_t.aim(_runner, _guard, true)
	await _until("no Dash", func() -> bool: return _t.count("Dash: Runner rolled") == 1)
	assert_int(_runner.get_alive_count()).override_failure_message("the charge's test wounds one model:\n" + _said()).is_equal(2)
	assert_bool(await _t.press(_runner, "End activation")).override_failure_message(_said()).is_true()
	await _over()
	assert_bool(JOURNAL.dangerous_pending(_runner, 1).is_empty()).override_failure_message("the spent unit kept its older pending mark").is_true()
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		u.is_activated = true
	await _next_round_goes_on()


func _online_pending_case(leave: bool, marked: bool, spent := false) -> void:
	await _table("O", "gf", [], 1, 3, {}, 12.0, 244)
	_t.seat_guest(20.0)
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		u.is_activated = u != _guard or spent or leave or not marked
	if marked:
		_guard.models[0].wounds_current = 8
		JOURNAL.note_dangerous_pending(_t.main, _guard, 1, [1, 18], true)
	if leave:
		_t.guest_leaves()
		await _t.runner.simulate_frames(2)


## Online host: a seated guest's open activation with a due test holds; an absent owner, no mark or a spent unit does not.
func test_next_round_holds_a_guest_units_pending_morale(leave: bool, marked: bool, spent: bool, test_parameters := [
		[false, true, false], [true, true, false], [false, false, false], [false, true, true]]) -> void:
	await _online_pending_case(leave, marked, spent)
	var held := CoreActivation.next_round_morale_hold(_t.main)
	if marked and not leave and not spent:
		assert_bool(held).override_failure_message(_said()).is_true()
		assert_int(_t.main.opr_army_manager.current_round).override_failure_message(_said()).is_equal(1)
		assert_bool(JOURNAL.dangerous_pending(_guard, 1).is_empty()).is_false()
		assert_bool(_t.toast_shows("End the activation of Guard first: a Morale Test is due.")).override_failure_message(_said()).is_true()
	else:
		assert_bool(held).override_failure_message("a spent, absent or unmarked unit holds Next Round").is_false()
		assert_bool(await _t.confirm_next_round()).override_failure_message("Next Round is unavailable").is_true()
		await _until("the round does not advance", func() -> bool: return _t.main.opr_army_manager.current_round == 2)


## An AI-owned unit's mark is not a player's activation waiting on its Morale Test.
func test_next_round_does_not_hold_an_ai_units_pending_morale() -> void:
	await _table("S", "gf", [], 1, 3, {}, 12.0, 244)
	for u: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if int(u.unit_properties.get("player_id", 0)) == 2:
			u.is_activated = true
	JOURNAL.note_dangerous_pending(_t.main, _guard, 1, [2, 2], true)
	assert_bool(await _t.confirm_next_round()).override_failure_message("Next Round is unavailable").is_true()
	await _until("the round does not advance", func() -> bool: return _t.main.opr_army_manager.current_round == 2)


## A seed whose tray rolls a failed jump (the first die a 1) with no fall wound (the six fall dice 4+).
func _seed_fall(main_node: Node) -> bool:
	for s in range(1, 100000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if rng.randi_range(1, 6) != 1:
			continue
		var clear := true
		for i in 5:
			rng.randi_range(1, 6)
		for i in 6:
			if rng.randi_range(1, 6) <= 3:
				clear = false
				break
		if clear:
			main_node.seed_tray_rng(s)
			return true
	return false


func _fall_table(epoch: int, dash: bool, danger := true) -> Array:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(epoch)
	SoloHarness.generated_board(_t.main, 7, "")
	var l := SkirmishTable.ledge(7, 6.0)
	assert_array(l).override_failure_message("board 7 has no 6 in ledge").is_not_empty()
	if l.is_empty():
		return []
	_runner = _t.unit("gff", 1, "Runner", 4, 1, 0.0, 0.0, {}, ["Dash"] if dash else [])
	_runner.unit_properties["faction_folder"] = "custodian_brothers"
	_t.unit("gff", 2, "Guard", 1, 18, 12.0, 0.0, BLADE)
	var spots := [Vector3.ZERO, Vector3(-1.35 * INCH, 0, 0), Vector3(-0.675 * INCH, 0, 1.169 * INCH),
		Vector3(-0.675 * INCH, 0, -1.169 * INCH)]
	for i in _runner.models.size():
		(_runner.models[i] as ModelInstance).node.global_position = l[0] + spots[i]
	if danger:
		var o: Node3D = _t.main.terrain_overlay
		o.grid_cells[o.world_to_cell(l[0])] = TerrainRules.TerrainType.DANGEROUS
	return [l[0], l[1]]


## After a fall's regroup, End goes on with the Dash and the Morale Test the activation still owes, without a second jump.
func test_a_fall_regroup_keeps_the_end_sequence(dash: bool, test_parameters := [[false], [true]]) -> void:
	var l := await _fall_table(244, dash)
	if l.is_empty():
		return
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0, 0])).is_true()
	assert_bool(await CoreActivation.ground_test(_t.main, _runner)).override_failure_message(_said()).is_true()
	assert_int(_runner.get_alive_count()).override_failure_message(_said()).is_equal(2)
	assert_bool(JOURNAL.dangerous_pending(_runner, 1).is_empty()).override_failure_message("no pending wound snapshot").is_false()
	var dropper := _runner.get_alive_models()[0]
	_t.main.seed_tray_rng(0)
	assert_bool(_seed_fall(_t.main)).is_true()
	_runner.unit_properties["moved_round"] = 1
	await _t.drop(dropper, l[1], 3.0)
	await _t.press(_runner, "End activation")
	assert_int(_t.count("Falling: Runner model")).override_failure_message(_said()).is_equal(1)
	assert_int(_t.count(FALL_LOCK)).override_failure_message(_said()).is_equal(1)
	assert_bool(_runner.is_activated).is_false()
	assert_bool(CoreActivation.fall_pending(_runner.unit_id)).is_true()
	assert_bool(JOURNAL.dangerous_pending(_runner, 1).is_empty()).is_false()
	var jumps := _t.count("Jump: Runner model")
	assert_bool(await _t.press(_runner, "Place for me")).override_failure_message("no Place for me:\n" + _said()).is_true()
	if dash:
		await _t.end(_runner)
		await _until("no Dash", func() -> bool: return _t.count("Dash: Runner rolled") == 1)
		assert_bool(_runner.is_activated).override_failure_message("the End closed under the Dash:\n" + _said()).is_false()
		assert_bool(CoreActivation.last_move_open(_runner)).override_failure_message("no Dash:\n" + _said()).is_true()
		assert_int(_morale_tests("Runner")).override_failure_message("morale before the Dash:\n" + _said()).is_equal(0)
		assert_bool(JOURNAL.dangerous_pending(_runner, 1).is_empty()).is_false()
		var v := Vector2(l[1].x - dropper.node.global_position.x, l[1].z - dropper.node.global_position.z)
		var step_in := clampf(v.length() / INCH * 0.5, 0.2, 0.5)
		var dir := v.normalized() if v.length() > 0.001 else Vector2(1, 0)
		await _t.walk(_runner, dir.x * step_in, dir.y * step_in, CoreActivation.CAP_ADVANCE)
		await _end_with([6])
		await _over()
	else:
		await _end_with([6])
		await _over()
	assert_int(_morale_tests("Runner")).override_failure_message("one Morale Test:\n" + _said()).is_equal(1)
	assert_bool(JOURNAL.dangerous_pending(_runner, 1).is_empty()).override_failure_message("the pending snapshot was not cleared").is_true()
	assert_int(_t.count("Jump: Runner model")).override_failure_message("the fall's jump rolled again:\n" + _said()).is_equal(jumps)


## No Dangerous wounds, no test: after the regroup the End closes as it did before.
func test_a_fall_regroup_without_a_test_closes() -> void:
	var l := await _fall_table(244, false, false)
	if l.is_empty():
		return
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	var dropper := _runner.get_alive_models()[0]
	assert_bool(_seed_fall(_t.main)).is_true()
	_runner.unit_properties["moved_round"] = 1
	await _t.drop(dropper, l[1], 3.0)
	await _t.press(_runner, "End activation")
	assert_int(_t.count(FALL_LOCK)).override_failure_message(_said()).is_equal(1)
	assert_bool(await _t.press(_runner, "Place for me")).override_failure_message("no Place for me:\n" + _said()).is_true()
	assert_int(_morale_tests("Runner")).is_equal(0)
	await _t.end(_runner)
	assert_bool(_runner.is_activated).override_failure_message("the End did not close:\n" + _said()).is_true()
	assert_bool(CoreActivation.last_move_open(_runner)).is_false()
	assert_int(_morale_tests("Runner")).override_failure_message("a Morale Test was due:\n" + _said()).is_equal(0)


## The resumed End sequence starts at epoch 244: the older rules still close after the regroup as before.
func test_a_fall_regroup_before_244_does_not_resume_the_end_sequence() -> void:
	var l := await _fall_table(243, true)
	if l.is_empty():
		return
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 0, 0])).is_true()
	assert_bool(await CoreActivation.ground_test(_t.main, _runner)).override_failure_message(_said()).is_true()
	var dropper := _runner.get_alive_models()[0]
	assert_bool(_seed_fall(_t.main)).is_true()
	_runner.unit_properties["moved_round"] = 1
	await _t.drop(dropper, l[1], 3.0)
	await _t.press(_runner, "End activation")
	assert_bool(CoreActivation.fall_pending(_runner.unit_id)).is_true()
	assert_bool(await _t.press(_runner, "Place for me")).override_failure_message("no Place for me:\n" + _said()).is_true()
	await _t.end(_runner)
	assert_bool(_runner.is_activated).override_failure_message("the old epoch kept the End open:\n" + _said()).is_true()
	assert_bool(CoreActivation.last_move_open(_runner)).is_false()
	assert_int(_t.count("Dash: Runner rolled")).override_failure_message("the old epoch opened a Dash:\n" + _said()).is_equal(0)
