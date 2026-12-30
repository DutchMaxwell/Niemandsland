extends GdUnitTestSuite
## A step after an attack crosses Dangerous terrain like any other move (GF / AoF Core Rules v3.6.1 p. 1): the rules core rolls the
## unit's test, and the log names the unit that stepped, also when another unit is active.
## Real: the main scene, the terrain overlay, the card's Activate, the drag into contact, the fight, the computer's activation.

const INCH := 0.0254
const BASE_IN := 32.0 / 25.4
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const GROUND := "%s takes one Dangerous terrain test for the whole unit (%d dice)"

var _t: SkirmishTable
var _runner: GameUnit
var _guard: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## `seat`: "H" two players at one table, "S" against the computer, "O" online as the host, "G" online as the guest. The Runner
## stands 6" from the Guard; Dangerous ground from 3" to 6" beside its way.
func _table(seat: String, sys: String, rules: Array, guard_rules: Array = [], guards := 1) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	_t.need_epoch(199)
	if seat == "G":
		_t.net.is_host = false
	_t.main.child_entered_tree.connect(func(node: Node) -> void:
		if node is PromptCard:   # the questions of other rules are answered with no
			node.call_deferred("resolve", false))
	_runner = _t.unit(sys, 1, "Runner", 1, 9, 0.0, 0.0, BLADE, rules)
	_guard = _t.unit(sys, 2, "Guard", guards, 18, 6.0 + BASE_IN, 0.0, {}, guard_rules)
	for i in guards:
		_guard.models[i].node.global_position = Vector3((6.0 + BASE_IN) * INCH, 0.0, -1.4 * i * INCH)
	for u: GameUnit in [_runner, _guard]:
		u.unit_properties["faction_folder"] = {"aof": "high_elves", "aofs": "dark_elves"}.get(sys, "custodian_brothers")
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


## The Dangerous tests of `unit` in the log: one with `dice` dice, or none; each 1 is a wound the log tells.
func _tested(unit: String, dice: int, after := 0) -> void:
	var said := _t.lines.slice(after)
	assert_array(said.filter(func(l: String) -> bool: return l.contains("Dangerous terrain test"))).override_failure_message(_said()) \
		.is_equal([GROUND % [unit, dice]] if dice > 0 else [])
	var rolled := said.filter(func(l: String) -> bool: return l.ends_with("(each 1)"))
	assert_int(rolled.size()).override_failure_message(_said()).is_equal(mini(dice, 1))
	var ones := 0 if rolled.is_empty() else Array(str(rolled[0]).split(": ")[1].split(" → ")[0].split(" ")).count("1")
	assert_int(ones).override_failure_message("the dice of this case hold a 1:\n" + _said()).is_greater(0 if dice > 0 else -1)
	assert_array(said.filter(func(l: String) -> bool: return l.contains("from dangerous terrain"))).override_failure_message(_said()) \
		.is_equal([] if ones == 0 else ["%s takes %d wound%s from dangerous terrain" % [unit, ones, "" if ones == 1 else "s"]])


func _charge() -> void:
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 6.0, 0.0, CoreActivation.CAP_CHARGE)
	_t.main.seed_tray_rng(1)
	_t.aim(_runner, _guard, true)


## The step out of a fight: the test comes with the step, and its wounds owe no Morale Test.
func test_the_players_step_after_a_charge_is_tested(seat: String, sys: String, dz: float, dice: int, test_parameters := [
		["H", "gf", 2.9, 9], ["S", "aofs", 2.9, 9], ["O", "aof", 2.9, 9], ["G", "gff", 2.9, 9], ["H", "gf", -2.9, 0]]) -> void:
	var rule := "Harassing" if sys == "aofs" else "Hit & Run"
	await _table(seat, sys, [rule])
	_t.main.battle_log.entry_added.connect(func(entry: Dictionary) -> void:
		if str(entry["text"]).begins_with("Melee result:"):
			SoloHarness.instant(_t.main, false))
	await _charge()
	await _until("no move back", func() -> bool: return CoreActivation.replacing(_runner) and _t.card_open("After melee"))
	_key(KEY_ESCAPE)
	await _until("no step", func() -> bool: return CoreActivation.replacing(_runner) and _t.card_says(rule + ": Runner may step out of the melee."))
	await _t.walk(_runner, 0.0, dz, int(_t.main.object_manager._movement_cap))
	SoloHarness.instant(_t.main, true)   # its dice fall at once
	_t.main.seed_tray_rng(1)   # a 1 among them
	assert_bool(_t.press_button("Confirm place")).override_failure_message(_said()).is_true()
	await _until("the activation does not end", func() -> bool: return _runner.is_activated)
	_tested("Runner", dice)


## The computer's own step after its shot: mines all round its unit, so no way out is clear.
func test_the_computers_step_after_a_shot_is_tested() -> void:
	await _table("S", "gf", [])
	var raider := _t.unit("gf", 2, "Raider", 1, 9, 0.0, -20.0, RIFLE, ["Hit & Run"])
	raider.unit_properties["faction_folder"] = "custodian_brothers"
	for u: GameUnit in _t.main.opr_army_manager.game_units.values():
		u.is_activated = int(u.unit_properties["player_id"]) == 2 and u != raider
	for x in range(-9, 9, 3):
		for z in range(-9, 9, 3):
			if absi(2 * x + 3) > 6 or absi(2 * z + 3) > 6:
				_mine(x + 1.5, z + 1.5 - 20.0)
	_t.main.seed_tray_rng(6)   # the test of its own move, before the shot, rolls no 1
	assert_object(await SoloHarness.activate_one_ai(_t.main)).is_same(raider)
	var step := _t.lines.find_custom(func(l: String) -> bool: return l.contains("Raider steps up to 3"))
	assert_int(step).override_failure_message("the computer does not step:\n" + _said()).is_not_equal(-1)
	_tested("Raider", 9, maxi(step, 0))


