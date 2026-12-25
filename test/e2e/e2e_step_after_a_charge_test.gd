extends GdUnitTestSuite
## Hit & Run, Hit & Run Fighter, Harassing, Guerrilla and their Enhanced forms (GF / AoF army books 3.6.1) also give their step to a
## player's unit that charged: after the fight, morale and the move back the player drags it, Enter confirms, Esc stays.
## Real: the main scene, the card's Activate and End, the drag into contact, the Fight click on the enemy, the keys.

const INCH := 0.0254
const BASE_IN := 32.0 / 25.4
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const FIXTURE := "res://test/fixtures/card_list_gf_custodian_brothers_1000.json"
const STEP := "Enter to confirm, Esc to stay."

var _t: SkirmishTable
var _runner: GameUnit
var _guard: GameUnit
var _far: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## `seat`: "H" two players at one table, "S" against the computer, "O" online as the host, "G" online as the guest.
func _boot(seat: String) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	_t.need_epoch(199)
	if seat == "G":
		_t.net.is_host = false
	_t.main.child_entered_tree.connect(_decline)
	# The dice fall at once; from the melee result on the table waits for its player.
	_t.main.battle_log.entry_added.connect(func(entry: Dictionary) -> void:
		if str(entry["text"]).begins_with("Melee result:"):
			SoloHarness.instant(_t.main, false))


## The Runner 6" from the Guard, which has only a gun, and a second unit on each side that keeps the round going.
func _table(seat: String, sys: String, rules: Array, faction: String) -> void:
	await _boot(seat)
	_runner = _t.unit(sys, 1, "Runner", 1, 9, -6.0 - BASE_IN, 0.0, BLADE, rules)
	_runner.unit_properties["faction_folder"] = faction
	_t.unit(sys, 1, "Spare", 1, 3, -16.0, 14.0)
	_enemy(sys)


func _enemy(sys: String) -> void:
	_guard = _t.unit(sys, 2, "Guard", 1, 18, 0.0, 0.0)
	_far = _t.unit(sys, 2, "Far", 1, 1, 16.0, 20.0, BLADE)


## The questions of other rules (a push in the skirmish games) are answered with no.
func _decline(node: Node) -> void:
	if node is PromptCard:
		node.call_deferred("resolve", false)


func _said() -> String:
	return "\n".join(_t.lines)


func _x() -> float:
	return (_runner.models[0] as ModelInstance).node.global_position.x / INCH


func _until(what: String, done: Callable) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	assert_bool(done.call()).override_failure_message("%s:\n%s" % [what, _said()]).is_true()


func _key(code: Key) -> void:
	for down: bool in [true, false]:
		var key := InputEventKey.new()
		key.keycode = code
		key.pressed = down
		_t.main.get_viewport().push_input(key)


## The drag into contact and the click on the enemy; the move back after the fight is left to the game.
func _charge() -> void:
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	var all := _runner.get_alive_models_with_attached()
	await _t.walk(_runner, -BASE_IN - _x(), 0.0, CoreActivation.CAP_CHARGE, all)
	await _until("the models do not come to rest", func() -> bool: return all.all(func(m: ModelInstance) -> bool:
		return not m.node.has_meta("drop_tween") or not (m.node.get_meta("drop_tween") as Tween).is_running()))
	assert_float(_x()).override_failure_message("the drag was refused:\n" + _said()).is_equal_approx(-BASE_IN, 0.05)
	_t.main.seed_tray_rng(1)
	_t.aim(_runner, _guard, true)
	await _until("no move back after the fight", func() -> bool: return CoreActivation.replacing(_runner) and _t.toast_shows("Consolidation: drag"))
	_key(KEY_ESCAPE)


func _asked(rule: String, inches: int) -> void:
	await _until("the step is not asked", func() -> bool: return CoreActivation.replacing(_runner) and _t.toast_shows(STEP))
	assert_bool(_t.toast_shows("%s: drag %s up to %d\". Enter" % [rule, _runner.get_name(), inches])).override_failure_message("another question").is_true()
	assert_float(_x()).override_failure_message("asked before the move back:\n" + _said()).is_equal_approx(-BASE_IN - 1.0, 0.05)
	assert_bool(_other_side_acted()).override_failure_message("the other side acts before the step:\n" + _said()).is_false()


func _spent() -> bool:
	return int(_runner.unit_properties.get("hit_and_run_round", -1)) == 1


func _other_side_acted() -> bool:
	return _guard.is_activated or _far.is_activated


func _over(seat: String) -> void:
	await _until("the activation does not end", func() -> bool: return _runner.is_activated and not CoreActivation.replacing(_runner))
	if seat == "H":
		assert_int(RoundHarness.hotseat_side_on_turn(_t.main)).override_failure_message(_said()).is_equal(2)
	if seat == "S":
		await _until("no reply of the computer", _other_side_acted)


