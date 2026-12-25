extends GdUnitTestSuite
## One charge can wound a unit twice for the same reason: Impact and Heavy Impact, or Retaliate and Deathstrike after the Counter
## strikes and again after the strike back. The owner places each lot on its own (GF / AoF Core Rules v3.6.1 p. 1), the card names the
## wounds that are left after every ignore roll, and the table loses the models the owner clicked, no others. Each Deadly wound is
## placed on its own too, with all its damage on that model (p. 2).
## Real: the main scene, the rules core, the charge and the shot, the prompt, the guest's answers on the wire. Constructed: a clicked model
## is handed to the open prompt by name, because the models of a pile-in hide each other from the camera.

const FAIL := 1
const HIT := 0   # any face but a 1

var _t: SkirmishTable
var _guard: GameUnit
var _foe: GameUnit
var _hero: GameUnit   # joined to the Guard; a click on a model past the Guard's own is a click on it
var _epoch: int
var _wired: Array[int] = []


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	_wired.clear()
	_hero = null


func after_test() -> void:
	CoreActivation.finish_replace_pick(false)
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch


## `seat`: "H" two players at one table, "S" against the computer, "O" online, the guest owns the Guard. The dice lie at once, except
## while a question about wounds may open; every die comes from the tray's seed, then too.
func _table(seat: String) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(199)
	if seat == "O":
		_t.seat_guest(30.0)
	SoloHarness.instant(_t.main, true)
	SkirmishTable.seed_every_throw(_t.main)
	_t.main.battle_log.entry_added.connect(func(entry: Dictionary) -> void:
		var line := str(entry["text"])
		if line.contains("defend: ") or line.contains("defends: ") or line.contains("Regeneration") or line.contains("Protection Feat"):
			SoloHarness.instant(_t.main, false)
		elif line.contains(" takes "):
			SoloHarness.instant(_t.main, true))


func _said() -> String:
	return "\n".join(_t.lines)


func _dice(faces: Array) -> void:
	assert_bool(SkirmishTable.next_dice(_t.main, faces)).override_failure_message("no seed for %s" % [faces]).is_true()


func _standing() -> Array:
	return _guard.get_alive_models().map(func(m: ModelInstance) -> int: return m.model_index)


## The number on the open card, or 0.
func _card() -> int:
	for label: Label in _t.main.find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and label.text.begins_with("Allocate "):
			return int(label.text)
	return 0


## Answers the open question of `unit`: a click on each model of `on`, or a right click when `on` is empty.
func _answer(unit: GameUnit, on: Array) -> void:
	for index: int in on if not on.is_empty() else [-1]:
		var past := index - unit.models.size()
		SoloHarness.wound_pick(_t.main, unit if past < 0 else _hero, index if past < 0 else past)
		await _t.runner.simulate_frames(3)


## The guest's side of the wire: its saves fail, its strikes hit, it ignores one wound. Returns the open question about the Guard's
## wounds, or {}.
func _wire() -> Dictionary:
	for f in _t.net.wire if _t.net != null else []:
		var p: Dictionary = f["p"]
		if str(f["t"]) != "request_roll" or int(p["req"]) in _wired:
			continue
		var choice: Dictionary = (p.get("ask", {}) as Dictionary).get("choice", {})
		if str(choice.get("id", "")).begins_with("wound_alloc:"):
			return p
		_wired.append(int(p["req"]))
		var faces: Array = []
		if choice.is_empty():
			faces.resize(int(p["count"]))
			faces.fill(6 if str(p["kind"]) == "attack" else 1)
			if str(p["kind"]) == "regeneration":
				faces[0] = 6
		elif not str(choice["id"]).begins_with("post_melee:"):
			faces = [str(choice["options"][0])]
		_t.answer_owner(int(p["req"]), faces)
	return {}


