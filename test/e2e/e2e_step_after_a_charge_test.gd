extends GdUnitTestSuite
## Hit & Run, Hit & Run Fighter, Harassing, Guerrilla and their Enhanced forms (GF / AoF army books 3.6.1) also give their step to a
## player's unit that charged: after the fight, morale and the move back the player drags it, Enter confirms, Esc stays.
## Real: the main scene, the card's Activate and End, the drag into contact, the Fight click on the enemy, the keys.

const INCH := 0.0254
const BASE_IN := 32.0 / 25.4
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const FIXTURE := "res://test/fixtures/card_list_gf_custodian_brothers_1000.json"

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


func _enemy(sys: String, tough := 18, weapon := {}) -> void:
	_guard = _t.unit(sys, 2, "Guard", 1, tough, 0.0, 0.0, weapon)
	_far = _t.unit(sys, 2, "Far", 1, 1, 16.0, 20.0, BLADE)


## The questions of other rules (a push in the skirmish games) are answered with no, only a strike back with yes.
func _decline(node: Node) -> void:
	if node is PromptCard:
		_reply.call_deferred(node)


func _reply(card: PromptCard) -> void:
	if card.find_children("*", "CheckBox", true, false).is_empty():   # a list of targets waits for its test
		card.resolve(card.find_children("*", "Button", true, false).any(func(b: Button) -> bool: return b.text == "Strike back"))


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
	await _fight()
	_key(KEY_ESCAPE)


## The same up to the question for the move after the fight.
func _fight() -> void:
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	var all := _runner.get_alive_models_with_attached()
	await _t.walk(_runner, -BASE_IN - _x(), 0.0, CoreActivation.CAP_CHARGE, all)
	await _until("the models do not come to rest", func() -> bool: return all.all(func(m: ModelInstance) -> bool:
		return not m.node.has_meta("drop_tween") or not (m.node.get_meta("drop_tween") as Tween).is_running()))
	assert_float(_x()).override_failure_message("the drag was refused:\n" + _said()).is_equal_approx(-BASE_IN, 0.05)
	_t.main.seed_tray_rng(1)
	_t.aim(_runner, _guard, true)
	await _until("no move back after the fight", func() -> bool: return CoreActivation.replacing(_runner) and _t.card_open("After melee"))


## What the open card for a step says, "" without one.
func _step_card() -> String:
	for card: Node in _t.main.get_children():
		if card is PromptCard and card.title == "After melee" and card.visible and not card.is_queued_for_deletion():
			var words := "\n".join(card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))
			if "may step out of the melee." in words:
				return words
	return ""


func _asked(rule: String, inches: int) -> void:
	await _until("the step is not asked", func() -> bool: return CoreActivation.replacing(_runner) and not _step_card().is_empty())
	assert_str(_step_card()).override_failure_message("another question: " + _step_card()).contains("%s: %s may step out of the melee." % [rule, _runner.get_name()])
	assert_str(_step_card()).contains("Drag the models up to %d\", then confirm the place, or stay.\nEnter = Confirm place, Esc = Stay." % inches)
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


## Up to 0.1 inch is no move, as at every drop of the table. Dragged an inch away and then back to `drag_in` from its place, the unit stays
## where it stood, turned as its player confirmed it, tests no ground and keeps the step of the round.
func test_a_step_of_a_tenth_of_an_inch_is_none(seat: String, drag_in: float, test_parameters := [["H", 0.05], ["O", 0.09], ["H", 0.1], ["H", 0.2]]) -> void:
	await _table(seat, "gf", ["Hit & Run"], "custodian_brothers")
	var overlay: Node3D = _t.main.terrain_overlay   # Dangerous where the move back ends, so the charge and that move test it too
	overlay.grid_cells[overlay.world_to_cell(Vector3((-BASE_IN - 1.0) * INCH, 0.0, 0.0))] = TerrainRules.TerrainType.DANGEROUS
	await _charge()
	await _asked("Hit & Run", 3)
	var node := (_runner.models[0] as ModelInstance).node
	var tests := _t.count("Runner takes one Dangerous terrain test")
	var from := _x()
	await _t.walk(_runner, -1.0, 0.0, int(_t.main.object_manager._movement_cap))
	await _t.walk(_runner, 1.0 - drag_in, 0.0, int(_t.main.object_manager._movement_cap))
	assert_float(from - _x()).override_failure_message("fixture: not dragged").is_equal_approx(drag_in, 0.01)
	node.global_position.x = (from - drag_in) * INCH   # to the last digit
	if drag_in == 0.1:
		assert_float((from * INCH - node.global_position.x) * CoreActivation.METERS_TO_INCHES).override_failure_message("fixture: no rounding above 0.1").is_greater(0.1)
	node.rotation.y += 0.5
	var face := node.rotation.y
	SoloHarness.instant(_t.main, true)
	_t.main.seed_tray_rng(1)
	_key(KEY_ENTER)
	await _over(seat)
	var steps := drag_in > 0.1
	assert_float(from - _x()).override_failure_message(_said()).is_equal_approx(drag_in if steps else 0.0, 0.005)
	assert_float(angle_difference(face, node.rotation.y)).is_equal_approx(0.0, 0.001)
	assert_int(_t.count("Hit & Run: Runner stays put")).override_failure_message(_said()).is_equal(int(not steps))
	assert_int(_t.count("Runner takes one Dangerous terrain test") - tests).override_failure_message(_said()).is_equal(int(steps))
	assert_bool(_spent()).is_equal(steps)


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


