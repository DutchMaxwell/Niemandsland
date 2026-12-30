extends GdUnitTestSuite
## The step some rules give after a shot (Hit & Run, Hit & Run Shooter, Harassing, Guerrilla, their Enhanced forms; GF / AoF army
## books 3.6.1) and Dash are the last move of a player's activation: the shot leaves the activation open, the player drags within
## the move's own inches and presses End, and only then the other side acts. Default settings, so Enforce Movement Limit is on.
## Real: the main scene, the card's Activate and End, the shot, the drag with the mouse, Ctrl+Z, the Load dialog's file.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const HandWoundsFacade := preload("res://test/support/hand_wounds_facade.gd")
const INCH := 0.0254
const SAVE := "user://step_after_a_shot.nml"
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 4, "count": 1, "rules": []}
const SHOOTER := "Hit & Run Shooter"

var _t: SkirmishTable
var _runner: GameUnit
var _guard: GameUnit
var _enforced: bool
var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	_enforced = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforced
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## `seat`: "H" two players at one table, "S" against the computer, "O" online as the host, "G" online as the guest.
## The Runner at the origin, the Guard 12" away, and a second unit of the Runner's side that keeps the round going.
func _table(seat: String, sys: String, rules: Array, faction := "custodian_brothers", spare := true, on_gun: Array = [], tough := 9) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	_runner = _t.unit(sys, 1, "Runner", 1, tough, 0.0, 0.0, RIFLE.merged({"rules": on_gun}, true), rules)
	_runner.unit_properties["faction_folder"] = faction
	_runner.unit_properties["quality"] = 2
	if not on_gun.is_empty():   # as an import leaves it: the wounds of the weapon's own rule land on the model that carries it
		(_runner.models[0] as ModelInstance).properties["weapons"] = [{"name": "Rifle"}]
	_guard = _t.unit(sys, 2, "Guard", 1, 18, 12.0, 0.0, RIFLE)
	if spare:
		_t.unit(sys, 1, "Spare", 1, 3, -16.0, 10.0)


func _start_and_shoot() -> void:
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _shoot()


func _shoot() -> void:
	_t.main.seed_tray_rng(1)
	await _t.shoot(_runner, _guard)
	assert_int(int(_runner.unit_properties.get("shot_round", -1))).override_failure_message("no shot:\n" + _said()).is_equal(1)


func _said() -> String:
	return "\n".join(_t.lines)


func _at(gu: GameUnit) -> Vector2:
	var p: Vector3 = (gu.models[0] as ModelInstance).node.global_position
	return Vector2(p.x, p.z) / INCH


## A drag with the mouse, `dz` inches along z; the inches the first model really went.
func _drag(dz: float, gu: GameUnit = null, only: Array = []) -> float:
	var who := _runner if gu == null else gu
	var from := _at(who)
	await _t.walk(who, 0.0, dz, int(_t.main.object_manager._movement_cap), only)
	return from.distance_to(_at(who))


func _wounds() -> int:
	return (_guard.models[0] as ModelInstance).wounds_current


func _end() -> void:
	assert_bool(await _t.press(_runner, "End activation")).override_failure_message("no End button:\n" + _said()).is_true()
	await _t.runner.simulate_frames(5)


func _undo() -> void:
	_t.main._undo()
	await _t.runner.simulate_frames(3)


func _spent() -> bool:
	return int(_runner.unit_properties.get("hit_and_run_round", -1)) == 1


func _stepped() -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains("Runner steps up to")).size()


func _offers(rule: String, inches: int) -> int:
	return _t.count("%s: Runner may step after its shot — drag up to %d\", then press End" % [rule, inches])


## The other side has not had its turn: no reply of the computer, the hot-seat turn still here, the unit not activated.
func _still_ours(seat: String) -> void:
	await _t.runner.simulate_frames(40)
	assert_bool(_runner.is_activated).override_failure_message("the activation is over:\n" + _said()).is_false()
	assert_int(_sent("sync_unit_activation")).override_failure_message("the other table is told that the unit is done").is_equal(0)
	assert_bool(_guard.is_activated).override_failure_message("the other side acts before the step:\n" + _said()).is_false()
	if seat == "H":
		assert_int(RoundHarness.hotseat_side_on_turn(_t.main)).override_failure_message(_said()).is_equal(1)


## The frames of remote call `m` about the Runner that left this machine (online seats).
func _sent(m: String, key := "") -> int:
	return _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == m \
		and f["p"]["a"][0] == _runner.unit_id and (key.is_empty() or f["p"]["a"][1] == key)).size() if _t.net != null else 0


## The round of the step as the other table has it.
func _mark_sent() -> int:
	var marks: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == "sync_unit_property" \
		and f["p"]["a"][0] == _runner.unit_id and f["p"]["a"][1] == "hit_and_run_round")
	return -1 if marks.is_empty() else int(marks.back()["p"]["a"][2])


## The cards of the last move that stand open.
func _cards() -> Array:
	return _t.main.get_children().filter(func(c: Node) -> bool:
		return c is PromptCard and c.title in ["After shooting", "Dash"] and c.visible and not c.is_queued_for_deletion())


func _card_says(title: String, words: String) -> void:
	assert_array(_cards().map(func(c: PromptCard) -> String: return c.title)).override_failure_message("cards:\n" + _said()).is_equal([title])
	for card: PromptCard in _cards():
		assert_str("\n".join(card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))).contains(
			words + "\nEnter = Confirm place, Esc = Stay.")


