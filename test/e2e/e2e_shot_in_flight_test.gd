extends GdUnitTestSuite
## A shot runs for a while: its dice roll, and in an online room the target's owner rolls the saves on another table. Until it
## has landed, the shooter's own table refuses what would close its activation: Next Round, End, another attack, a new
## movement mode. A melee refuses them the same way. Otherwise the thrown shot was lost, or the unit attacked twice.

const ROUND := 2
const TOUGH := 18   # six hits never bring it to half: no morale test follows, which another table would have to roll

var t: SkirmishTable
var shooter: GameUnit
var foe: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()


func _saves_asked() -> Array:
	return t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "request_roll")


## The shooter's volley has thrown its hits and waits for the other table's saves.
## `block`: the target is a Regiments block, by the rules of this epoch.
func _shot_waits(host: bool, targets := 1, block := 0) -> void:
	t = await SkirmishTable.boot(self, "O")
	t.net.is_host = host
	t.net.peer_to_slot[1] = 1 if host else 2   # the peer that owns the target
	t.net.peer_to_slot[2] = 2
	t.net.human_slots = [2]
	t.main.opr_army_manager.current_round = ROUND
	shooter = t.unit("gff", 1, "Leader", 1, 3, -6, 0, {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": []})
	shooter.unit_properties["quality"] = 2
	foe = t.unit("aofr" if block > 0 else "gff", 2, "Enemy", targets, TOUGH, 8, 0)
	if block > 0:
		t.need_epoch(block)
		foe.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
		t.main.opr_army_manager.form_regiment(foe)
	t.unit("gff", 1, "Second", 1, 1, -6, 8)
	await t.start(shooter)
	SoloHarness.fire(t.main, shooter, foe)
	for i in 900:
		if not _saves_asked().is_empty():
			break
		await get_tree().process_frame
	assert_int(_saves_asked().size()).override_failure_message("the target's owner is asked for the saves").is_equal(1)


func test_nothing_closes_a_shot_that_waits_for_its_saves(door: String, host: bool, test_parameters := [
		["none", true], ["none", false], ["round", true], ["round", false], ["end", true], ["end", false], ["mode", false], ["shoot", false], ["fight", false]]) -> void:
	await _shot_waits(host)
	match door:   # "none": the shot lands undisturbed
		"round":
			t.main.next_round_btn.pressed.emit()
			await t.runner.simulate_frames(2)
			SoloHarness.action_confirm(t.main).resolve(true)
		"end":
			t.end(shooter)
		"mode":
			SoloHarness.movement_cap(t.main, CoreActivation.CAP_RUSH)
		"shoot":
			SoloHarness.fire(t.main, shooter, foe)
		"fight":
			SoloHarness.human_charge(t.main, shooter, foe)
	await t.runner.simulate_frames(10)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("the round moved on under the shot").is_equal(ROUND)
	assert_bool(t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "request_next_round")) \
		.override_failure_message("the host is asked to end the round under the shot").is_false()
	assert_bool(CoreActivation.session_open(shooter.unit_id)).override_failure_message("the shooter's activation was closed").is_true()
	assert_int(_saves_asked().size()).override_failure_message("a second attack was thrown").is_equal(1)
	var ask: Dictionary = _saves_asked()[0].p
	var ones: Array = []
	ones.resize(int(ask.count))
	ones.fill(1)
	SoloHarness.owner_roll_result(t.main, int(ask.req), ones)
	var t0 := Time.get_ticks_msec()
	while not shooter.is_activated and Time.get_ticks_msec() - t0 < 20000:   # the volley's result is shown in real time
		await get_tree().process_frame
	assert_int((foe.models[0] as ModelInstance).wounds_current).override_failure_message("the shot was lost").is_equal(TOUGH - ones.size())
	assert_bool(shooter.is_activated).is_true()
	assert_bool(t.lines.has("unknown handle")).is_false()


## Hotseat: both sides roll on this table, and the round button works while the dice are in the tray.
func test_the_round_waits_for_a_shot_on_one_table() -> void:
	t = await SkirmishTable.boot(self, "H")
	SoloHarness.instant(t.main, false)
	t.main.opr_army_manager.current_round = ROUND
	shooter = t.unit("gff", 1, "Leader", 1, 3, -6, 0, {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": []})
	foe = t.unit("gff", 2, "Enemy", 1, TOUGH, 8, 0)
	await t.start(shooter)
	SoloHarness.fire(t.main, shooter, foe)
	await t.runner.simulate_frames(4)
	assert_bool(shooter.is_activated).override_failure_message("the shot is still in the air").is_false()
	t.main.next_round_btn.pressed.emit()
	await t.runner.simulate_frames(2)
	SoloHarness.action_confirm(t.main).resolve(true)
	await t.runner.simulate_frames(4)
	assert_int(t.main.opr_army_manager.current_round).override_failure_message("the round moved on under the shot").is_equal(ROUND)
	var t0 := Time.get_ticks_msec()
	while not shooter.is_activated and Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
	assert_bool(shooter.is_activated).override_failure_message("the shot never landed").is_true()
	assert_bool(t.lines.has("unknown handle")).is_false()


## The owner takes figures of the target off the table while the saves are out, then puts the wounds on the first one. If that one is
## gone, its wounds go with it: it does not come back, one line says so, and the other keeps its own. The shooter's activation ends.
func test_a_target_taken_off_under_the_shot(gone: Array, test_parameters := [[[0]], [[1]], [[0, 1]]]) -> void:
	await _shot_waits(false, 2)
	for i: int in gone:
		t.net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": "sync_model_wounds", "a": [foe.unit_id, i, 0, false]}, t.net.table_number.wire()))
	await t.runner.simulate_frames(3)
	assert_int(foe.get_alive_count()).override_failure_message("fixture: the figures are still there").is_equal(2 - gone.size())
	var hits := int(_saves_asked()[0].p.count)
	var asked: Array = []   # the saves, then what the owner is asked for the figures that are left: all ones
	var t0 := Time.get_ticks_msec()
	while not shooter.is_activated and Time.get_ticks_msec() - t0 < 20000:
		if asked.size() < _saves_asked().size():
			var ask: Dictionary = _saves_asked()[asked.size()].p
			asked.append([ask.get("kind"), ask.get("ask", {}).get("choice", {}).get("id")])
			SoloHarness.owner_roll_result(t.main, int(ask.req), range(int(ask.count)).map(func(_i: int) -> int: return 1))
		await get_tree().process_frame
	assert_bool(shooter.is_activated).override_failure_message("the activation hangs, asked %s: %s" % [asked, t.lines]).is_true()
	for i: int in gone:
		assert_bool((foe.models[i] as ModelInstance).is_alive).override_failure_message("figure %d came back" % i).is_false()
	assert_int(t.count("Enemy: a model left the table under the dice")).override_failure_message("%s" % [t.lines]).is_equal(1 if 0 in gone else 0)
	for m: ModelInstance in foe.get_alive_models():
		assert_int(m.wounds_current).override_failure_message("asked %s: %s" % [asked, t.lines]).is_equal(TOUGH if 0 in gone else TOUGH - hits)


## An attack that was cut off goes on after its wounds came through and the record of them did not: the core tells again of a model's
## wounds and then of its death. It fell by those, so it does not come back in between and nobody says that it was taken off.
func test_a_death_told_again_is_no_model_taken_off() -> void:
	await _shot_waits(true, 2)
	var start := CoreActivation._start_models(t.main)
	var fallen := foe.models[0] as ModelInstance
	var at: Vector3 = fallen.node.global_position
	fallen.apply_damage(TOUGH)
	var told := func(left: int) -> Dictionary: return {"unit": foe.unit_id, "loss_line": false,
			"models": [{"slot": 0, "at": at, "wounds_left": left, "dead": left == 0}]}
	await CoreActivation.land_step(t.main, shooter, [told.call(1), told.call(0)], start, {"again": true})
	assert_bool(fallen.is_alive).override_failure_message("it came back: %s" % [t.lines]).is_false()
	assert_int(t.count("Enemy: a model left the table under the dice")).override_failure_message("%s" % [t.lines]).is_equal(0)
	assert_int(foe.get_alive_count()).is_equal(1)


## The core goes on with a model that a hand has taken off: whatever it does to it, one line says that the wounds went with it.
func test_a_model_taken_off_is_named_once(left: Array, test_parameters := [[[5, 2]], [[5, 0]], [[0]]]) -> void:
	await _shot_waits(true, 2)
	var start := CoreActivation._start_models(t.main)
	var off := foe.models[0] as ModelInstance
	var at: Vector3 = off.node.global_position
	off.apply_damage(TOUGH)
	await CoreActivation.land_step(t.main, shooter, left.map(func(w: int) -> Dictionary: return {"unit": foe.unit_id, "loss_line": false,
			"models": [{"slot": 0, "at": at, "wounds_left": w, "dead": w == 0}]}), start, {})
	assert_bool(off.is_alive).is_false()
	assert_int(t.count("Enemy: a model left the table under the dice")).override_failure_message("%s" % [t.lines]).is_equal(1)
	assert_int((foe.models[1] as ModelInstance).wounds_current).is_equal(TOUGH)


## A melee: the owner takes the first of its two models off while the saves are out. The core still counts it and moves its mate into
## contact. The mate goes there all the same.
func test_a_model_taken_off_costs_its_mate_no_move(taken: bool, test_parameters := [[false], [true]]) -> void:
	t = await SkirmishTable.boot(self, "O")
	t.net.is_host = false
	t.net.peer_to_slot[1] = 2
	t.net.peer_to_slot[2] = 1
	t.net.human_slots = [2]
	t.main.opr_army_manager.current_round = ROUND
	shooter = t.unit("gf", 1, "Leader", 1, 12, 0, 0, {"name": "Blade", "range_in": 0, "attacks": 6, "count": 1, "rules": []})
	shooter.unit_properties["quality"] = 2
	foe = t.unit("gf", 2, "Enemy", 2, TOUGH, 6, 0)
	var mate := foe.models[1] as ModelInstance
	mate.node.global_position.z = 2.2 * 0.0254
	await t.start(shooter)
	await t.walk(shooter, 6.0 - 1.26, 0.0, CoreActivation.CAP_CHARGE)
	var fought_at: Vector3 = (shooter.models[0] as ModelInstance).node.global_position   # it steps back 1" after the melee
	SoloHarness.human_charge(t.main, shooter, foe)
	var asked := 0
	var t0 := Time.get_ticks_msec()
	while not shooter.is_activated and Time.get_ticks_msec() - t0 < 30000:
		if asked < _saves_asked().size():
			if taken and asked == 0:
				t.net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": "sync_model_wounds", "a": [foe.unit_id, 0, 0, false]}, t.net.table_number.wire()))
				await t.runner.simulate_frames(3)
				assert_int(foe.get_alive_count()).override_failure_message("fixture: the model is still there").is_equal(1)
			var ask: Dictionary = _saves_asked()[asked].p
			asked += 1
			SoloHarness.owner_roll_result(t.main, int(ask.req), range(int(ask.count)).map(func(_i: int) -> int: return 1))
		await get_tree().process_frame
	assert_bool(shooter.is_activated).override_failure_message("the melee hangs, asked %d: %s" % [asked, t.lines]).is_true()
	assert_int(foe.get_alive_count()).is_equal(1 if taken else 2)
	var gap := mate.node.global_position.distance_to(fought_at) / 0.0254
	assert_float(gap).override_failure_message("the mate is %.2f in away: %s" % [gap, t.lines]).is_between(1.2, 1.4)


## The owner takes figure `i` of the target off the table.
func _taken_off(i: int) -> void:
	t.net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": "sync_model_wounds", "a": [foe.unit_id, i, 0, false]}, t.net.table_number.wire()))
	await t.runner.simulate_frames(3)
	assert_bool((foe.models[i] as ModelInstance).is_alive).override_failure_message("fixture: figure %d is still there" % i).is_false()


## The same for a block of two, one behind the other: the saves of the shot fail `wounds` times and the core puts those on the rear
## figure. With that one gone they go with it, one line says so and the front one is whole. With the front one gone the rear one takes them.
## By the rules that move a block as one body (201) the block counts anew when a hand takes one off, before them it does not.
func test_a_figure_taken_off_a_block_stays_off(off: int, wounds: int, epoch: int, test_parameters := [[1, 1, 201], [1, 2, 201], [0, 1, 201],
		[0, 2, 201], [1, 2, 199], [0, 2, 199]]) -> void:
	await _shot_waits(false, 2, epoch)
	await _taken_off(off)
	var answered := 0
	var t0 := Time.get_ticks_msec()
	while not shooter.is_activated and Time.get_ticks_msec() - t0 < 20000:
		if answered < _saves_asked().size():
			var ask: Dictionary = _saves_asked()[answered].p
			var fails := wounds if answered == 0 else 0
			answered += 1
			SoloHarness.owner_roll_result(t.main, int(ask.req), range(int(ask.count)).map(func(n: int) -> int: return 1 if n < fails else 6))
		await get_tree().process_frame
	assert_bool(shooter.is_activated).override_failure_message("the activation hangs: %s" % [t.lines]).is_true()
	_block_stands(off, wounds if off == 0 else 0)
	assert_int(t.count("Enemy: a model left the table under the dice")).override_failure_message("%s" % [t.lines]).is_equal(off)


## Figure `off` of the block is off the table and the other one has lost `lost` wounds; the block's own count says the same.
func _block_stands(off: int, lost: int) -> void:
	var other := foe.models[1 - off] as ModelInstance
	assert_bool((foe.models[off] as ModelInstance).is_alive).override_failure_message("the figure came back: %s" % [t.lines]).is_false()
	assert_bool(other.is_alive).override_failure_message("%s" % [t.lines]).is_true()
	assert_int(other.wounds_current).override_failure_message("%s" % [t.lines]).is_equal(TOUGH - lost)
	assert_int(int(t.main.opr_army_manager.regiments[foe.unit_id].wounds_taken)).override_failure_message("the count of the block is %d: %s" % [t.main.opr_army_manager.regiments[foe.unit_id].wounds_taken, t.lines]).is_equal(TOUGH + lost)


## The figure goes between two landings on the block, the first of which wounded the rear one.
func test_a_figure_taken_off_a_block_between_two_landings(off: int, epoch: int, test_parameters := [[0, 201], [1, 201], [0, 199], [1, 199]]) -> void:
	await _shot_waits(false, 2, epoch)
	var start := CoreActivation._start_models(t.main)
	var landings: Array = []
	var done := {}
	for left: int in [TOUGH - 1, TOUGH - 3]:
		landings.append({"unit": foe.unit_id, "loss_line": false, "models": [{"slot": 1, "at": Vector3.ZERO, "wounds_left": left, "dead": false}]})
		await CoreActivation.land_step(t.main, shooter, landings, start, done)
		if left == TOUGH - 1:
			await _taken_off(off)
	_block_stands(off, 3 if off == 0 else 0)


## An attack that was cut off goes on after its wounds on a block came through and the word of them did not, only that of an earlier wound.
## The core tells them again, and nothing changes: a wound, a loss, a wound on a figure in front, a healing, and one on the joined Hero.
func test_wounds_on_a_block_told_again_change_nothing(what: String, rows: Array, test_parameters := [["the wounded figure", [[1, TOUGH - 7]]],
		["the wounded figure falls", [[1, 0], [0, TOUGH - 5]]], ["the front one", [[0, TOUGH - 4]]], ["healed", [[1, TOUGH - 2]]], ["its Hero", [[1, TOUGH - 7]]]]) -> void:
	await _shot_waits(true, 2, 201)
	var hero: GameUnit = null
	if what == "its Hero":
		hero = t.unit("aofr", 2, "Lord", 1, TOUGH, 8, 3, {}, ["Hero"])
		EquipmentDistributor.attach_hero_to_unit(hero, foe)
	var start := CoreActivation._start_models(t.main)
	var told := func(unit: GameUnit, lost: Array) -> Dictionary: return {"unit": unit.unit_id, "loss_line": false, "models": lost.map(func(r: Array) -> Dictionary:
		return {"slot": r[0], "at": (unit.models[r[0]] as ModelInstance).node.global_position, "wounds_left": r[1], "dead": r[1] == 0})}
	var landings: Array = [told.call(foe, [[1, TOUGH - 5]])]
	var done := {}
	await CoreActivation.land_step(t.main, shooter, landings, start, done)
	var word := done.duplicate(true)
	landings.append(told.call(foe, rows))
	if hero != null:
		landings.append(told.call(hero, [[0, TOUGH - 1]]))
	await CoreActivation.land_step(t.main, shooter, landings, start, done)
	var reg: Regiment = t.main.opr_army_manager.regiments[foe.unit_id]
	var stands := func() -> Array: return [foe.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0),
		reg.wounds_taken, reg.picked.duplicate(), hero.models[0].wounds_current if hero != null else 0]
	var once: Array = stands.call()
	for r: Array in rows:
		assert_int(once[0][r[0]]).override_failure_message("fixture: %s" % [once]).is_equal(r[1])
	await CoreActivation.land_step(t.main, shooter, landings, start, word.merged({"again": true}))
	assert_array(stands.call()).override_failure_message("%s" % [t.lines]).is_equal(once)


## The record of a cut attack knows of five wounds on the rear figure of a block, and more have landed than it knows of, or a hand was on
## that figure since. The host lands the rest: a healing by hand stays, a wound by hand and one of the attack count as one.
func test_a_cut_attack_lands_what_is_missing(what: String, there: int, lands: Array, lost: int, test_parameters := [["nothing between", 5, [7], 7],
		["two landings came through", 9, [7, 9], 9], ["one of two came through", 7, [7, 9], 9], ["healed by hand", 3, [7], 5],
		["wounded by hand", 6, [7], 7], ["wounded more by hand", 9, [7], 9]]) -> void:
	await _shot_waits(true, 2, 201)
	var start := CoreActivation._start_models(t.main)
	var landings: Array = []
	var done := {}
	for left: int in [5] + lands:
		landings.append({"unit": foe.unit_id, "loss_line": false, "models": [{"slot": 1, "at": Vector3.ZERO, "wounds_left": TOUGH - left, "dead": false}]})
		if landings.size() == 1:
			await CoreActivation.land_step(t.main, shooter, landings, start, done)
	t.net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": "sync_model_wounds", "a": [foe.unit_id, 1, TOUGH - there, true]}, t.net.table_number.wire()))
	assert_int((foe.models[1] as ModelInstance).wounds_current).override_failure_message("fixture: %s" % what).is_equal(TOUGH - there)
	await CoreActivation.land_step(t.main, shooter, landings, start, done.merged({"again": true}))
	assert_array(foe.models.map(func(m: ModelInstance) -> int: return TOUGH - m.wounds_current)).override_failure_message("%s: %s" % [what, t.lines]).is_equal([0, lost])
	assert_int(int(t.main.opr_army_manager.regiments[foe.unit_id].wounds_taken)).override_failure_message(what).is_equal(lost)


## Two figures were pushed 2" and the attack was cut off. It goes on with the places of its start. The first figure has gone since, by
## hand or by the core, and the second stands where that one stood at the start. Its wound is its own.
func test_a_wound_after_a_push_finds_its_model(gone: String, test_parameters := [["nobody"], ["by hand"], ["by the core"]]) -> void:
	await _shot_waits(true, 2)
	var two := foe.models
	var step := Vector3(0.0, 0.0, -2.0 * 0.0254)
	two[1].node.global_position = two[0].node.global_position - step
	var at: Array = [two[0].node.global_position, two[1].node.global_position]
	var begun := CoreActivation._start_models(t.main)
	var wound := func(slot: int, left: int) -> Dictionary: return {"unit": foe.unit_id, "loss_line": false,
			"models": [{"slot": slot, "at": at[slot] + step, "wounds_left": left, "dead": left == 0}]}
	var landings: Array = [{"unit": foe.unit_id, "models": [], "moved_to": at.map(func(p: Vector3) -> Vector3: return p + step)}]
	if gone == "by the core":
		landings.append(wound.call(0, 0))
	var done := {}
	await CoreActivation.land_step(t.main, shooter, landings, CoreActivation._start_models(t.main), done)
	if gone == "by hand":
		two[0].apply_damage(TOUGH)
	landings.append(wound.call(1, TOUGH - 2))
	await CoreActivation.land_step(t.main, shooter, landings, begun, done.merged({"again": true}))
	assert_int(two[1].wounds_current).override_failure_message("the wound was lost: %s" % [t.lines]).is_equal(TOUGH - 2)
	assert_int(two[0].wounds_current).is_equal(TOUGH if gone == "nobody" else 0)
	assert_vector(two[1].node.global_position).override_failure_message("pushed twice").is_equal_approx(at[1] + step, Vector3.ONE * 0.001)


## One table, no net. A hand changes one figure of a block of four with Tough(3), then a shot puts one wound on the block. The hand's change
## counts and stays: a wound on the card, a fallen figure given back alone or with its unit.
func test_a_shot_after_a_change_by_hand_on_a_block(by: String, left: Array, test_parameters := [["nobody", [3, 3, 3, 2]], ["the card", [2, 3, 3, 2]],
		["one figure back", [3, 3, 3, 2]], ["the unit back", [3, 3, 3, 2]]]) -> void:
	t = await SkirmishTable.boot(self, "H")
	t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	shooter = t.unit("aofr", 1, "Leader", 1, 3, -6, 0, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	foe = t.unit("aofr", 2, "Enemy", 4, 3, 8, 0)
	foe.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	var reg: Regiment = t.main.opr_army_manager.form_regiment(foe)
	var menu: Node = t.main.radial_menu_controller
	match by:
		"the card":
			menu.card_open_wounds(foe)
			menu.wounds_dialog.minus_button.pressed.emit()
			menu.wounds_dialog.close()
		"one figure back", "the unit back":
			for i in 3:
				t.main.opr_army_manager.regiment_take_casualty(reg.tray)
			assert_bool((foe.models[3] as ModelInstance).is_alive).override_failure_message("fixture: the rear figure stands").is_false()
			if by == "the unit back":
				menu._revive_unit_dead({"revive_unit": foe})
			else:
				menu._revive_dead({"revive_unit": foe, "revive_model": foe.models[3]})
	assert_bool(await t.start(shooter)).is_true()
	SkirmishTable.next_dice(t.main, [6, 1])
	await t.shoot(shooter, foe)
	var log := "\n".join(t.lines)
	assert_array(foe.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)).override_failure_message(log).is_equal(left)
	assert_int(reg.wounds_taken).override_failure_message(log).is_equal(12 - left.reduce(func(sum: int, w: int) -> int: return sum + w))
