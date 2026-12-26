extends GdUnitTestSuite
## A weapon group that ends up without a shot is no attack (GF Core Rules v3.6.1 p. 1, Shooting; GFF p. 8, Multiple Weapon Types).
## The player aims the Rifle at Near and the once-per-game extra shot at Far, presses Fire! and then keeps that shot for later: nobody
## is asked for the tokens on Far, and the tokens and the once-only effect that lie on it stay. RED: the core took the tokens first.
## Real: the main scene, the click on the second target, Fire!, the buttons on the cards, NmlCore and what it lands, the owner's request
## online. Constructed: the units, their tokens and the effect.

const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const HEX := {"spell": "Hex", "hit_mod": 1, "beneficiary": "attackers", "duration": "once", "scope": "shooting"}
const SHOT := "Takedown Shot"

var _t: SkirmishTable
var _att: GameUnit
var _near: GameUnit
var _far: GameUnit
var _asked: Array


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _setup(sys: String, seat: String, pool: String, weapon := RIFLE, rules := [SHOT]) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	_att = _t.unit(sys, 1, "Agent", 1, 3, 0.0, 0.0, weapon, rules)
	_att.unit_properties["faction_folder"] = "human_inquisition"
	_near = _t.unit(sys, 2, "Near", 5, 1, 12.0, -8.0)
	_far = _t.unit(sys, 2, "Far", 5, 1, 12.0, 4.0)
	for u: GameUnit in [_near, _far]:
		u.unit_properties[pool] = 2
		_lay(u, HEX)
	SoloHarness.instant(_t.main, false)   # a batch asks nothing


## The effect `rec` lies on `u`, on the table and in the lasting list that the core reads.
func _lay(u: GameUnit, rec: Dictionary) -> void:
	SoloHarness.set_spell_mods(_t.main, u, [rec.duplicate()])
	u.unit_properties["spell_records"] = [rec.duplicate()]


func _log() -> String:
	return "asked %s\n%s" % [_asked, "\n".join(_t.lines)]


## [the tokens of `pool`, the once-only effects] that lie on `u`.
func _lies_on(u: GameUnit, pool: String) -> Array:
	return [int(u.unit_properties.get(pool, 0)), SoloHarness.spell_mods_of(_t.main, u).size()]


func _push(card: PromptCard, text: String) -> void:
	for b in card.find_children("*", "Button", true, false):
		if (b as Button).text == text and (b as Button).is_visible_in_tree():
			(b as Button).pressed.emit()
			return
	assert_bool(false).override_failure_message("the card '%s' has no button '%s'" % [card.title, text]).is_true()


## Runs `shot` to its end. The extra shot's card gets `answer`; a token card is noted and one token is taken; a model pick is clicked.
func _answer(shot: Callable, answer: String) -> void:
	_asked = []
	var done := [false]
	var go := func() -> void:
		await shot.call()
		done[0] = true
	go.call()
	var seen := {}
	var until := Time.get_ticks_msec() + 60000
	while not done[0] and Time.get_ticks_msec() < until:
		for card: PromptCard in _t.main.find_children("*", "PromptCard", true, false):
			if seen.has(card.get_instance_id()) or card.is_queued_for_deletion():
				continue
			if card.title.ends_with(SHOT):
				seen[card.get_instance_id()] = true
				_asked.append(SHOT)
				_push(card, answer)
			elif card.title == "Spotted target!":
				seen[card.get_instance_id()] = true
				var said := " ".join(card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))
				_asked.append("tokens on Far" if "attacks Far." in said else "tokens on Near")
				card.resolve(1)
		if SoloHarness.model_pick_open(_t.main):
			SoloHarness.click_model_pick(_t.main, _far, 0)
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message(_log()).is_true()


func _split(answer: String) -> void:
	assert_bool(await _t.start(_att)).is_true()
	await SoloHarness.choose_split(_t.main, _att, _near, [SHOT], ["Rifle"])
	await _t.prepare_pick(_far)
	assert_bool(await SoloHarness.click_target(_t.main, _far)).override_failure_message(_log()).is_true()
	await _answer(func() -> void: await SoloHarness.confirm_split(_t.main), answer)


@warning_ignore("unused_parameter")
func test_the_target_of_a_kept_shot_keeps_what_lies_on_it(sys: String, seat: String, pool: String, test_parameters := [
		["gf", "H", "spot_markers"], ["gff", "S", "piercing_spot_markers"], ["gf", "O", "tag_markers"],
		["gff", "G", "piercing_tag_markers"]]) -> void:
	await _setup(sys, seat, pool)
	await _split("Keep for later")
	assert_array(_asked).override_failure_message(_log()).contains_exactly_in_any_order([SHOT, "tokens on Near"])
	assert_int(_t.count("Agent keeps " + SHOT)).override_failure_message(_log()).is_equal(1)
	assert_array(_lies_on(_far, pool)).override_failure_message(_log()).is_equal([2, 1])
	assert_array(_lies_on(_near, pool)).override_failure_message(_log()).is_equal([1, 0])
	assert_bool(_att.is_activated).is_true()


@warning_ignore("unused_parameter")
func test_the_shot_that_is_used_asks_for_the_tokens_of_its_target(sys: String, seat: String, test_parameters := [["gff", "H"], ["gf", "O"]]) -> void:
	await _setup(sys, seat, "spot_markers")
	await _split("Use now")
	assert_array(_asked).override_failure_message(_log()).contains_exactly_in_any_order([SHOT, "tokens on Near", "tokens on Far"])
	assert_array(_lies_on(_far, "spot_markers")).override_failure_message(_log()).is_equal([1, 0])


## The extra shot is all the unit has left to fire: its Rifle is Limited and used up. AoF has no such extra shot.
@warning_ignore("unused_parameter")
func test_one_target_and_nothing_to_fire(sys: String, seat: String, rules: Array, test_parameters := [
		["gf", "S", [SHOT]], ["gff", "H", [SHOT]], ["aof", "S", []]]) -> void:
	await _setup(sys, seat, "spot_markers", RIFLE.merged({"rules": ["Limited"]}, true), rules)
	_t.main.solo_controller.mark_limited_used(_att, {"name": "Rifle"})
	_lay(_att, HEX.merged({"spell": "Blessing", "beneficiary": ""}, true))
	assert_bool(await _t.start(_att)).is_true()
	await _answer(func() -> void: await _t.aim(_att, _far), "Keep for later")
	assert_array(_asked).override_failure_message(_log()).is_equal(rules)
	assert_array(_lies_on(_far, "spot_markers")).override_failure_message(_log()).is_equal([2, 1])
	assert_int(SoloHarness.spell_mods_of(_t.main, _att).size()).override_failure_message(_log()).is_equal(1)