## A button of the card with the mouse, or a key.
func _answer(how: String) -> void:
	if how in ["Enter", "Esc"]:
		_t.runner.simulate_key_pressed(KEY_ENTER if how == "Enter" else KEY_ESCAPE)
	else:
		var button: Button = _cards()[0].find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.text == how and b.is_visible_in_tree())[0]
		var at := button.get_global_rect().get_center()
		Boot.motion_canvas(_t.main.get_viewport(), at)
		for down in [true, false]:
			Boot.click_canvas(_t.main.get_viewport(), at, down)
			await _t.runner.simulate_frames(2)
	await _t.runner.simulate_frames(5)


func _handed_over(seat: String) -> void:
	assert_array(_cards()).override_failure_message("the card stands after the End").is_empty()
	assert_bool(_runner.is_activated).override_failure_message("End does not close it:\n" + _said()).is_true()
	assert_bool(CoreActivation.session_open(_runner.unit_id)).is_false()
	if seat == "H":
		assert_int(RoundHarness.hotseat_side_on_turn(_t.main)).override_failure_message(_said()).is_equal(2)
	if seat == "S":
		var until := Time.get_ticks_msec() + 12000
		while not _guard.is_activated and Time.get_ticks_msec() < until:
			await get_tree().process_frame
		assert_bool(_guard.is_activated).override_failure_message("no reply after End:\n" + _said()).is_true()
		await RoundHarness.ai_reply_played(_t.main)   # what is refused from here on is refused by the rule, not by the wait


func test_the_step_is_dragged_after_the_shot(seat: String, sys: String, rules: Array, faction: String, inches: int, test_parameters := [
		["H", "gf", [SHOOTER], "custodian_brothers", 3], ["S", "gff", [SHOOTER], "custodian_brothers", 3], ["O", "gf", [SHOOTER], "custodian_brothers", 3],
		["G", "gff", [SHOOTER], "custodian_brothers", 3], ["S", "gf", ["Guerrilla"], "rebel_guerrillas", 3], ["H", "aof", ["Hit & Run"], "wood_elves", 3], ["S", "aofs", ["Harassing"], "dark_elves", 3],
		["H", "gf", ["Guerrilla", "Enhanced Guerrilla"], "rebel_guerrillas", 6], ["S", "aof", ["Harassing", "Enhanced Harassing"], "dark_elves", 6]]) -> void:
	await _table(seat, sys, rules, faction)
	await _start_and_shoot()
	assert_int(_offers(rules.back(), inches)).override_failure_message("the step is offered once:\n" + _said()).is_equal(1)
	_card_says("After shooting", '%s: Runner may step after its shot.\nDrag the models up to %d", then confirm the place, or stay.' % [rules.back(), inches])
	await _still_ours(seat)
	assert_float(await _drag(inches - 0.5)).override_failure_message("the drag was refused:\n" + _said()).is_equal_approx(inches - 0.5, 0.2)
	assert_int(_stepped()).override_failure_message("booked before End:\n" + _said()).is_equal(0)
	if seat in ["O", "G"]:
		assert_int(_mark_sent()).override_failure_message("the other table does not know that the step has begun").is_equal(1)
	await _still_ours(seat)
	await _end()
	assert_bool(_spent()).override_failure_message("the step is not booked:\n" + _said()).is_true()
	assert_int(_stepped()).override_failure_message(_said()).is_equal(1)
	assert_int(_t.count("%s: Runner steps up to %.1f" % [rules.back(), inches - 0.5])).override_failure_message(_said()).is_equal(1)
	await _handed_over(seat)
	assert_int(_t.count("Runner has already shot this round: press End")).override_failure_message("End is refused and runs all the same:\n" + _said()).is_equal(0)
	if seat in ["O", "G"]:
		assert_int(_mark_sent()).override_failure_message("the other table hears of the step").is_equal(1)
		assert_int(_sent("sync_unit_property", "hit_and_run_round")).override_failure_message("one frame, from the first drop on").is_equal(1)
		assert_int(_sent("sync_unit_activation")).override_failure_message("the other table hears of the End").is_equal(1)


## Crossing Strike (GF / AoF army books v3.6.1) is a shot at an enemy the unit moves over: from 249 the step is offered at End, though
## the unit fired at nobody. Not for a way `beside` him, not in an older game.
func test_a_strike_on_the_way_gives_the_step(seat: String, sys: String, rule: String, faction: String, beside: float, epoch: int, test_parameters := [
		["H", "gf", "Guerrilla", "rebel_guerrillas", 0.0, 249], ["S", "aof", "Harassing", "dark_elves", 0.0, 249], ["O", "gf", SHOOTER, "custodian_brothers", 0.0, 249],
		["H", "gf", "Guerrilla", "rebel_guerrillas", 5.0, 249], ["S", "gf", "Guerrilla", "rebel_guerrillas", 0.0, 248]]) -> void:
	await _fly_and_end(seat, sys, rule, faction, beside, epoch)
	var over := beside == 0.0
	assert_int(_t.count("Crossing Strike: Runner passes over Low")).override_failure_message(_said()).is_equal(int(over))
	var steps := over and epoch == 249
	assert_int(_offers(rule, 3)).override_failure_message(_said()).is_equal(int(steps))
	if steps:
		await _still_ours(seat)
		assert_float(await _drag(2.5)).override_failure_message("the drag was refused:\n" + _said()).is_equal_approx(2.5, 0.2)
		await _end()
	assert_bool(_spent()).override_failure_message(_said()).is_equal(steps)
	assert_int(_stepped()).override_failure_message(_said()).is_equal(int(steps))
	await _handed_over(seat)