## The Prosecution Sisters of an imported list and their joined Hero with `rules`, 6" from the Guard.
func _import(seat: String, rules: Array, tough := 18, weapon := {}) -> void:
	await _boot(seat)
	if seat != "G":   # a guest takes the host's
		assert_bool(_t.main.set_table_system("gf", "P1")).is_true()
	await _t.import_list(FIXTURE, 1)
	await _t.runner.simulate_frames(4)
	var all: Array = _t.main.opr_army_manager.game_units.values()
	_runner = all.filter(func(g: GameUnit) -> bool: return g.get_name() == "Prosecution Sisters")[0]
	for u: GameUnit in [_runner] + _runner.get_attached_heroes():   # the whole joined unit
		u.unit_properties["special_rules"] = (u.unit_properties.get("special_rules", []) as Array) + rules
	for g: GameUnit in all:
		var mine: bool = g == _runner or g.get_attached_to() == _runner
		for j in g.models.size():
			(g.models[j] as ModelInstance).node.global_position = Vector3((-6.0 - BASE_IN if mine else -30.0) * INCH, 0.0,
				(j * 1.6 - (2.0 if mine and g != _runner else 0.0) + (0.0 if mine else 3.0 * all.find(g))) * INCH)
	_enemy("gf", tough, weapon)


func test_an_imported_unit() -> void:
	await _import("H", ["Hit & Run"])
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


func _spots() -> Array:
	return _runner.get_alive_models_with_attached().map(func(m: ModelInstance) -> Vector2:
		return Vector2(m.node.global_position.x, m.node.global_position.z) / INCH)


## Every model of the joined unit stands `inches` from its spot in `from`, or at least that far with `or_more`.
func _all_went(from: Array, inches: float, what: String, or_more := false) -> void:
	var now := _spots()
	for i in now.size():
		var far: float = (now[i] as Vector2).distance_to(from[i])
		assert_bool(far >= inches if or_more else absf(far - inches) < 0.05).override_failure_message(
			"%s: model %d went %.2f\", not %.1f\":\n%s" % [what, i, far, inches, _said()]).is_true()


func _drag(inches: float) -> void:
	await _t.walk(_runner, -inches, 0.0, int(_t.main.object_manager._movement_cap), _runner.get_alive_models_with_attached())


## The Hero's ring and every model's limit stay with the question, even across a second pickup.
func _two_pickups(what: String) -> void:
	var from := _spots()
	var hero := (_runner.get_attached_heroes()[0].models[0] as ModelInstance).node
	var x := hero.global_position.x
	await _drag(2.5)
	_all_went(from, 2.5, what + " first pickup")
	var rings: Node = _t.main.movement_range_controller
	rings.toggle([hero])
	var ring := rings.get_node("MovementRange") as Node3D
	assert_float(ring.global_position.x / INCH).override_failure_message(what + " ring moved with the Hero").is_equal_approx(x / INCH, 0.01)
	rings.clear(hero)
	await _t.runner.simulate_frames(1)
	await _drag(2.5)
	_all_went(from, 3.0, what + " second pickup")


func test_consolidation_and_step_have_separate_fixed_origins() -> void:
	await _import("H", ["Hit & Run"], 1)
	await _fight()
	await _t.runner.simulate_frames(2)
	await _two_pickups("consolidation")
	_key(KEY_ENTER)
	await _until("no step after consolidation", func() -> bool: return CoreActivation.replacing(_runner) and not _step_card().is_empty())
	var before := _spots()
	await _two_pickups("step")
	_key(KEY_ENTER)
	await _over("H")
	_all_went(before, 3.0, "confirmed step")


