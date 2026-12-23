extends GdUnitTestSuite
## Spell Accumulator (GF / GFF / AoF / AoFS army books 3.6.1): "Casters from other friendly units within 12\" may spend this
## model's accumulator tokens as if they were their own spell tokens." A player's cast takes them for the price of the spell: own
## tokens first, then the nearest accumulator, no second question, one battle-log line with both payers.
## Real: the main scene, the spell picker, the question before an attack, the table's cast, the core's resolution.
## RED before: the picker showed the spell disabled, and the cast said "not enough tokens".

const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BOOKS := {"gf": ["human_inquisition", "Searing Burst"], "gff": ["human_inquisition", "Searing Burst"],
	"aof": ["high_elves", "Magic Arrows"], "aofs": ["high_elves", "Magic Arrows"]}   # a spell of price 3 at an enemy

var _t: SkirmishTable
var _seer: GameUnit
var _throne: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A caster of player 1 with `own` tokens at x 0, a Spell Accumulator with `held` `gap` inches beside it, an enemy at x 8. `seat`:
## "H" one table, "S" against the computer, "O" the host, "G" the guest of an online room.
func _table(sys: String, seat: String, own: int, held: int, gap := 6.0) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	_foe = _t.unit(sys, 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	_seer = _t.unit(sys, 1, "Seer", 1, 3, 0.0, 0.0, BLADE, ["Caster(3)"])
	_throne = _t.unit(sys, 1, "Throne", 1, 3, -gap, 0.0, {}, ["Spell Accumulator(3)"])
	_seer.unit_properties["faction_folder"] = BOOKS[sys][0]
	_seer.casts_current = own
	_throne.casts_current = held


## The spell picker's open card, null when there is none.
func _picker() -> SpellPickerDialog:
	for n in _t.main.get_children():
		if n is SpellPickerDialog and not n.is_queued_for_deletion():
			return n
	return null


## The picker's spell buttons: label -> enabled. Cancels the picker.
func _offered() -> Dictionary:
	var out := {}
	_t.main.solo_begin_cast(_seer)
	await _t.main.get_tree().process_frame
	await _t.main.get_tree().process_frame
	var p := _picker()
	assert_object(p).is_not_null()
	if p == null:
		return out
	for b: Button in p.find_children("*", "Button", true, false):
		out[b.text] = not b.disabled
	(p.find_children("*", "PromptCard", true, false)[0] as PromptCard).resolve({})
	await _t.main.get_tree().process_frame
	return out


## The boost card opens when a payer has tokens left: `boost` answers it.
func _cast(boost := 0, unit: GameUnit = _seer, spell_name := "") -> void:
	var done := [false]
	var run := func() -> void:
		var sys := str(_seer.unit_properties["game_system"])
		var spell: Dictionary = SpellsRegistry.entry_for(sys, BOOKS[sys][0], BOOKS[sys][1]).duplicate(true)
		if not spell_name.is_empty():
			spell["name"] = spell_name
		await SoloHarness.cast(_t.main, unit, spell, [_foe], _seer)
		done[0] = true
	run.call()
	var asked := 0
	while not done[0]:
		for n in _t.main.get_children():
			if n is InterferenceDialog and not n.is_queued_for_deletion():
				for c in n.get_children():
					if c is PromptCard and asked < 3:
						asked += 1
						(c as PromptCard).resolve(boost)
		await _t.main.get_tree().process_frame


@warning_ignore("unused_parameter")
func test_the_price_is_paid_from_both(sys: String, seat: String, test_parameters := [["gf", "H"], ["gf", "S"], ["gf", "O"],
		["gf", "G"], ["gff", "H"], ["aof", "H"], ["aof", "S"], ["aofs", "H"]]) -> void:
	await _table(sys, seat, 1, 3)
	assert_bool(await _t.start(_seer)).is_true()
	await _cast()
	var log := "\n".join(_t.lines)
	assert_int(_seer.casts_current).override_failure_message(log).is_equal(0)
	assert_int(_throne.casts_current).override_failure_message(log).is_equal(1)
	assert_int(_t.count("Spell Accumulator: Seer pays %s with 1 own token(s) and 2 from Throne" % BOOKS[sys][1])) \
		.override_failure_message(log).is_equal(1)
	assert_int(_t.count("Seer: not enough tokens")).is_equal(0)


func _cast_and_expect(own_left: int, throne_left: int, line := "") -> void:
	assert_bool(await _t.start(_seer)).is_true()
	await _cast()
	var log := "\n".join(_t.lines)
	assert_int(_seer.casts_current).override_failure_message(log).is_equal(own_left)
	assert_int(_throne.casts_current).override_failure_message(log).is_equal(throne_left)
	assert_int(_t.count("Spell Accumulator: Seer pays")).override_failure_message(log).is_equal(0 if line.is_empty() else 1)
	if not line.is_empty():
		assert_str(log).contains(line)


func test_enough_own_tokens_leave_the_accumulator_alone() -> void:
	await _table("gf", "H", 3, 3)
	await _cast_and_expect(0, 3)


func test_the_nearest_accumulator_pays_first() -> void:
	await _table("aof", "H", 0, 3, 9.0)
	var near := _t.unit("aof", 1, "Idol", 1, 3, 0.0, -5.0, {}, ["Spell Accumulator(2)"])
	near.casts_current = 2
	await _cast_and_expect(0, 2, "Seer pays Magic Arrows with 0 own token(s) and 2 from Idol, 1 from Throne")
	assert_int(near.casts_current).is_equal(0)


## No payer: the cast is refused before anything begins, nothing is spent.
@warning_ignore("unused_parameter")
func test_who_does_not_pay(what: String, test_parameters := [["shaken"], ["far"], ["too few"], ["enemy"]]) -> void:
	await _table("gf", "H", 1, 1 if what == "too few" else 3, 15.0 if what == "far" else 6.0)
	_throne.is_shaken = what == "shaken"
	if what == "enemy":
		_throne.unit_properties["player_id"] = 2
	var held := _throne.casts_current
	await _cast_and_expect(1, held)
	assert_int(_t.count("Seer: not enough tokens for Searing Burst")).is_equal(1)
	var offered := await _offered()
	assert_bool(offered.get("Searing Burst  (3 tokens)", true)).override_failure_message(str(offered)).is_false()


## The picker offers what both can pay and names the lender on the spell's line.
func test_the_picker_offers_the_spell_and_names_the_lender() -> void:
	await _table("gf", "H", 1, 3)
	assert_bool(await _t.start(_seer)).is_true()
	var offered := await _offered()
	assert_bool(offered.get("Searing Burst  (3 tokens, 2 from Throne)", false)).override_failure_message(str(offered)).is_true()
	assert_bool(offered.get("Expel Threat  (1 token)", false)).override_failure_message(str(offered)).is_true()


## A token of the accumulator that is left after the price still boosts; no count goes below zero.
func test_the_rest_of_the_accumulator_boosts() -> void:
	await _table("gf", "H", 1, 3)
	assert_bool(await _t.start(_seer)).is_true()
	await _cast(1)
	var log := "\n".join(_t.lines)
	assert_int(_seer.casts_current).override_failure_message(log).is_equal(0)
	assert_int(_throne.casts_current).override_failure_message(log).is_equal(0)
	assert_int(_t.count("Spell Accumulator: Throne lends 1 token(s) to Seer")).override_failure_message(log).is_equal(1)


## The foe answers a cast with the tokens of its accumulator: the battle log names it, once, on the foe's side.
func test_a_foes_accumulator_is_named_when_it_interferes() -> void:
	await _table("gf", "H", 3, 0)
	_t.unit("gf", 2, "Shaman", 1, 3, 9.0, 3.0, {}, ["Caster(1)"]).casts_current = 0
	var idol := _t.unit("gf", 2, "Idol", 1, 3, 11.0, 3.0, {}, ["Spell Accumulator(2)"])
	idol.casts_current = 2
	assert_bool(await _t.start(_seer)).is_true()
	await _cast(2)
	var log := "\n".join(_t.lines)
	assert_int(idol.casts_current).override_failure_message(log).is_equal(0)
	assert_int(_t.count("Spell Accumulator: Idol lends 2 token(s) against Seer's Searing Burst")).override_failure_message(log).is_equal(1)


## A caster that is a joined Hero spends the tokens of another unit, never those of its own.
func test_a_joined_caster_spends_another_units_tokens() -> void:
	await _table("aof", "H", 1, 3)
	var host := _t.unit("aof", 1, "Guard", 2, 1, 0.0, 1.5, BLADE, ["Spell Accumulator(3)"])
	host.casts_current = 3
	EquipmentDistributor.attach_hero_to_unit(_seer, host)
	assert_bool(await _t.start(host)).is_true()
	await _cast(0, host)
	var log := "\n".join(_t.lines)
	assert_int(host.casts_current).override_failure_message(log).is_equal(3)
	assert_int(_throne.casts_current).override_failure_message(log).is_equal(1)


## The question before an attack counts what the Throne pays: a caster without a token of its own is asked. Without a payer it is not.
@warning_ignore("unused_parameter")
func test_the_question_before_an_attack(held: int, asked: bool, test_parameters := [[3, true], [0, false]]) -> void:
	await _table("gf", "H", 0, held)
	assert_bool(await _t.start(_seer)).is_true()
	_t.main.solo_begin_targeting(_seer, true)
	await _t.main.get_tree().process_frame
	await _t.main.get_tree().process_frame
	var seen := _t.main.find_children("*", "PromptCard", true, false).any(func(c: Node) -> bool: return (c as PromptCard).title == "Cast window")
	assert_bool(seen).is_equal(asked)


## A cast that the core refuses before any die gives every payer its tokens back.
func test_a_refused_cast_gives_the_accumulator_its_tokens_back() -> void:
	await _table("gf", "H", 1, 3)
	assert_bool(await _t.start(_seer)).is_true()
	await _cast(0, _seer, "Unknown Burst")
	var log := "\n".join(_t.lines)
	assert_int(_seer.casts_current).override_failure_message(log).is_equal(1)
	assert_int(_throne.casts_current).override_failure_message(log).is_equal(3)
	assert_str(log).contains("Seer cannot cast Unknown Burst")