func test_the_step_is_dragged_after_the_charge(seat: String, sys: String, rules: Array, faction: String, inches: int, test_parameters := [
		["H", "gf", ["Hit & Run"], "custodian_brothers", 3], ["S", "gff", ["Hit & Run"], "custodian_brothers", 3], ["O", "gf", ["Hit & Run Fighter"], "alien_hives", 3],
		["G", "aof", ["Hit & Run"], "high_elves", 3], ["H", "gff", ["Guerrilla"], "rebel_guerrillas", 3], ["S", "aofs", ["Harassing", "Enhanced Harassing"], "dark_elves", 6]]) -> void:
	await _table(seat, sys, rules, faction)
	await _charge()
	await _asked(rules.back(), inches)
	var from := _x()
	await _t.walk(_runner, 0.5 - inches, 0.0, int(_t.main.object_manager._movement_cap))
	_key(KEY_ENTER)
	await _over(seat)
	assert_float(from - _x()).override_failure_message(_said()).is_equal_approx(inches - 0.5, 0.05)
	assert_int(_t.count("%s: Runner steps up to %d\" out of the melee" % [rules.back(), inches])).override_failure_message(_said()).is_equal(1)
	assert_bool(_spent()).is_true()


func test_escape_leaves_the_unit_where_it_stands() -> void:
	await _table("H", "gf", ["Hit & Run"], "custodian_brothers")
	await _charge()
	await _asked("Hit & Run", 3)
	var from := _x()
	await _t.walk(_runner, -2.0, 0.0, int(_t.main.object_manager._movement_cap))
	_key(KEY_ESCAPE)
	await _over("H")
	assert_float(_x()).is_equal_approx(from, 0.01)
	assert_int(_t.count("Hit & Run: Runner stays put")).override_failure_message(_said()).is_equal(1)
	assert_bool(_spent()).is_false()


## Auto moves and fights by itself; the step stays the player's choice, as after an Auto shot.
func test_an_auto_charge_asks_for_the_step() -> void:
	await _table("H", "gf", ["Hit & Run"], "custodian_brothers")
	assert_bool(await _t.start(_runner)).is_true()
	SoloHarness.auto_verb(_t.main, _runner, AiDecision.Action.CHARGE, _guard)
	await _asked("Hit & Run", 3)
	assert_int(_t.count("Consolidation: drag")).override_failure_message(_said()).is_equal(0)
	var from := _x()
	await _t.walk(_runner, -2.0, 0.0, int(_t.main.object_manager._movement_cap))
	_key(KEY_ENTER)
	await _over("H")
	assert_float(from - _x()).override_failure_message(_said()).is_equal_approx(2.0, 0.05)


func test_an_imported_unit() -> void:
	await _boot("H")
	assert_bool(_t.main.set_table_system("gf", "P1")).is_true()
	await _t.import_list(FIXTURE, 1)
	await _t.runner.simulate_frames(4)
	var all: Array = _t.main.opr_army_manager.game_units.values()
	_runner = all.filter(func(g: GameUnit) -> bool: return g.get_name() == "Prosecution Sisters")[0]
	for u: GameUnit in [_runner] + _runner.get_attached_heroes():   # the whole joined unit
		u.unit_properties["special_rules"] = (u.unit_properties.get("special_rules", []) as Array) + ["Hit & Run"]
	for g: GameUnit in all:
		var mine: bool = g == _runner or g.get_attached_to() == _runner
		for j in g.models.size():
			(g.models[j] as ModelInstance).node.global_position = Vector3((-6.0 - BASE_IN if mine else -30.0) * INCH, 0.0,
				(j * 1.6 - (2.0 if mine and g != _runner else 0.0) + (0.0 if mine else 3.0 * all.find(g))) * INCH)
	_enemy("gf")
	await _charge()
	await _asked("Hit & Run", 3)
	var hero := (_runner.get_attached_heroes()[0].models[0] as ModelInstance).node
	var from := [_x(), hero.global_position.x / INCH]
	await _t.walk(_runner, -2.0, 0.0, int(_t.main.object_manager._movement_cap), _runner.get_alive_models_with_attached())
	_key(KEY_ENTER)
	await _over("H")
	assert_float(from[0] - _x()).override_failure_message(_said()).is_equal_approx(2.0, 0.05)
	assert_float(from[1] - hero.global_position.x / INCH).override_failure_message("the joined Hero stays behind").is_equal_approx(2.0, 0.05)
	assert_bool(_spent()).is_true()


## The step and Dash are two rules: Dash comes at the End of the activation, after the step.
func test_dash_is_offered_after_the_step() -> void:
	await _table("H", "gf", ["Hit & Run", "Dash"], "custodian_brothers")
	await _charge()
	await _asked("Hit & Run", 3)
	_key(KEY_ESCAPE)
	await _until("no Dash", func() -> bool: return _t.count("Dash: Runner rolled") == 1)
	assert_bool(CoreActivation.last_move_open(_runner)).is_true()
	assert_bool(await _t.press(_runner, "End activation")).override_failure_message(_said()).is_true()
	await _over("H")