func _hero_inches(hero: GameUnit) -> float:
	var id := int(hero.models[0].node.get_meta("network_id"))
	return _t.main.move_trails.ledger.travel_inches(1, hero.unit_id, id)


func test_the_hero_gets_its_full_ring_back(seat: String, end: bool, test_parameters := [
		["H", true], ["H", false], ["S", false]]) -> void:
	await _import(seat, [])
	var hero: GameUnit = _runner.get_attached_heroes()[0]
	var full := _t.ring(hero.models[0])
	assert_str(full).contains("Advance 6\"")
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, -1.5, 0.0, CoreActivation.CAP_ADVANCE, _runner.get_alive_models_with_attached())
	assert_float(_hero_inches(hero)).is_equal_approx(1.5, 0.05)
	if end:
		await _t.end(_runner)
		await _over(seat)
	else:
		# Advance with a trail still open, so the activation's cleanup cannot mask a missed round reset.
		_t.main.opr_army_manager.advance_round()
		assert_int(_t.main.opr_army_manager.current_round).is_equal(2)
	assert_float(_hero_inches(hero)).is_equal(0.0)
	if not end:
		# While the activation is open its walk counts, on the Hero as on its unit; the game's round end closes it first.
		var units := _t.ring(_runner.models[0])
		await _t.runner.simulate_frames(2)   # the ring just cleared still has its labels in this frame
		assert_str(_t.ring(hero.models[0])).is_equal(units)
		CoreActivation.close_all(_t.main)
		await _t.runner.simulate_frames(2)
	assert_str(_t.ring(hero.models[0])).is_equal(full)


## The enemy is destroyed and the unit is asked for its move of up to 3": it drags `drag_in` and confirms, or with 0 leaves it to the
## game (Esc). Returns the spots the models stand on when the step is asked: they show that move already.
func _move_after_the_kill(drag_in: float) -> Array:
	await _until("no move after the fight", func() -> bool: return CoreActivation.replacing(_runner) and _t.card_open("After melee"))
	await _t.runner.simulate_frames(2)   # the card of the strike back still takes the keys in the frame it closes
	var melee := _spots()
	if drag_in > 0.0:
		await _drag(drag_in)
	_key(KEY_ENTER if drag_in > 0.0 else KEY_ESCAPE)
	await _until("the step is not asked", func() -> bool: return CoreActivation.replacing(_runner) and not _step_card().is_empty())
	assert_int(_t.count("Prosecution Sisters consolidates up to 3\"")).override_failure_message(_said()).is_equal(1)
	_all_went(melee, 2.0, "the move after the fight is not on the table", true)
	return _spots()


func test_the_step_starts_where_the_move_after_a_kill_ended(seat: String, drag_in: float, test_parameters := [
		["H", 0.0], ["S", 0.0], ["O", 0.0], ["G", 0.0], ["H", 2.8]]) -> void:
	await _import(seat, ["Hit & Run"], 1)
	await _fight()
	var from := await _move_after_the_kill(drag_in)
	await _drag(2.5)
	_key(KEY_ENTER)
	await _over(seat)
	_all_went(from, 2.5, "the step")
	assert_int(_t.count("Hit & Run: Prosecution Sisters steps up to 3\"")).override_failure_message(_said()).is_equal(1)


func test_who_stays_after_a_kill_does_not_jump() -> void:
	await _import("H", ["Hit & Run"], 1)
	await _fight()
	var from := await _move_after_the_kill(0.0)
	_key(KEY_ESCAPE)
	await _over("H")
	_all_went(from, 0.0, "who stays")


## Dragged away and back to within 0.1 inch after the kill is no move either: the models are back where they stood, and the log says that the unit holds its ground.
func test_a_tenth_of_an_inch_after_a_kill_is_no_move() -> void:
	await _import("H", [], 1)
	await _fight()
	await _t.runner.simulate_frames(2)
	var melee := _spots()
	await _drag(1.0)
	await _drag(-0.91)
	_all_went(melee, 0.09, "fixture: the drag")
	_key(KEY_ENTER)
	await _over("H")
	_all_went(melee, 0.0, "who hardly moves")
	assert_int(_t.count("Consolidation: Prosecution Sisters holds its ground")).override_failure_message(_said()).is_equal(1)