## Plays `act`. `answers`: per question the models the owner clicks, [] = left to the game; `then` = the dice after each answer.
## Returns what the owner was asked: the number on the card and the models that stood, per question.
func _play(act: Callable, answers: Array, then: Array = []) -> Array:
	var done := [false]
	(func() -> void:
		await act.call()
		done[0] = true).call()
	var asked: Array = []
	var until := Time.get_ticks_msec() + 30000
	while not done[0] and Time.get_ticks_msec() < until and asked.size() < 8:
		for card: Node in _t.main.find_children("*", "PromptCard", false, false):
			if not card.is_queued_for_deletion():
				(card as PromptCard).resolve(true)
		var guest := _wire()
		var prompted := SoloHarness.wound_prompt_unit(_t.main)
		if prompted != null and prompted != _guard:
			await _answer(prompted, [])
		elif prompted != null or not guest.is_empty():
			var on: Array = answers[asked.size()] if asked.size() < answers.size() else []
			var number := _card() if guest.is_empty() else int(guest["ask"]["choice"]["wounds"])
			if asked.size() < then.size():
				_dice(then[asked.size()])
			asked.append([number, _standing()])
			if guest.is_empty():
				await _answer(_guard, on)
			else:
				_wired.append(int(guest["req"]))
				var slots := on.map(func(i: int) -> String: return "slot:%d" % i)
				_t.answer_owner(int(guest["req"]), [",".join(slots)] if not on.is_empty() else [])
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("it does not end, asked %s:\n%s" % [asked, _said()]).is_true()
	return asked


## The Foe charges the Guard and wounds it twice, two wounds each time.
func _charge_twice(what: String, seat: String, answers: Array) -> Array:
	await _table(seat)
	var mine := 1 if seat == "S" else 2
	var blade := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
	var first: Array
	var second: Array
	var online := seat == "O"   # the guest throws the Guard's dice itself
	if what == "impact":
		_foe = _t.unit("aof", 3 - mine, "Foe", 1, 12, 3.0, 0.0, blade, ["Impact(2)", "Heavy Impact(2)"])
		_guard = _t.unit("aof", mine, "Guard", 10, 1, 0.0, 0.0, blade)
		_foe.unit_properties["faction_folder"] = "havoc_warriors"
		first = [HIT, HIT] if online else [HIT, HIT, FAIL, FAIL]
		second = [HIT, HIT, FAIL] if online else [HIT, HIT, FAIL, FAIL, FAIL]
	else:
		# As wide as the Guard, so that its Hero strikes too.
		_foe = _t.unit("aof", 3 - mine, "Foe", 9, 3 if what == "Retaliate" else 1, 3.0, 0.0, blade, [what + "(1)"])
		_guard = _t.unit("aof", mine, "Guard", 10, 1, 0.0, 0.0, {"name": "Spear", "range_in": 0, "attacks": 2, "count": 1, "rules": ["Counter"]})
		var sarge := _t.unit("aof", mine, "Sarge", 1, 3, 0.0, 12.0, {"name": "Sword", "range_in": 0, "attacks": 2, "count": 1, "rules": []}, ["Hero"])
		EquipmentDistributor.attach_hero_to_unit(sarge, _guard)
		sarge.unit_properties["quality"] = 2
		_foe.unit_properties["faction_folder"] = "deep_sea_elves" if what == "Retaliate" else "kingdom_of_angels"
		first = [FAIL, FAIL] if online else [HIT, HIT, FAIL, FAIL, FAIL, FAIL]
		second = [FAIL, FAIL, FAIL] if online else [FAIL, HIT, HIT, FAIL, FAIL, FAIL, FAIL]
	_guard.unit_properties["quality"] = 2
	_guard.models[0].properties["equipment"] = ["Musician"]   # one model of another kind, so it matters who falls
	for u: GameUnit in [_guard, _foe]:
		u.unit_properties["defense"] = 6
	if seat != "S":
		assert_bool(await _t.start(_foe)).override_failure_message(_said()).is_true()
	_dice(first)
	return await _play(func() -> void:
		if seat == "S":
			await SoloHarness.ai_charge(_t.main, _foe, {"target": _guard})
		else:
			await SoloHarness.human_charge(_t.main, _foe, _guard, true), answers, [second])


