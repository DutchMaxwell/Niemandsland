extends GdUnitTestSuite
## Surprise Attack (GF / AoF 3.6.1 army books, large and skirmish games): the bearer's owner picks which enemy unit in reach
## the burst strikes, on the core's card, before a die is thrown. No answer leaves the unit with the most models, and the log
## says which of the two it was. One unit in reach is no question; the computer's own bearer is never asked.
## Real: the main scene, the card's Activate and End activation, the core's burst, the owner's card or the request to the
## guest. Constructed: the bearer between a two-model and a five-model unit, the dice after a question.

const PLAIN := "Surprise Attack: Lurker strikes unawares — "
const BOOKS := {"gf": "alien_hives", "gff": "human_inquisition", "aof": "goblins", "aofs": "halflings"}

var _t: SkirmishTable
var _asked: Array = []   # each question of the burst: "local" or "guest", the names on it, the burst lines logged before it


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	_asked = []


## The bearer with its foes: Small (two models) 3" to one side, Big (five models) 3" to the other side. An instant table asks
## nobody and a thrown die ignores the seed, so the table is thrown up to the question and instant after it (`_answered`).
func _table(seat: String, sys: String, side: int, foes: Array, dice := [6, 6, 1, 1], rating := 2) -> Dictionary:
	_t = await SkirmishTable.boot(self, seat)
	var units := {}
	units["Lurker"] = _t.unit(sys, side, "Lurker", 1, 3, 0.0, 0.0, {}, ["Surprise Attack(%d)" % rating])
	_t.unit(sys, side, "Second", 1, 3, 0.0, -20.0)   # the side is not done after the bearer
	for foe: String in foes:
		units[foe] = _t.unit(sys, 3 - side, foe, 2 if foe == "Small" else 5, 1, 4.3 if foe == "Small" else -4.3, 0.0)
		units[foe].unit_properties["defense"] = 6
	_t.unit(sys, 3 - side, "Far", 1, 3, 0.0, 20.0)
	for u: GameUnit in _t.main.opr_army_manager.game_units.values():
		u.unit_properties["faction_folder"] = BOOKS[sys]
	assert_bool(SkirmishTable.next_dice(_t.main, dice)).is_true()   # both dice hit, both saves fail
	SoloHarness.instant(_t.main, false)
	return units


func _burst_lines() -> Array:
	return _t.lines.filter(func(l: String) -> bool: return l.begins_with("Surprise Attack: Lurker"))


## The question of the burst is on the table: from here on the dice are the seeded ones.
func _answered(where: String, names: Array) -> void:
	_asked.append([where, names, _burst_lines().size()])
	SoloHarness.instant(_t.main)


## Run `go` to its end. `pick` = the unit the owner checks; "" closes the card.
func _play(go: Callable, units: Dictionary, pick: String) -> void:
	var done := [false]
	(func() -> void:
		await go.call()
		done[0] = true).call()
	var seen: Array = []
	var until := Time.get_ticks_msec() + 25000
	while not done[0] and Time.get_ticks_msec() < until:
		var wounded := SoloHarness.wound_prompt_unit(_t.main)
		if wounded != null:
			SoloHarness.wound_pick(_t.main, wounded, -1)
		for f in _t.net.wire if _t.net != null else []:
			if str(f["t"]) == "request_roll" and not seen.has(int(f["p"]["req"])):
				seen.append(int(f["p"]["req"]))
				_t.answer_owner(int(f["p"]["req"]), _guest_says(f["p"], units, pick))
		for card: PromptCard in _t.main.find_children("*", "PromptCard", false, false):
			if card.is_queued_for_deletion() or not card._outcome.is_empty():
				continue
			if card.title != "Surprise Attack":
				card.resolve(true)
				continue
			var boxes := card.rows.find_children("*", "CheckBox", true, false)
			_answered("local", boxes.map(func(b: CheckBox) -> String: return b.text))
			for box: CheckBox in boxes:
				box.button_pressed = box.text == pick
			card.resolve(not pick.is_empty())
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("no end: %s" % _said()).is_true()


func _guest_says(p: Dictionary, units: Dictionary, pick: String) -> Array:
	if str(p["kind"]) != "choice":
		var rolls := 6 if str(p["kind"]) == "attack" else 1
		return range(int(p["count"])).map(func(_i: int) -> int: return rolls)
	var choice: Dictionary = p["ask"]["choice"]
	if not str(choice["id"]).ends_with(":Surprise Attack"):
		return [""]
	var names := (choice["options"] as Array).slice(1).map(func(k: String) -> String:
		return (_t.main.opr_army_manager.game_units[k] as GameUnit).get_name())
	_answered("guest", names)
	assert_str(str(p["purpose"])).is_equal("Surprise Attack target")
	assert_str(str(choice["ctx"].get("text", ""))).is_equal("{unit}'s Surprise Attack: check 1 enemy unit.")
	return [(units[pick] as GameUnit).unit_id if not pick.is_empty() else ""]