## The Guard charges the Runner and is destroyed by the strike back. The Runner has walked 2" in its own activation (`walked`), or
## has not activated yet.
func _be_charged(walked: bool) -> void:
	await _import("H", ["Hit & Run"], 1, BLADE)
	var first: GameUnit = _runner if walked else _t.main.opr_army_manager.game_units.values().filter(func(g: GameUnit) -> bool:
		return g != _runner and not g.is_attached() and g.unit_properties.get("player_id") == 1)[0]
	assert_bool(await _t.start(first)).override_failure_message(_said()).is_true()
	if walked:
		await _t.walk(_runner, -2.0, 0.0, CoreActivation.CAP_ADVANCE, _runner.get_alive_models_with_attached())
	await _t.end(first)
	assert_bool(await _t.start(_guard)).override_failure_message(_said()).is_true()
	await _t.walk(_guard, -8.0 if walked else -6.0, 0.0, CoreActivation.CAP_CHARGE)
	_t.main.seed_tray_rng(1)
	_t.aim(_guard, _runner, true)


## Nothing takes from the charged unit's step, neither its own walk nor the move after the fight, and the step takes nothing from its
## activation later in the round.
func test_a_charged_unit_has_its_whole_step(walked: bool, drag_in: float, test_parameters := [[true, 0.0], [true, 2.8], [false, 2.8]]) -> void:
	await _be_charged(walked)
	var from := await _move_after_the_kill(drag_in)
	assert_str(_t.ring(_runner.models[0])).contains("Advance 3\"")
	await _drag(2.5)
	_key(KEY_ENTER)
	await _until("the activation does not end", func() -> bool: return _guard.is_activated and not CoreActivation.replacing(_runner))
	_all_went(from, 2.5, "the step")
	assert_str(_t.ring(_runner.models[0])).contains("Advance 6\"")


## Once the move after the fight is answered the step counts from it: Ctrl+Z does not take it back.
func test_the_answered_move_is_not_taken_back(charged: bool, test_parameters := [[false], [true]]) -> void:
	if charged:
		await _be_charged(true)
	else:
		await _import("H", ["Hit & Run"], 1)
		await _fight()
	var from := await _move_after_the_kill(2.8)
	var undo := InputEventKey.new()
	undo.keycode = KEY_Z
	undo.ctrl_pressed = true
	undo.pressed = true
	_t.main.get_viewport().push_input(undo)
	await _t.runner.simulate_frames(5)
	_all_went(from, 0.0, "Ctrl+Z")
	_key(KEY_ESCAPE)
	await _until("the step is not answered", func() -> bool: return _t.count("Hit & Run: Prosecution Sisters stays put") == 1)


## Retreating Strike after the move that follows a kill: who is in reach is asked where that move ended.
func test_the_strike_is_chosen_where_the_move_ended() -> void:
	await _table("H", "aof", ["Retreating Strike(6)"], "dark_elves")
	_guard.models[0].wounds_current = 1
	for z: float in [-3.0, 3.0]:
		_t.unit("aof", 2, "Near %d" % int(z), 1, 9, -2.0, z, BLADE)
	await _fight()
	var melee := _spots()
	_key(KEY_ESCAPE)
	var boxes := func() -> Array: return _t.main.find_children("*", "CheckBox", true, false).filter(func(b: CheckBox) -> bool:
		return b.is_visible_in_tree() and b.text.begins_with("Near"))
	await _until("no target is asked", func() -> bool: return boxes.call().size() == 2)
	_all_went(melee, 1.0, "the move after the fight is not on the table", true)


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


## The imported unit at rules epoch 249 where only the squad, or only its Hero, has the rule: [who may step, who stays].
func _one_part_has_the_step(seat: String, hero_has_it: bool) -> Array:
	await _import(seat, [])
	_t.need_epoch(249)
	var hero: GameUnit = _runner.get_attached_heroes()[0]
	var who: GameUnit = hero if hero_has_it else _runner
	who.unit_properties["special_rules"] = (who.unit_properties.get("special_rules", []) as Array) + ["Hit & Run"]
	return [who, _runner if hero_has_it else hero]