@warning_ignore("unused_parameter")
func test_each_lot_of_wounds_is_placed_by_its_owner(what: String, seat: String, first: Array, second: Array, test_parameters := [
		["impact", "H", [3, 4], [5, 6]], ["impact", "S", [3, 4], [5, 6]], ["impact", "O", [3, 4], [5, 6]],
		["impact", "H", [], [5, 6]], ["impact", "O", [], [5, 6]], ["impact", "S", [], []],
		["Retaliate", "H", [3, 4], [5, 6]], ["Retaliate", "S", [], [5, 6]], ["Retaliate", "O", [3, 4], [5, 6]],
		["Deathstrike", "H", [3, 4], [5, 6]], ["Deathstrike", "O", [], [5, 6]]]) -> void:
	var asked := await _charge_twice(what, seat, [first, second])
	assert_int(asked.size()).override_failure_message("asked %s:\n%s" % [asked, _said()]).is_equal(2)
	assert_array(asked.map(func(a: Array) -> int: return a[0])).override_failure_message("the cards: %s\n%s" % [asked, _said()]).is_equal([2, 2])
	assert_array(asked.map(func(a: Array) -> int: return (a[1] as Array).size())).override_failure_message(_said()).is_equal([10, 8])
	for clicked: int in first + second:
		assert_array(_standing()).override_failure_message("model %d was clicked:\n%s" % [clicked, _said()]).not_contains([clicked])
	assert_int(_standing().size()).override_failure_message("%s stand:\n%s" % [_standing(), _said()]).is_equal(6)
	assert_str(_said()).not_contains("refused")


## The card asks for the wounds that will land: after Regeneration, after a Protection Feat, with a joined Hero, and one per Deadly
## wound. The dice are free: what the card says and what falls must be the same.
@warning_ignore("unused_parameter")
func test_the_card_names_the_wounds_that_land(seat: String, rule: String, dice: int, test_parameters := [
		["H", "Regeneration", 1], ["S", "Regeneration", 3], ["O", "Regeneration", 1],
		["H", "Protection Feat", 1], ["H", "Hero", 1], ["H", "Deadly(3)", 1]]) -> void:
	await _table(seat)
	var mine := 1 if seat == "S" else 2
	var tough := 3 if rule.begins_with("Deadly") else 1
	_foe = _t.unit("gf", 3 - mine, "Foe", 4, 1, 10.0, 0.0,
		{"name": "Gun", "range_in": 24, "attacks": 3 if tough == 1 else 1, "count": 4, "rules": [rule] if tough == 3 else []})
	_guard = _t.unit("gf", mine, "Guard", 10, tough, 0.0, 0.0, {}, [rule] if rule in ["Regeneration", "Protection Feat"] else [])
	if rule == "Hero":
		var sarge := _t.unit("gf", mine, "Sarge", 1, 3, 0.0, 12.0, {}, ["Hero"])
		EquipmentDistributor.attach_hero_to_unit(sarge, _guard)
	_guard.models[0].properties["equipment"] = ["Musician"]
	_guard.unit_properties["defense"] = 6
	if seat != "S":
		assert_bool(await _t.start(_foe)).override_failure_message(_said()).is_true()
	_t.main.seed_tray_rng(dice)
	var asked := await _play(func() -> void:
		if seat == "S":
			await SoloHarness.ai_shoot_through_core(_t.main, {"unit": _foe, "target": _guard, "moved": false, "action": AiDecision.Action.HOLD})
		else:
			await _t.shoot(_foe, _guard), [[]])
	assert_int(asked.size()).override_failure_message("asked %s:\n%s" % [asked, _said()]).is_equal(1)
	var fell := 10 - _standing().size()
	assert_int(fell).override_failure_message(_said()).is_greater(0)
	assert_int(asked[0][0]).override_failure_message("the card asks for %d, %d fall:\n%s" % [asked[0][0], fell, _said()]).is_equal(fell)
	if rule in ["Regeneration", "Protection Feat"]:
		assert_object(RegEx.create_from_string("[1-9]\\d* wounds? ignored").search(_said())).override_failure_message(
			"nothing was ignored, the case proves nothing:\n" + _said()).is_not_null()


## Seeds the tray so that its next dice lie in `spans`, each [lowest, highest].
func _dice_in(spans: Array) -> void:
	for s in range(1, 200000):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		if spans.all(func(span: Array) -> bool:
			var face := rng.randi_range(1, 6)
			return face >= int(span[0]) and face <= int(span[1])):
			_t.main.seed_tray_rng(s)
			return
	fail("no seed for %s" % [spans])