## A player Rushes over an enemy (Crossing Strike) and steps; or Advances over an enemy and follows with a real volley: both are one
## turn of shooting, so exactly one step is offered and made.
func test_a_rush_strike_and_a_volley_give_one_step(seat: String, sys: String, rule: String, faction: String, rush: bool, test_parameters := [
		["H", "aof", "Hit & Run", "wood_elves", true], ["S", "gf", "Guerrilla", "rebel_guerrillas", true],
		["H", "aof", "Hit & Run", "wood_elves", false], ["O", "gf", SHOOTER, "custodian_brothers", false]]) -> void:
	await _table(seat, sys, [rule, "Flying"], faction, true, ["Crossing Strike"])
	_t.need_epoch(249)
	var low := _t.unit(sys, 2, "Low", 1, 18, 3.0, 0.0, RIFLE)
	low.is_activated = true
	_stand_as_spawned()
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 6.0, 0.0, CoreActivation.CAP_RUSH if rush else CoreActivation.CAP_ADVANCE)
	assert_vector(_at(_runner)).override_failure_message("premise: it passed over him\n" + _said()).is_equal_approx(Vector2(6.0, 0.0), Vector2(0.2, 0.2))
	_t.main.seed_tray_rng(1)
	if rush:
		await _end()
	else:
		await _t.shoot(_runner, _guard)
	assert_int(_t.count("Crossing Strike: Runner passes over Low")).override_failure_message(_said()).is_equal(1)
	assert_int(_offers(rule, 3)).override_failure_message("exactly one step after strike and volley:\n" + _said()).is_equal(1)
	await _still_ours(seat)
	assert_float(await _drag(2.5)).override_failure_message("the drag was refused:\n" + _said()).is_equal_approx(2.5, 0.2)
	await _end()
	assert_bool(_spent()).override_failure_message(_said()).is_true()
	assert_int(_stepped()).override_failure_message(_said()).is_equal(1)
	assert_int(_offers(rule, 3)).override_failure_message("a second step after End:\n" + _said()).is_equal(1)
	await _handed_over(seat)