## The card names who may step. A drag that takes one of the others along goes back at once; the step of the others alone stands,
## and only their use is spent.
func test_only_the_bearers_of_a_joined_unit_step(hero_has_it: bool, test_parameters := [[false], [true]]) -> void:
	var t := await _one_part_has_the_step("H", hero_has_it)
	var who: GameUnit = t[0]
	var other: GameUnit = t[1]
	await _charge()
	await _until("the step is not asked", func() -> bool: return CoreActivation.replacing(_runner) and not _step_card().is_empty())
	assert_str(_step_card()).contains("Hit & Run: %s may step out of the melee. Stays put: %s." % [who.get_name(), other.get_name()])
	var cap := int(_t.main.object_manager._movement_cap)
	var before := _spots()
	await _t.walk(_runner, -0.9, 0.0, cap, _runner.get_alive_models_with_attached())
	_all_went(before, 0.0, "the whole unit in the hand")
	assert_int(_t.count("Hit & Run: only %s may step. Drag them on their own." % who.get_name())).override_failure_message(_said()).is_equal(1)
	var held := _places(other)
	var from := _places(who)
	await _t.walk(_runner, -0.9, 0.0, cap, who.get_alive_models())
	_key(KEY_ENTER)
	await _over("H")
	assert_array(_places(other)).override_failure_message(_said()).is_equal(held)
	for i in from.size():
		assert_float((from[i] as Vector2).distance_to(_places(who)[i])).override_failure_message(_said()).is_equal_approx(0.9, 0.05)
	assert_array([who, other].map(func(u: GameUnit) -> bool: return int(u.unit_properties.get("hit_and_run_round", -1)) == 1)).is_equal([true, false])


func _places(gu: GameUnit) -> Array:
	return gu.get_alive_models().map(func(m: ModelInstance) -> Vector2: return Vector2(m.node.global_position.x, m.node.global_position.z) / INCH)


## The owner sits at the other table: the question that travels there carries the names, so that table says and holds the same.
func test_the_owners_table_names_the_same_members() -> void:
	var t := await _one_part_has_the_step("O", true)
	var who: GameUnit = t[0]
	var other: GameUnit = t[1]
	SoloHarness.instant(_t.main, false)   # a player sits at it: a table that runs unattended asks nobody
	_t.seat_guest(12.0)
	_t.net.my_slot = 2   # the host; the unit is the guest's
	_t.net.is_host = true
	_t.net.wire.clear()
	var ask := func() -> void: await _t.main._owner_choice(_runner, "post_melee:%s:step" % _runner.unit_id,
		["3", "step", "Hit & Run", "stays:%s" % other.unit_id], "Hit & Run")
	ask.call_deferred()
	await _t.runner.simulate_frames(4)
	var asked: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_roll")
	assert_int(asked.size()).is_equal(1)
	_t.net.my_slot = 1
	_t.net.is_host = false
	_t.main._rpc_request_roll(asked[0].p, 2)
	await _t.runner.simulate_frames(6)
	assert_str(_step_card()).contains("Hit & Run: %s may step out of the melee. Stays put: %s." % [who.get_name(), other.get_name()])
	var before := _spots()
	await _t.walk(_runner, -0.9, 0.0, int(_t.main.object_manager._movement_cap), _runner.get_alive_models_with_attached())
	_all_went(before, 0.0, "the whole unit in the hand at the owner's table")
	_key(KEY_ESCAPE)
	await _t.runner.simulate_frames(6)


## Where every model of the joined unit was last told to the other table, by network id (inches).
func _told_spots() -> Dictionary:
	var told := {}
	for frame: Dictionary in _t.net.wire:
		if frame.p is Dictionary and frame.p.get("m") == "move_objects_batch_networked":
			var batch: Array = frame.p.a[0]
			for i in range(0, batch.size() - 3, 4):
				told[int(batch[i])] = Vector2(float(batch[i + 1]), float(batch[i + 3])) / INCH
	return told


## Where every model of `gu` faces (radians).
func _facings(gu: GameUnit) -> Array:
	return gu.get_alive_models().map(func(m: ModelInstance) -> float: return m.node.rotation.y)


## The facing of every model of the joined unit as last told to the other table, by network id (radians).
func _told_facings() -> Dictionary:
	var told := {}
	for frame: Dictionary in _t.net.wire:
		if frame.p is Dictionary and frame.p.get("m") == "rotate_objects_batch_networked":
			var batch: Array = frame.p.a[0]
			for i in range(0, batch.size() - 1, 2):
				told[int(batch[i])] = float(batch[i + 1])
	return told