func _said() -> String:
	return "asked %s\n%s" % [_asked, "\n".join(_t.lines)]


## The burst struck `whom` alone, both models lost, and the log ends with `how`.
func _struck(units: Dictionary, whom: String, how: String) -> void:
	assert_array(_burst_lines()).override_failure_message(_said()).is_equal([PLAIN + "2 of 2 dice hit (AP(1))" + how])
	for foe in ["Small", "Big"]:
		if units.has(foe):
			var full := 2 if foe == "Small" else 5
			assert_int((units[foe] as GameUnit).get_alive_count()).override_failure_message("%s: %s" % [foe, _said()]) \
				.is_equal(full - 2 if foe == whom else full)
	assert_bool(bool(units["Lurker"].unit_properties.get("surprise_attack_used", false))).is_true()


## The first activation, ended without an attack, at each human seat: the owner's smaller unit is struck, a closed card leaves
## the larger one.
@warning_ignore("unused_parameter")
func test_the_owner_picks_who_is_struck(seat: String, sys: String, pick: String, test_parameters := [
		["H", "gff", "Small"], ["S", "gff", "Small"], ["O", "gff", "Small"], ["H", "aofs", "Small"], ["S", "gf", "Small"], ["H", "aof", "Small"],
		["H", "gff", ""], ["S", "aofs", ""]]) -> void:
	var units := await _table(seat, sys, 1, ["Small", "Big"])
	assert_bool(await _t.start(units["Lurker"])).override_failure_message(_said()).is_true()
	if seat == "S":
		RoundHarness.hold_ai_reply_from(_t.main, _t.main.radial_menu_controller.activation_committed)
	await _play(func() -> void: await _t.end(units["Lurker"]), units, pick)
	assert_array(_asked).override_failure_message(_said()).is_equal([["local", ["Small", "Big"], 0]])
	if pick == "Small":
		_struck(units, "Small", " on Small (picked by the owner)")
	else:
		_struck(units, "Big", " on Big (automatic)")


## The burst the table asks the core for outside an activation puts the same question; a guest's bearer asks the guest.
@warning_ignore("unused_parameter")
func test_the_burst_outside_an_activation_asks_the_same(seat: String, pick: String, asked: String, test_parameters := [
		["H", "Small", "local"], ["H", "", "local"], ["O", "Small", "guest"], ["O", "", "guest"]]) -> void:
	var guest := seat == "O"   # throws the burst's dice itself, only the saves fall on this table
	var units := await _table(seat, "gff", 2 if guest else 1, ["Small", "Big"], [1, 1] if guest else [6, 6, 1, 1])
	if guest:
		_t.seat_guest(10.0)
	await _play(func() -> void: await CoreActivation.run_surprise(_t.main, units["Lurker"]), units, pick)
	assert_array(_asked).override_failure_message(_said()).is_equal([[asked, ["Small", "Big"], 0]])
	if pick == "Small":
		_struck(units, "Small", " on Small (picked by the owner)")
	else:
		_struck(units, "Big", " on Big (automatic)")


## No question: one unit in reach, and the computer's bearer, whose pick stays the unit with the most models. No question makes
## the table instant here, so the dice are thrown: twelve of them, and only the unit that saves is looked at.
@warning_ignore("unused_parameter")
func test_no_choice_is_no_question(seat: String, side: int, foes: Array, whom: String, test_parameters := [
		["H", 1, ["Small"], "Small"], ["S", 2, ["Small", "Big"], "Big"]]) -> void:
	var units := await _table(seat, "gff", side, foes, [], 12)
	await _play(func() -> void: await CoreActivation.run_surprise(_t.main, units["Lurker"]), units, "Small")
	assert_array(_asked).override_failure_message(_said()).is_empty()
	var burst := _burst_lines()
	assert_int(burst.size()).override_failure_message(_said()).is_equal(1)
	assert_bool(burst.size() == 1 and str(burst[0]).begins_with(PLAIN) and str(burst[0]).ends_with("of 12 dice hit (AP(1))")) \
		.override_failure_message(_said()).is_true()
	assert_int(_t.count("%s saves on" % whom)).override_failure_message(_said()).is_equal(1)
	if whom == "Big":
		assert_int(_t.count("Small saves on")).override_failure_message(_said()).is_equal(0)
		assert_int((units["Small"] as GameUnit).get_alive_count()).override_failure_message(_said()).is_equal(2)