## The Runner flies 6" along x, with an enemy half way and `beside` inches off its path, fires at nobody and ends.
func _fly_and_end(seat: String, sys: String, rule: String, faction: String, beside: float, epoch: int) -> GameUnit:
	await _table(seat, sys, [rule, "Flying"], faction, true, ["Crossing Strike"])
	_t.need_epoch(epoch)
	var low := _t.unit(sys, 2, "Low", 1, 18, 3.0, beside, RIFLE)
	low.is_activated = true
	_stand_as_spawned()
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.walk(_runner, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_vector(_at(_runner)).override_failure_message("premise: it flew over him\n" + _said()).is_equal_approx(Vector2(6.0, 0.0), Vector2(0.2, 0.2))
	_t.main.seed_tray_rng(1)
	await _end()
	return low


## A guest who loses the connection between the flight and the step comes back to the host's table: the step is offered again, the
## strike is not made again.
func test_a_strike_is_made_once_and_its_step_is_offered_again() -> void:
	var low := await _fly_and_end("G", "gf", SHOOTER, "custodian_brothers", 0.0, 249)
	var wounds := (low.models[0] as ModelInstance).wounds_current
	assert_int(wounds).override_failure_message("the strike hurt nobody, the case proves nothing:\n" + _said()).is_less(18)
	await _back_from_the_hosts_state(false)
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.shoot(_runner, _guard)
	assert_int(_wounds()).override_failure_message("a shot after the strike's activation:\n" + _said()).is_equal(18)
	await _end()
	assert_int((low.models[0] as ModelInstance).wounds_current).override_failure_message("a second strike:\n" + _said()).is_equal(wounds)
	assert_int(_offers(SHOOTER, 3)).override_failure_message(_said()).is_equal(2)
	assert_float(await _drag(2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	await _end()
	assert_bool(_spent()).override_failure_message(_said()).is_true()
	await _handed_over("G")


## The computer's unit flies over an enemy and fires at nobody, as an Aircraft or in a Rush to an objective behind him: it steps all the
## same, in an older game it does not. The core makes that step with the activation.
func test_the_computers_strike_gives_the_step(moves_as: String, epoch: int, test_parameters := [["Aircraft", 249], ["Aircraft", 248], ["Flying", 249], ["Flying", 248]]) -> void:
	await _table("S", "aof", [])
	_t.need_epoch(epoch)
	_guard.is_activated = true
	var rush := moves_as == "Flying"
	var bomber := _t.unit("aof", 2, "Bomber", 1, 6, -6.0 if rush else -20.0, 0.0, {"name": "Bombs", "range_in": 0, "attacks": 2, "count": 1, "rules": ["Crossing Strike"]}, [moves_as, "Harassing"])
	bomber.unit_properties["faction_folder"] = "dark_elves"
	if rush:
		_t.main.solo_controller.objectives_provider = func() -> Array: return [Vector3(6.0 * INCH, 0.0, 0.0)]
	_t.main.seed_tray_rng(1)
	assert_object(await SoloHarness.activate_one_ai(_t.main)).is_same(bomber)
	if rush:
		assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("Bomber rushes")).size()).override_failure_message("premise: a Rush\n" + _said()).is_equal(1)
	assert_int(_t.count("Crossing Strike: Bomber passes over")).override_failure_message(_said()).is_equal(1)
	assert_int(_t.count("Harassing: Bomber steps up to 3")).override_failure_message(_said()).is_equal(int(epoch == 249))


## The drags of one step share its inches.
func test_the_step_goes_no_farther_than_the_rule(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, "gf", [SHOOTER])
	await _start_and_shoot()
	await _drag(2.0)
	await _drag(2.0)
	assert_float(_at(_runner).length()).override_failure_message("two drags of 2\":\n" + _said()).is_between(1.8, 3.1)
	await _end()
	assert_bool(_spent()).is_true()
	assert_int(_stepped()).is_equal(1)


func test_an_end_without_a_step_leaves_the_use(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, "gf", [SHOOTER])
	await _start_and_shoot()
	await _still_ours(seat)
	await _end()
	assert_bool(_spent()).override_failure_message("no model moved:\n" + _said()).is_false()
	assert_int(_stepped()).is_equal(0)
	await _handed_over(seat)


## The card answers the last move: "Confirm place" and Enter are its End, "Stay" and Esc take every drag of it back first. The move before the
## shot stands, and nothing of the step is left to take back. An End that is refused leaves the card.
func test_the_card_answers_the_last_move(seat: String, sys: String, rule: String, faction: String, how: String, test_parameters := [
		["H", "gf", SHOOTER, "custodian_brothers", "Confirm place"], ["O", "gff", SHOOTER, "custodian_brothers", "Enter"],
		["G", "gf", SHOOTER, "custodian_brothers", "Stay"], ["S", "aof", "Hit & Run", "wood_elves", "Stay"], ["H", "aof", "Hit & Run", "wood_elves", "Esc"],
		["O", "gf", SHOOTER, "custodian_brothers", "Esc"], ["H", "gf", "Dash", "custodian_brothers", "Stay"],
		["S", "gff", "Dash", "custodian_brothers", "Enter"], ["O", "gf", "Dash", "custodian_brothers", "Confirm place"]]) -> void:
	await _table(seat, sys, [rule], faction)
	if seat in ["O", "G"]:
		_t.main._set_chat_visible(true)   # as in every session with another player
	assert_bool(await _t.start(_runner)).is_true()
	assert_float(await _drag(-4.0)).override_failure_message(_said()).is_equal_approx(4.0, 0.2)
	await _shoot()
	var shot_from := _at(_runner)
	var walked: int = _t.main.move_trails.ledger.entries_for_unit(_runner.unit_id).size()
	assert_array(_cards().map(func(c: PromptCard) -> String: return c.title)).override_failure_message(_said()).is_equal(["Dash" if rule == "Dash" else "After shooting"])
	for i in 2:
		assert_float(await _drag(0.8)).override_failure_message("the card is in the way of the drag:\n" + _said()).is_equal_approx(0.8, 0.1)
	await _still_ours(seat)
	var radial: Node = _t.main.radial_menu_controller
	var finished: Callable = radial.match_finished
	radial.match_finished = func() -> bool: return true
	await _answer(how)
	assert_int(_cards().size()).override_failure_message("a refused End takes the card away").is_equal(1)
	assert_bool(_runner.is_activated).is_false()
	var stays := how in ["Stay", "Esc"]
	assert_bool(_spent()).override_failure_message("the use after a refused End:\n" + _said()).is_equal(not stays and rule != "Dash")
	if seat in ["O", "G"] and rule != "Dash":
		assert_int(_mark_sent()).override_failure_message("the use, as the other table has it").is_equal(-1 if stays else 1)
	if stays:
		await _undo()   # nothing of the step is left to take back; a new drag is, and to stay takes the last one that stands
		assert_vector(_at(_runner)).override_failure_message("Ctrl+Z after a refused End moves it:\n" + _said()).is_equal_approx(shot_from, Vector2(0.1, 0.1))
		assert_float(await _drag(1.0)).override_failure_message(_said()).is_equal_approx(1.0, 0.1)
		await _undo()
		assert_vector(_at(_runner)).override_failure_message(_said()).is_equal_approx(shot_from, Vector2(0.1, 0.1))
		assert_bool(_spent()).override_failure_message("the use after Ctrl+Z:\n" + _said()).is_false()
		assert_float(await _drag(1.0)).override_failure_message("the step is not whole again:\n" + _said()).is_equal_approx(1.0, 0.1)
	radial.match_finished = finished
	await _answer(how)
	assert_vector(_at(_runner)).override_failure_message(_said()).is_equal_approx(shot_from if stays else shot_from + Vector2(0, 1.6), Vector2(0.1, 0.1))
	assert_int(_t.main.move_trails.ledger.entries_for_unit(_runner.unit_id).size()).override_failure_message("trails of the step").is_equal(walked if stays else walked + 2)
	assert_int(_t.count("Runner takes back its move")).override_failure_message(_said()).is_equal(4 * int(stays))   # once for each drag
	assert_bool(_spent()).override_failure_message(_said()).is_equal(not stays and rule != "Dash")
	assert_int(_stepped()).override_failure_message(_said()).is_equal(int(not stays and rule != "Dash"))
	if seat in ["O", "G"]:
		assert_int(_sent("sync_unit_activation")).override_failure_message("the other table hears of the End").is_equal(1)
		assert_bool(_t.main._chat_input.has_focus()).override_failure_message("the chat has taken the answer").is_false()
	if stays and seat != "S":
		await _undo()
		assert_vector(_at(_runner)).override_failure_message("Ctrl+Z after the answer moves it:\n" + _said()).is_equal_approx(shot_from, Vector2(0.1, 0.1))
	await _handed_over(seat)


## Ctrl+Z before End gives the step back, all of it; the move before the shot stands.
func test_ctrl_z_gives_the_step_back(seat: String, again: bool, test_parameters := [["H", true], ["S", false], ["O", true], ["O", false]]) -> void:
	await _table(seat, "gf", [SHOOTER])
	assert_bool(await _t.start(_runner)).is_true()
	assert_float(await _drag(-4.0)).override_failure_message(_said()).is_equal_approx(4.0, 0.2)
	await _shoot()
	var shot_from := _at(_runner)
	await _undo()
	assert_vector(_at(_runner)).override_failure_message("the move before the shot is taken back:\n" + _said()).is_equal_approx(shot_from, Vector2(0.1, 0.1))
	assert_float(await _drag(2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	await _undo()
	assert_vector(_at(_runner)).override_failure_message("the step is not taken back:\n" + _said()).is_equal_approx(shot_from, Vector2(0.1, 0.1))
	if again:
		assert_float(await _drag(2.5)).override_failure_message("the step is not whole again:\n" + _said()).is_equal_approx(2.5, 0.2)
	await _end()
	assert_bool(_spent()).override_failure_message(_said()).is_equal(again)
	if seat == "O":
		assert_int(_mark_sent()).is_equal(1 if again else -1)
	assert_int(_stepped()).is_equal(1 if again else 0)


## GF and AoF only: no Hero joins a unit in the skirmish games. The step belongs to the whole unit, whichever of its models the
## player takes; a Hero without the rule holds the unit back, and the log says so.
func test_a_joined_hero_shares_the_step(seat: String, sys: String, faction: String, carries: bool, test_parameters := [
		["H", "gf", "custodian_brothers", true], ["S", "aof", "wood_elves", true], ["O", "gf", "custodian_brothers", true],
		["H", "aof", "wood_elves", false], ["S", "gf", "custodian_brothers", false]]) -> void:
	await _table(seat, sys, ["Hit & Run"], faction)
	var hero := _t.unit(sys, 1, "Captain", 1, 3, 0.0, 1.5, RIFLE, ["Hit & Run"] if carries else [])
	hero.unit_properties["faction_folder"] = faction
	EquipmentDistributor.attach_hero_to_unit(hero, _runner)
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	assert_float(await _drag(-4.0, _runner, _runner.get_alive_models_with_attached())).override_failure_message(_said()).is_equal_approx(4.0, 0.2)
	await _shoot()
	var shot_from := _at(hero)
	if not carries:
		assert_int(_t.count("Hit & Run: Runner stays put - not every model in the unit has the rule")).override_failure_message(_said()).is_equal(1)
		assert_int(_offers("Hit & Run", 3)).is_equal(0)
		await _handed_over(seat)
		return
	assert_int(_offers("Hit & Run", 3)).override_failure_message(_said()).is_equal(1)
	var heros := _t.ring(hero.models[0])
	assert_str(heros).override_failure_message("the Hero's ring is not the step's:\n" + _said()).contains("Advance 3\"")
	await _t.runner.simulate_frames(2)   # the ring just cleared still has its labels in this frame
	assert_str(_t.ring(_runner.models[0])).is_equal(heros)
	assert_float(await _drag(2.0, hero)).override_failure_message("the Hero's drag was refused:\n" + _said()).is_equal_approx(2.0, 0.2)
	await _drag(2.0, hero)
	assert_float(_at(hero).distance_to(shot_from)).override_failure_message("the Hero goes past 3\":\n" + _said()).is_between(1.8, 3.1)
	await _still_ours(seat)
	await _t.main.radial_menu_controller.card_toggle_activation(hero)   # the Activated chip of the Hero's card is the unit's
	await _t.runner.simulate_frames(5)
	assert_bool(_spent()).override_failure_message("the Hero's step counts for its unit:\n" + _said()).is_true()
	assert_array([_runner.is_activated, hero.is_activated]).override_failure_message("one of the two is left:\n" + _said()).is_equal([true, true])


## Only models that stand as spawned ones do are saved.
func _stand_as_spawned() -> void:
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")


func _save_and_load() -> void:
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(10)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if unit.get_name() == "Runner":
			_runner = unit
		elif unit.get_name() == "Guard":
			_guard = unit


## A file saved while the step is open holds the start of the activation: the loaded unit stands there and may act again.
func test_a_load_while_the_step_is_open(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, "gf", [SHOOTER])
	_stand_as_spawned()
	assert_bool(await _t.start(_runner)).is_true()
	assert_float(await _drag(-4.0)).is_equal_approx(4.0, 0.2)
	await _shoot()
	assert_int(_wounds()).override_failure_message("the shot hurt nobody, the case proves nothing:\n" + _said()).is_less(18)
	assert_float(await _drag(2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	await _save_and_load()
	assert_bool(CoreActivation.session_open(_runner.unit_id)).is_false()
	assert_bool(_runner.is_activated or _spent()).override_failure_message(_said()).is_false()
	assert_vector(_at(_runner)).override_failure_message("where the activation began").is_equal_approx(Vector2.ZERO, Vector2(0.2, 0.2))
	assert_int(_wounds()).override_failure_message("the shot is taken back with its wounds").is_equal(18)
	assert_int(int(_runner.unit_properties.get("shot_round", -1))).is_equal(-1)
	assert_bool(await _t.start(_runner)).override_failure_message("the loaded unit cannot start:\n" + _said()).is_true()


## The host's table has the shot of a guest's unit but neither its open step nor an End. The guest who loses the connection and
## comes back starts from that, and so does everyone when the host saves a file then and loads it. The unit does not shoot again.
## Its End offers the step as long as no model has moved for it; the inches of a step already begun are not given a second time.
func test_the_hosts_state_gives_no_second_shot_and_no_second_step(by_file: bool, begun: bool, rules: Array, test_parameters := [
		[false, false, [SHOOTER]], [true, false, [SHOOTER, "Dash"]], [false, true, [SHOOTER]], [true, true, [SHOOTER]]]) -> void:
	await _table("G", "gf", rules)
	_stand_as_spawned()
	await _start_and_shoot()
	var wounds := _wounds()
	assert_int(wounds).override_failure_message("the shot hurt nobody, the case proves nothing:\n" + _said()).is_less(18)
	var shot_from := _at(_runner)
	if begun:
		assert_float(await _drag(2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	await _back_from_the_hosts_state(by_file)
	assert_int(_wounds()).override_failure_message("the host has the shot").is_equal(wounds)
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _t.aim(_runner, _guard)
	await _t.shoot(_runner, _guard)
	assert_int(_wounds()).override_failure_message("a second shot:\n" + _said()).is_equal(wounds)
	assert_int(_t.count("Runner has already shot this round: press End")).override_failure_message(_said()).is_greater(0)
	assert_float(await _drag(2.0)).override_failure_message("a plain move after the shot:\n" + _said()).is_less(0.1)
	await _end()
	assert_int(_offers(SHOOTER, 3)).override_failure_message(_said()).is_equal((0 if by_file else 1) + (0 if begun else 1))   # the load cleared the first line
	assert_float(await _drag(2.0)).override_failure_message(_said()).is_equal_approx(0.0 if begun else 2.0, 0.2)
	assert_float(_at(_runner).distance_to(shot_from)).override_failure_message("farther than the rule goes:\n" + _said()).is_less(3.1)
	if not begun:
		await _end()
	assert_bool(_spent()).is_true()
	if rules.has("Dash"):
		await _end()
	await _handed_over("G")


## What the guest or a loaded file starts from: the host's table, on which no activation of the guest's unit is open.
func _back_from_the_hosts_state(by_file: bool) -> void:
	CoreActivation.reset_all(_t.main)
	if by_file:
		_t.net.is_host = true
		await _save_and_load()
		_t.net.is_host = false
		_t.lines.clear()


func test_a_begun_step_of_a_hero_is_not_given_again(timeout := 120000) -> void:
	await _table("G", "gf", ["Hit & Run"])
	var hero := _t.unit("gf", 1, "Captain", 1, 3, 0.0, 1.5, RIFLE, ["Hit & Run"])
	hero.unit_properties["faction_folder"] = "custodian_brothers"
	EquipmentDistributor.attach_hero_to_unit(hero, _runner)
	await _start_and_shoot()
	var shot_from := _at(hero)
	assert_float(await _drag(2.0, hero)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	assert_int(_mark_sent()).is_equal(1)
	await _back_from_the_hosts_state(false)
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _end()
	await _drag(2.0, hero)
	assert_float(_at(hero).distance_to(shot_from)).override_failure_message("farther than the rule goes:\n" + _said()).is_less(3.1)
	await _handed_over("G")


## End without a step declines it. Taking the unit's mark off by hand and ending it again brings no late step.
func test_a_declined_step_does_not_come_back(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _table(seat, "gf", [SHOOTER])
	await _start_and_shoot()
	await _end()
	assert_bool(_runner.is_activated).is_true()
	await _t.main.radial_menu_controller.card_toggle_activation(_runner)   # the mark comes off
	assert_bool(_runner.is_activated).is_false()
	SoloHarness.fresh_hotseat_turn(_t.main)
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	await _end()
	assert_int(_offers(SHOOTER, 3)).override_failure_message("offered again:\n" + _said()).is_equal(1)
	assert_bool(_runner.is_activated).override_failure_message(_said()).is_true()
	assert_bool(_spent()).is_false()


## A unit that its own weapon destroys has no step: its activation ends with the shot.
func test_a_unit_that_its_own_shot_destroys_has_no_step(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, "gf", [SHOOTER], "custodian_brothers", true, ["Hazardous"], 1)
	assert_bool(await _t.start(_runner)).is_true()
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 1, 1])).is_true()
	await _t.shoot(_runner, _guard)
	assert_bool(_runner.is_destroyed()).override_failure_message("it lives:\n" + _said()).is_true()
	assert_int(_offers(SHOOTER, 3)).override_failure_message(_said()).is_equal(0)
	assert_bool(CoreActivation.session_open(_runner.unit_id)).override_failure_message(_said()).is_false()


## GF / AoF Core Rules v3.6.1 p.1, Morale Tests: a unit tests for its wounds at the end of the activation. The step comes before
## that, so wounds from its own weapon do not take it away, even when the table has rolled the test already.
func test_a_unit_shaken_by_its_own_shot_keeps_the_step(seat: String, sys: String, test_parameters := [["H", "gf"], ["S", "aof"]]) -> void:
	await _table(seat, sys, ["Hit & Run"], "custodian_brothers" if sys == "gf" else "wood_elves", true, ["Hazardous"], 4)
	assert_bool(await _t.start(_runner)).is_true()
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 2, 2])).is_true()
	await _t.shoot(_runner, _guard)
	assert_int((_runner.models[0] as ModelInstance).wounds_current).override_failure_message(_said()).is_equal(2)
	assert_int(_offers("Hit & Run", 3)).override_failure_message(_said()).is_equal(1)
	assert_float(await _drag(2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	await _end()
	assert_bool(_spent()).is_true()
	await _handed_over(seat)


## The last enemy falls: the match goes on to its last round and counts the markers, so the step is still worth having.
func test_a_shot_at_the_last_enemy_leaves_the_step(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _table(seat, "gf", [SHOOTER])
	(_guard.models[0] as ModelInstance).wounds_current = 1
	await _start_and_shoot()
	assert_bool(_guard.is_destroyed()).override_failure_message("it lives:\n" + _said()).is_true()
	assert_int(_offers(SHOOTER, 3)).override_failure_message(_said()).is_equal(1)
	assert_float(await _drag(2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	await _end()
	assert_bool(_spent()).is_true()
	assert_bool(_runner.is_activated).is_true()


## The last activation of the match: the result waits for the End.
func test_the_match_ends_after_the_step(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _table(seat, "gf", [SHOOTER], "custodian_brothers", false)
	_guard.is_activated = true
	_t.main.opr_army_manager.current_round = 4
	assert_bool(await _t.start(_runner)).is_true()
	_t.main.seed_tray_rng(1)
	await _t.shoot(_runner, _guard)
	await _t.runner.simulate_frames(40)
	assert_int(_offers(SHOOTER, 3)).override_failure_message(_said()).is_equal(1)
	assert_float(await _drag(2.0)).override_failure_message("the match is over before the step:\n" + _said()).is_equal_approx(2.0, 0.2)
	await _end()
	assert_int(_stepped()).is_equal(1)
	var until := Time.get_ticks_msec() + 8000
	while CoreActivation.applies(_t.main) and not HandWoundsFacade.game_over(_t.main) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_bool(HandWoundsFacade.game_over(_t.main)).override_failure_message("no result after End:\n" + _said()).is_true()


## Dash is the other last move, and it comes after the step.
func test_dash_stays_open_after_a_shot(seat: String, sys: String, rules: Array, test_parameters := [
		["H", "gf", ["Dash"]], ["S", "gff", ["Dash"]], ["O", "gf", ["Dash"]], ["H", "gff", [SHOOTER, "Dash"]]]) -> void:
	await _table(seat, sys, rules)
	await _start_and_shoot()
	if rules.has(SHOOTER):
		assert_int(_t.count("Dash: Runner rolled")).override_failure_message("both at once:\n" + _said()).is_equal(0)
		assert_float(await _drag(2.5)).override_failure_message(_said()).is_equal_approx(2.5, 0.2)
		await _end()
		assert_bool(_spent()).is_true()
	assert_int(_t.count("Dash: Runner rolled")).override_failure_message(_said()).is_equal(1)
	await _still_ours(seat)
	assert_float(await _drag(1.8)).override_failure_message("the Dash was refused:\n" + _said()).is_equal_approx(1.8, 0.2)
	await _end()
	await _handed_over(seat)
	assert_int(_t.count("Dash: Runner rolled")).is_equal(1)
	assert_int(_stepped()).is_equal(1 if rules.has(SHOOTER) else 0)


## A Dash without a shot opens at End, after the plain move: Ctrl+Z takes back the Dash, not the move before it.
func test_ctrl_z_takes_back_the_dash_and_not_the_move_before(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, "gf", ["Dash"])
	assert_bool(await _t.start(_runner)).is_true()
	assert_float(await _drag(-4.0)).override_failure_message(_said()).is_equal_approx(4.0, 0.2)
	await _end()
	assert_int(_t.count("Dash: Runner rolled")).override_failure_message(_said()).is_equal(1)
	await _undo()
	assert_float(_at(_runner).y).override_failure_message("the move before the Dash is taken back:\n" + _said()).is_equal_approx(-4.0, 0.2)
	assert_float(await _drag(-1.8)).override_failure_message(_said()).is_equal_approx(1.8, 0.2)
	await _undo()
	assert_float(_at(_runner).y).override_failure_message("the Dash is not taken back:\n" + _said()).is_equal_approx(-4.0, 0.2)
	await _end()
	await _handed_over(seat)


## The last move is all that is left: no second shot, no other movement mode, no Cancel.
func test_nothing_else_starts_while_the_step_is_open(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, "gf", [SHOOTER])
	await _start_and_shoot()
	var shots := _t.lines.filter(func(l: String) -> bool: return l.contains("Runner fires")).size()
	assert_float(await _drag(2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	await _t.aim(_runner, _guard)
	await _t.runner.simulate_frames(20)
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("Runner fires")).size()).override_failure_message("it shoots again:\n" + _said()).is_equal(shots)
	assert_int(_t.count("Runner has only its Hit & Run Shooter move left: drag it, or press End")).override_failure_message(_said()).is_equal(1)
	assert_bool(CoreActivation.can_cancel(_runner.unit_id)).is_false()
	_t.main.object_manager._add_to_selection((_runner.models[0] as ModelInstance).node)
	await SoloHarness.movement_cap(_t.main, ObjectManager.MovementCap.RUSH)
	assert_vector(_at(_runner)).override_failure_message("the mode button puts it back:\n" + _said()).is_equal_approx(Vector2(0, 2), Vector2(0.2, 0.2))
	await _end()
	assert_bool(_spent()).override_failure_message(_said()).is_true()
	assert_int(_stepped()).is_equal(1)


## The last unit of the round: the round waits for the End too.
func test_the_round_waits_for_the_step(seat: String, test_parameters := [["H"], ["S"]]) -> void:
	await _table(seat, "gf", [SHOOTER], "custodian_brothers", false)
	_guard.is_activated = true
	await _start_and_shoot()
	await _t.runner.simulate_frames(40)
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("the round ended before the step:\n" + _said()).is_equal(1)
	assert_float(await _drag(2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	await _end()
	var until := Time.get_ticks_msec() + 8000
	while _t.main.opr_army_manager.current_round == 1 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message("the round goes on:\n" + _said()).is_equal(2)
	assert_int(_stepped()).is_equal(1)


## A second activation in the round (Second Wind) finds the use as the first one left it.
func test_a_second_activation_has_the_step_the_first_one_left(first_steps: bool, test_parameters := [[true], [false]]) -> void:
	await _table("H", "gf", [SHOOTER])
	await _start_and_shoot()
	if first_steps:
		await _drag(2.0)
	await _end()
	assert_bool(_spent()).is_equal(first_steps)
	CoreActivation.forget_activation(_t.main, _runner)
	_runner.deactivate()
	_guard.is_activated = true
	SoloHarness.fresh_hotseat_turn(_t.main)
	await _start_and_shoot()
	assert_int(_offers(SHOOTER, 3)).override_failure_message(_said()).is_equal(1 if first_steps else 2)


## No weapon fired, no step: the target stands out of range (with and without a move before), or the player ended without a shot.
func test_no_shot_gives_no_step(seat: String, walked: float, shoots: bool, test_parameters := [["H", 0.0, true], ["H", 4.0, true],
		["S", 0.0, true], ["S", 4.0, true], ["O", 4.0, true], ["G", 4.0, true], ["H", 4.0, false], ["S", 4.0, false]]) -> void:
	await _table(seat, "gf", [SHOOTER])
	(_guard.models[0] as ModelInstance).node.global_position.x = 34.0 * INCH
	assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
	if walked > 0.0:
		assert_float(await _drag(-walked)).override_failure_message(_said()).is_equal_approx(walked, 0.2)
	if shoots:
		await _t.shoot(_runner, _guard)
	else:
		await _end()
	assert_int(_offers(SHOOTER, 3)).override_failure_message("a step without a shot:\n" + _said()).is_equal(0)
	assert_int(int(_runner.unit_properties.get("shot_round", -1))).override_failure_message("booked as a shot").is_equal(-1)
	await _handed_over(seat)
	assert_float(await _drag(2.0)).override_failure_message("it still steps:\n" + _said()).is_less(0.1)
	assert_int(_stepped()).is_equal(0)
	assert_bool(RoundHarness.ai_wait_shown(_t.main)).override_failure_message("held by the wait, not by the rule").is_false()


## A game from before the core said whether a weapon rolled: the shot counts as it always did there.
func test_a_shot_in_an_older_game_still_counts(seat: String, two_targets: bool, test_parameters := [["H", false], ["S", false],
		["O", false], ["H", true]]) -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_106_CORE_TIERS
	await _table(seat, "gf", [])
	if two_targets:
		var cannon := OPRApiClient.OPRWeapon.new()
		cannon.name = "Cannon"
		cannon.range_value = 24
		cannon.attacks = 4
		(_runner.source_data as OPRApiClient.OPRUnit).weapons.append(cannon)
		var other := _t.unit("gf", 2, "Other", 1, 18, 12.0, 4.0, RIFLE)
		assert_bool(await _t.start(_runner)).override_failure_message(_said()).is_true()
		await SoloHarness.split_fire(_t.main, _runner, _guard, other, ["Cannon"])
		assert_str(_said()).contains("Rifle").contains("Cannon")
	else:
		await _start_and_shoot()
	assert_int(int(_runner.unit_properties.get("shot_round", -1))).override_failure_message("the shot is not booked:\n" + _said()).is_equal(1)
	await _handed_over(seat)


## Control: a rule that gives no step after a shot changes nothing, the shot ends the activation.
func test_a_unit_without_a_last_move_ends_with_its_shot(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, "gf", ["Hit & Run Fighter"], "orc_marauders")
	await _start_and_shoot()
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("then press End")).size()).override_failure_message(_said()).is_equal(0)
	await _handed_over(seat)
	assert_int(_t.count("Runner has already shot this round: press End")).override_failure_message("End is refused and runs all the same:\n" + _said()).is_equal(0)