## Who stays put stands where he stood: `stayer` is back on the spots `stood`, facing as `faced`, at both tables.
func _stayed(stayer: GameUnit, stood: Array, faced: Array) -> void:
	var told := _told_spots()
	var turns := _told_facings()
	for i in stood.size():
		var m := stayer.get_alive_models()[i] as ModelInstance
		assert_float((_places(stayer)[i] as Vector2).distance_to(stood[i])).override_failure_message(_said()).is_equal_approx(0.0, 0.001)
		var id := int(m.node.get_meta("network_id"))
		assert_float((told.get(id, Vector2.INF) as Vector2).distance_to(stood[i])).override_failure_message(
			"the other table: %s" % _said()).is_equal_approx(0.0, 0.001)
		assert_float(absf(angle_difference(m.node.rotation.y, faced[i]))).override_failure_message(_said()).is_equal_approx(0.0, 0.001)
		assert_bool(turns.has(id)).override_failure_message("no facing told to the other table: %s" % _said()).is_true()
		assert_float(absf(angle_difference(float(turns.get(id, 0.0)), faced[i]))).override_failure_message(
			"the facing told to the other table: %s" % _said()).is_equal_approx(0.0, 0.001)


## The one who may step is dragged alone to 0.9" from where he stood, and confirms. The first answer stands.
func _steps_and_confirms(who: GameUnit, stood: Array) -> void:
	var to: Vector2 = (stood[0] as Vector2) + Vector2(-0.9, 0.0)
	var from: Vector2 = _places(who)[0]
	await _t.walk(_runner, to.x - from.x, to.y - from.y, int(_t.main.object_manager._movement_cap), who.get_alive_models())
	assert_int(_t.count("Drag them on their own")).override_failure_message(_said()).is_equal(0)
	_key(KEY_ENTER)
	await _over("O")
	assert_float((_places(who)[0] as Vector2).distance_to(to)).override_failure_message(_said()).is_equal_approx(0.0, 0.05)
	assert_int(_t.count("it may step 0.0")).override_failure_message(_said()).is_equal(0)


## A turn of the whole group (Shift+R) shifts the figures that stay. It neither refuses the other's own drag nor the answer.
func test_a_turned_group_does_not_move_who_stays() -> void:
	var t := await _one_part_has_the_step("O", true)
	var who: GameUnit = t[0]
	var other: GameUnit = t[1]
	_t.main.object_manager._network_manager = _t.net   # the drag machine's own sends reach the other table
	await _charge()
	await _until("the step is not asked", func() -> bool: return CoreActivation.replacing(_runner) and not _step_card().is_empty())
	var stood := _places(other)
	var faced := _facings(other)
	var mine := _places(who)
	_t.main.object_manager._deselect_all()
	for u: GameUnit in [who, other]:
		for m: ModelInstance in u.get_alive_models():
			_t.main.object_manager._add_to_selection(m.node)
	_t.runner.simulate_key_press(KEY_SHIFT)
	_t.runner.simulate_key_press(KEY_R)
	await _t.runner.simulate_frames(3)
	load("res://test/e2e/e2e_boot.gd").motion_canvas(_t.main.get_viewport(), Vector2(900, 300))
	await get_tree().create_timer(0.2).timeout
	_t.runner.simulate_key_release(KEY_R)
	_t.runner.simulate_key_release(KEY_SHIFT)
	_t.runner._last_input_event = null   # the runner gives every later key the Shift of the last one
	await _t.runner.simulate_frames(5)
	var shifted := range(stood.size()).map(func(i: int) -> float: return (_places(other)[i] as Vector2).distance_to(stood[i]))
	assert_float(shifted.max()).override_failure_message("fixture: Shift+R shifted nobody").is_greater(0.2)
	await _steps_and_confirms(who, mine)
	_stayed(other, stood, faced)


## A figure that stays and was nudged a little over 0.1" and turned goes back by itself when the step is confirmed.
func test_a_nudged_stayer_goes_back_at_the_confirm(hero_has_it: bool, test_parameters := [[true], [false]]) -> void:
	var t := await _one_part_has_the_step("O", hero_has_it)
	var who: GameUnit = t[0]
	var other: GameUnit = t[1]
	_t.main.object_manager._network_manager = _t.net   # the drag machine's own sends reach the other table
	await _charge()
	await _until("the step is not asked", func() -> bool: return CoreActivation.replacing(_runner) and not _step_card().is_empty())
	var stood := _places(other)
	var faced := _facings(other)
	var mine := _places(who)
	var nudged := (other.get_alive_models()[0] as ModelInstance).node
	nudged.global_position.x -= 0.1005 * INCH
	nudged.rotation.y += 0.5
	await _steps_and_confirms(who, mine)
	_stayed(other, stood, faced)