func _wounds() -> Array:
	var models: Array = _guard.models + (_hero.models if _hero != null else [])
	return models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)


func _weapon(title: String, melee: bool, count: int, rules: Array) -> OPRApiClient.OPRWeapon:
	var w := OPRApiClient.OPRWeapon.new()
	w.name = title
	w.range_value = 0 if melee else 24
	w.attacks = 1
	w.count = count
	w.special_rules.assign(rules)
	return w


## The Guard's `models`, `tough` wounds each, with or without a Hero, take `deadly` Deadly(3) wounds and `plain` others; `ignore` =
## the ignore dice of Regeneration, in spans. Returns what the owner was asked.
func _deadly_volley(seat: String, melee: bool, models: int, tough: int, deadly: int, plain: int, ignore: Array, on: Array, hero: bool) -> Array:
	await _table(seat)
	var mine := 1 if seat == "S" else 2
	_foe = _t.unit("gf", 3 - mine, "Foe", deadly + plain, 1, 3.0 if melee else 10.0, 0.0)
	var weapons: Array = [_weapon("Lance", melee, deadly, ["Deadly(3)"])]
	if plain > 0:
		weapons.append(_weapon("Gun", melee, plain, []))
	_foe.source_data.weapons.assign(weapons)
	_foe.unit_properties["quality"] = 2
	_guard = _t.unit("gf", mine, "Guard", models, tough, 0.0, 0.0, {}, ["Regeneration"] if not ignore.is_empty() else [])
	_guard.models[0].properties["equipment"] = ["Musician"]   # one model of another kind, so it matters who falls
	_guard.unit_properties["defense"] = 6
	if hero:
		_hero = _t.unit("gf", mine, "Sarge", 1, 6, 0.0, 12.0, {}, ["Hero"])
		EquipmentDistributor.attach_hero_to_unit(_hero, _guard)
		_hero.unit_properties["defense"] = 6
	if seat != "S":
		assert_bool(await _t.start(_foe)).override_failure_message(_said()).is_true()
	# From 2 to 5 a die hits and fails its save; the guest throws its own.
	var dice: Array = []
	for i in (deadly + plain) * (1 if seat == "O" else 2):
		dice.append([2, 5])
	_dice_in(dice + ignore)
	return await _play(func() -> void:
		if seat == "S":
			await SoloHarness.ai_shoot_through_core(_t.main, {"unit": _foe, "target": _guard, "moved": false, "action": AiDecision.Action.HOLD})
		elif melee:
			await SoloHarness.human_charge(_t.main, _foe, _guard, true)
		else:
			await _t.shoot(_foe, _guard), [on])


const NO := [1, 4]   # the ignore die fails
const YES := [5, 6]