## The wounds of that test hit the models that stepped: what the log tells is what the table loses, and the step is made and tested
## once. Mines everywhere: its own move is tested too and hurts nobody. A row 1.5" apart steps 3", so its models end where their
## neighbours stood before: a wound that goes by the spot alone kills the wrong model there, and the number of wounds is right all
## the same. `ones` = the 1s of that test, `stand` = the wounds each model has left, front first ([] = not compared):
## of equal models the one furthest from the middle goes first, so the front, then the rear.
func test_the_wounds_of_the_computers_step_after_a_shot_land(front: float, gap: float, tough: int, ones: int, hero: bool, stand: Array, test_parameters := [
		[15.5, 1.5, 3, 3, false, [0, 3, 3, 3]], [16.0, 1.5, 3, 1, false, [2, 3, 3, 3]], [16.0, 1.5, 3, 4, false, [0, 3, 3, 2]],
		[16.0, 1.7, 3, 4, false, [0, 3, 3, 2]], [16.0, 1.5, 1, 3, false, []], [16.0, 1.5, 1, 4, true, [0, 0, 0, 0, 3]],
		[16.0, 1.5, 1, 5, true, [0, 0, 0, 0, 2]]]) -> void:
	await _table("S", "gf", [])
	var raider := _t.unit("gf", 2, "Raider", 4, tough, 0.0, -20.0, RIFLE.merged({"count": 4}, true), ["Hit & Run"])
	raider.unit_properties["faction_folder"] = "custodian_brothers"
	for i in 4:
		raider.models[i].node.global_position = Vector3(0.0, 0.0, (-front - gap * i) * INCH)
	var full := 4 * tough
	var own: Array = raider.models
	if hero:   # beside the row; the unit's wounds go to it last
		var boss := _t.unit("gf", 2, "Boss", 1, 3, 1.5, -17.5, RIFLE, ["Hit & Run"])
		boss.unit_properties["faction_folder"] = "custodian_brothers"
		EquipmentDistributor.attach_hero_to_unit(boss, raider)
		full += 3
		own = raider.models + boss.models
	for u: GameUnit in _t.main.opr_army_manager.game_units.values():
		u.is_activated = int(u.unit_properties["player_id"]) == 2 and u != raider and u not in raider.get_attached_heroes()
	for x in range(-18, 18, 3):
		for z in range(-33, -3, 3):
			_mine(x + 1.5, z + 1.5)
	_t.main.battle_log.entry_added.connect(func(entry: Dictionary) -> void:
		if str(entry["text"]).contains("Raider steps up to 3"):
			SkirmishTable.next_dice(_t.main, range(full).map(func(k: int) -> int: return 1 if k < ones else 0)))
	assert_bool(SkirmishTable.next_dice(_t.main, range(full).map(func(_i: int) -> int: return 0))).is_true()
	assert_object(await SoloHarness.activate_one_ai(_t.main)).is_same(raider)
	var step := _t.lines.find_custom(func(l: String) -> bool: return l.contains("Raider steps up to 3"))
	assert_int(step).override_failure_message("the computer does not step:\n" + _said()).is_not_equal(-1)
	var after := _t.lines.slice(maxi(step, 0) + 1)
	assert_int(after.filter(func(l: String) -> bool: return l.contains("steps up to 3")).size()).override_failure_message("two steps:\n" + _said()).is_equal(0)
	assert_int(after.filter(func(l: String) -> bool: return l.contains("Dangerous terrain test")).size()).override_failure_message(_said()).is_equal(1)
	var told := 0
	var left := 0
	for l: String in _t.lines:
		if l.begins_with("Raider takes ") and l.ends_with("from dangerous terrain"):
			told += int(l.trim_prefix("Raider takes "))
	for m: ModelInstance in own:
		left += m.wounds_current if m.is_alive else 0
	var stands := own.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)
	if hero:
		# The same step leaves the Hero alone at the same spot with or without a fifth wound.
		var at: Vector3 = own.back().node.global_position / INCH
		assert_float(at.distance_to(Vector3(1.292794, 0, -14.49889))).is_less(0.001)
	if not stand.is_empty():
		assert_array(stands).override_failure_message("the wounds hit another model, left %s, not %s:\n%s" % [stands, stand, _said()]).is_equal(stand)
	assert_int(told).override_failure_message("not the dice of this case:\n" + _said()).is_equal(ones)
	assert_int(full - left).override_failure_message("%d wounds told, %d on the table:\n%s" % [told, full - left, _said()]).is_equal(told)
	assert_int(int(raider.unit_properties.get("hit_and_run_round", 0))).override_failure_message("the step has no stamp").is_equal(int(_t.main.opr_army_manager.current_round))
	assert_bool(raider.is_shaken).override_failure_message(_said()).is_equal(_t.lines.any(func(l: String) -> bool: return l.contains("Raider fails morale")))


## The charged unit steps while the Runner is active: the log names the unit that took the test. Its step away from the Runner
## ends in the Dangerous ground behind it; the Runner flies in.
func test_the_charged_units_step_is_tested() -> void:
	await _table("S", "gf", ["Flying"], ["Hit & Run"], 2)
	for x in [10.5, 13.5]:
		for z in [-1.5, 1.5]:
			_mine(x, z)
	await _charge()
	await _until("the activation does not end", func() -> bool: return _runner.is_activated)
	_tested("Guard", 35)


func _key(code: Key) -> void:
	for down: bool in [true, false]:
		var key := InputEventKey.new()
		key.keycode = code
		key.pressed = down
		_t.main.get_viewport().push_input(key)