## `on`: the clicks in order, `refused`: how many of them the card refuses because a wounded Tough model stands.
@warning_ignore("unused_parameter")
func test_every_deadly_wound_is_placed_by_its_owner(what: String, seat: String, tough: int, deadly: int, plain: int, ignore: Array,
		on: Array, refused: int, left: Array, test_parameters := [
		["two models", "H", 3, 2, 0, [], [3, 5], 0, [3, 3, 3, 0, 3, 0]],
		["two models", "S", 3, 2, 0, [], [3, 5], 0, [3, 3, 3, 0, 3, 0]],
		["two models", "O", 3, 2, 0, [], [3, 5], 0, [3, 3, 3, 0, 3, 0]],
		["in a melee", "H", 3, 2, 0, [], [3, 5], 0, [3, 3, 3, 0, 3, 0]],
		["bound to the wounded one", "H", 6, 2, 0, [], [3, 5, 3], 1, [6, 6, 6, 0, 6, 6]],
		["with plain wounds", "H", 3, 2, 2, [], [3, 5, 1, 0, 1], 1, [3, 1, 3, 0, 3, 0]],
		["with plain wounds", "O", 3, 2, 2, [], [3, 5, 1, 1], 0, [3, 1, 3, 0, 3, 0]],
		["one ignored", "H", 3, 2, 0, [YES, YES, YES, NO, NO, NO], [3, 5], 0, [3, 3, 3, 3, 3, 0]],
		["a part ignored", "H", 3, 2, 0, [YES, NO, NO, NO, NO, NO], [3, 5, 3], 1, [3, 3, 3, 0, 3, 3]],
		["more Deadly wounds than wounds left", "H", 1, 3, 0, [YES, YES, YES, YES, YES, YES, NO, NO, NO], [0, 1, 1], 0, [1, 0]],
		["the Hero last", "H", 3, 3, 0, [], [0, 1, 2], 0, [0, 0, 3]],
		["the Hero last", "S", 3, 3, 0, [], [0, 1, 2], 0, [0, 0, 3]]]) -> void:
	var hero := what == "the Hero last"
	var asked := await _deadly_volley(seat, what == "in a melee", left.size() - int(hero), tough, deadly, plain, ignore, on, hero)
	assert_int(asked.size()).override_failure_message("asked %s:\n%s" % [asked, _said()]).is_greater(0)
	assert_int(asked[0][0]).override_failure_message("the card asks for %d:\n%s" % [asked[0][0], _said()]).is_equal(deadly + plain)
	assert_array(_wounds()).override_failure_message("wounds left %s:\n%s" % [_wounds(), _said()]).is_equal(left)
	assert_int(_t.count("Guard: not that model")).override_failure_message(_said()).is_equal(refused)
	assert_int(_t.count("Guard: the owner allocates %d wound" % (deadly + plain))).override_failure_message(_said()).is_equal(1)
	if seat == "O":
		var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(((f["p"] as Dictionary).get("ask", {}) as Dictionary).get(
			"choice", {}).get("id", "")).begins_with("wound_alloc:"))
		assert_array((sent[0]["p"]["ask"]["choice"]["ctx"] as Dictionary).get("deadly", [])).is_equal([3, 3])


## The marks on the table now, each [kind, number].
func _marks() -> Array:
	return _t.main.result_pips.get_children().filter(func(m: Node) -> bool: return m is MeshInstance3D).map(func(m: MeshInstance3D) -> Array:
		var look := m.material_override as ShaderMaterial
		return [look.get_shader_parameter("shape"), look.get_shader_parameter("count")])


## The other side of the wire: the player who is asked from another machine sees at each click what the Deadly wound does to the model.
@warning_ignore("unused_parameter")
func test_the_asked_player_places_deadly_wounds_on_their_own_machine(tough: int, deadly: Array, on: Array, marks: Array, test_parameters := [
		[3, [3, 3], [3, 5, 1], [[ResultPips.Kind.KILL, 1], [ResultPips.Kind.KILL, 1], [ResultPips.Kind.WOUND, 1]]],
		[6, [3, 0], [3, 3, 3], [[ResultPips.Kind.WOUND, 3], [ResultPips.Kind.WOUND, 1]]]]) -> void:   # the second one is ignored whole
	await _table("O")
	SoloHarness.instant(_t.main, false)
	_t.main.result_pips.force_for_tests = true
	_guard = _t.unit("gf", 1, "Guard", 6, tough, 0.0, 0.0)
	var options := range(6).map(func(i: int) -> String: return "slot:%d" % i)
	var ask := {"req": 7, "rs": "t", "unit": _guard.unit_id, "kind": "choice", "count": 0, "target": 0, "purpose": "the wounds", "ask": {
		"choice": {"id": "wound_alloc:x:%s:0" % _guard.unit_id, "options": options, "wounds": 3, "ctx": {"deadly": deadly}}}}
	SoloHarness.owner_request_roll(_t.main, JSON.parse_string(JSON.stringify(ask)), 2)
	await _t.runner.simulate_frames(3)
	await _answer(_guard, on)
	assert_array(_marks()).override_failure_message("the marks: %s" % [_marks()]).is_equal(marks)
	var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result")
	assert_array(sent.map(func(f: Dictionary) -> Array: return f["p"]["faces"])).override_failure_message("the answer: %s\n%s" % [sent, _said()]).is_equal(
		[[",".join(on.map(func(i: int) -> String: return "slot:%d" % i))]])
	assert_int(_t.count("Guard: not that model")).override_failure_message(_said()).is_equal(0)
