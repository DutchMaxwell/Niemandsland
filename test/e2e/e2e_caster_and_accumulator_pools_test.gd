extends GdUnitTestSuite
## A model with Caster(X) AND Spell Accumulator(X) holds two pools (GF / GFF / AoF / AoFS army books 3.6.1): each rule brings its
## own tokens each round. Its spell tokens are its own, its accumulator tokens are for friendly casters of other units near it.
## Real: the main scene, the spell picker, the table's cast, the core's resolution, the foe's answer, the save.
## RED before: one count for both, so the accumulator's X was lost.
## GF / AoF: two models of a unit may buy one of the rules each; from 199 each pool ends with its own model.

const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BOOKS := {"gf": ["human_inquisition", "Searing Burst"], "gff": ["human_inquisition", "Searing Burst"],
	"aof": ["high_elves", "Magic Arrows"], "aofs": ["high_elves", "Magic Arrows"]}   # a spell of price 3 at an enemy

const CASTER := "Odd Relic"   # made-up items
const LENDER := "Odd Vessel"

var _t: SkirmishTable
var _seer: GameUnit
var _idol: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		if is_instance_valid(_t.main):
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null


## A caster of player 1 with `own` tokens at x 0, the model with both rules 6" beside it, an enemy at x 8. `seat`: "H" one
## table, "S" against the computer, "O" the host, "G" the guest of an online room. `side`: the player of the model with both.
func _table(sys: String, seat: String, own: int, side := 1) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	_foe = _t.unit(sys, 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
	_foe.is_activated = seat == "S"   # no turn left for the computer: a case that ends inside its charge leaves the charge open for the next suite
	_seer = _t.unit(sys, 1, "Seer", 1, 3, 0.0, 0.0, BLADE, ["Caster(3)"])
	_idol = _t.unit(sys, side, "Idol", 1, 3, -6.0, 0.0, {}, ["Caster(3)", "Spell Accumulator(1)"])
	for u: GameUnit in [_seer, _idol]:
		u.unit_properties["faction_folder"] = BOOKS[sys][0]
		u.initialize_caster_points()
	_seer.casts_current = own


func _pools() -> Array:
	return [_idol.casts_current, _idol.pool.casts_current if _idol.pool != null else -1]


## `caster` casts its spell at the enemy; the questions for a boost and for the foe's interference are answered with `answer`,
## after `meanwhile` has happened.
func _cast(answer := 0, caster: GameUnit = _seer, meanwhile := func() -> void: pass) -> void:
	var done := [false]
	var run := func() -> void:
		var book: Array = BOOKS[str(caster.unit_properties["game_system"])]
		await SoloHarness.cast(_t.main, caster, SpellsRegistry.entry_for(str(caster.unit_properties["game_system"]), book[0], book[1]), [_foe], caster)
		done[0] = true
	run.call()
	var asked := 0
	while not done[0]:
		for n in _t.main.get_children():
			if n is InterferenceDialog and not n.is_queued_for_deletion():
				for c in n.get_children():
					if c is PromptCard and asked < 3:
						asked += 1
						meanwhile.call()
						(c as PromptCard).resolve(answer)
		await _t.main.get_tree().process_frame


## The spell picker's buttons for `caster`: label -> enabled. Cancels the picker.
func _offered(caster: GameUnit) -> Dictionary:
	var out := {}
	_t.main.solo_begin_cast(caster)
	for i in 2:
		await _t.main.get_tree().process_frame
	for n in _t.main.get_children():
		if n is SpellPickerDialog and not n.is_queued_for_deletion():
			for b: Button in n.find_children("*", "Button", true, false):
				out[b.text] = not b.disabled
			(n.find_children("*", "PromptCard", true, false)[0] as PromptCard).resolve({})
	await _t.main.get_tree().process_frame
	return out


## Both counts start with their own X, the next round adds to each, and the table shows both.
@warning_ignore("unused_parameter")
func test_two_pools_start_and_refill(sys: String, test_parameters := [["gf"], ["gff"], ["aof"], ["aofs"]]) -> void:
	await _table(sys, "H", 3)
	assert_array(_pools()).is_equal([3, 1])
	assert_str(str(UnitDock.retired_card_lines(_idol)["casts"])).is_equal("Casts 3/6 +1 to lend")
	assert_str(str(UnitDock.retired_card_lines(_seer)["casts"])).is_equal("Casts 3/6")
	_idol.add_round_caster_points()
	assert_array(_pools()).is_equal([6, 2])
	_idol.reset_caster_points()
	assert_array(_pools()).is_equal([3, 1])


## The other caster pays its price with its own tokens and the accumulator token; the lender's own tokens stay.
@warning_ignore("unused_parameter")
func test_another_caster_takes_the_accumulator_token(sys: String, seat: String, test_parameters := [["gf", "H"], ["gf", "S"],
		["gf", "O"], ["gf", "G"], ["gff", "H"], ["aof", "H"], ["aofs", "H"]]) -> void:
	await _table(sys, seat, 2)
	assert_bool(await _t.start(_seer)).is_true()
	await _cast()
	var log := "\n".join(_t.lines)
	assert_int(_seer.casts_current).override_failure_message(log).is_equal(0)
	assert_array(_pools()).override_failure_message(log).is_equal([3, 0])
	assert_int(_t.count("Spell Accumulator: Seer pays %s with 2 own token(s) and 1 from Idol" % BOOKS[sys][1])).override_failure_message(log).is_equal(1)
	if seat in ["O", "G"]:
		var sent: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_unit_casts")
		assert_bool(sent.any(func(f: Dictionary) -> bool: return f.p.a == [_idol.unit_id + "+", 0])).override_failure_message(str(sent)).is_true()
		_t.net.sync_unit_casts(_idol.unit_id + "+", 1)
		assert_array(_pools()).is_equal([3, 1])
	await _t.end(_seer)
	assert_int((_pools()[0])).is_equal(3)


## The Idol is a unit of three: the first model has Caster(1) from its item, the second Spell Accumulator(1). `fallen`: whose model fell.
func _two_models(sys: String, seat: String, own: int, fallen: String) -> void:
	await _table(sys, seat, own)
	_t.need_epoch(199)
	_t.main.opr_army_manager.game_units.erase(_idol.unit_id)
	for m: ModelInstance in _idol.models:
		m.node.free()
	_idol = _t.unit(sys, 1, "Idols", 3, 1, -6.0, 0.0, BLADE.merged({"count": 3}, true))
	var rules: Array[String] = ["Caster(1)", "Spell Accumulator(1)"]
	_idol.unit_properties.merge({"faction_folder": BOOKS[sys][0], "special_rules": rules,
		"item_grants": {CASTER: ["Caster(1)"], LENDER: ["Spell Accumulator(1)"]}}, true)
	for i in 2:
		(_idol.models[i] as ModelInstance).properties["equipment"] = [[CASTER, LENDER][i]]
	_idol.initialize_caster_points()
	assert_array(_pools()).is_equal([1, 1])
	if not fallen.is_empty():
		_stand(fallen, false)


func _stand(item: String, stands: bool) -> void:
	var m := _idol.models[[CASTER, LENDER].find(item)] as ModelInstance
	m.is_alive = stands
	m.wounds_current = m.wounds_max if stands else 0


## The caster model fell: another caster still borrows the accumulator token, and the token the fallen one left stays where it is.
@warning_ignore("unused_parameter")
func test_another_caster_borrows_after_the_caster_model_fell(sys: String, seat: String, test_parameters := [["gf", "H"], ["gf", "S"],
		["gf", "O"], ["gf", "G"], ["aof", "H"]]) -> void:
	await _two_models(sys, seat, 2, CASTER)
	assert_bool(await _t.start(_seer)).is_true()
	await _cast()
	var log := "\n".join(_t.lines)
	assert_int(_seer.casts_current).override_failure_message(log).is_equal(0)
	assert_array(_pools()).override_failure_message(log).is_equal([1, 0])
	assert_int(_t.count("Spell Accumulator: Seer pays %s with 2 own token(s) and 1 from Idols" % BOOKS[sys][1])).override_failure_message(log).is_equal(1)
	await _t.end(_seer)
	assert_array(_pools()).override_failure_message(log).is_equal([1, 0])


## What the fallen caster left pays no price and no boost; without the model that lends, the token of its pool does not either.
func test_the_tokens_of_a_fallen_model_pay_no_price(fallen: String, pools: Array, test_parameters := [[CASTER, [3, 0]], [LENDER, [0, 3]]]) -> void:
	await _two_models("gf", "H", 2, fallen)
	_idol.casts_current = pools[0]
	_idol.pool.casts_current = pools[1]
	assert_bool(await _t.start(_seer)).is_true()
	assert_bool((await _offered(_seer)).get("Searing Burst  (3 tokens)", true)).is_false()


func test_the_tokens_of_a_fallen_model_pay_no_boost(fallen: String, pools: Array, test_parameters := [[CASTER, [3, 0]], [LENDER, [0, 3]]]) -> void:
	await _two_models("gf", "H", 3, fallen)
	_idol.casts_current = pools[0]
	_idol.pool.casts_current = pools[1]
	assert_bool(await _t.start(_seer)).is_true()
	await _cast(2)
	assert_int(_seer.casts_current).override_failure_message("the spell was cast: " + "\n".join(_t.lines)).is_equal(0)
	assert_array(_pools()).override_failure_message("\n".join(_t.lines)).is_equal(pools)


## The accumulator tokens still pay a player's boost after the caster model fell; the tokens it left stay.
func test_a_boost_takes_the_accumulator_tokens_after_the_caster_model_fell() -> void:
	await _two_models("gf", "H", 3, CASTER)
	_idol.casts_current = 3
	_idol.pool.casts_current = 2
	assert_bool(await _t.start(_seer)).is_true()
	await _cast(2)
	assert_array(_pools()).override_failure_message("\n".join(_t.lines)).is_equal([3, 0])
	assert_int(_seer.casts_current).is_equal(0)


## The round start adds to the pool whose model stands; a model that stands up again gets its pool back. The card names a pool to lend
## only while it can be lent.
func test_the_round_start_after_a_loss(fallen: String, other: String, one: Array, back: Array, card: String, test_parameters := [
		[CASTER, LENDER, [1, 2], [2, 2], ""], [LENDER, CASTER, [2, 1], [2, 2], "Casts 2/6"]]) -> void:
	await _two_models("gf", "H", 3, fallen)
	_idol.add_round_caster_points()
	assert_array(_pools()).is_equal(one)
	assert_str(str(UnitDock.retired_card_lines(_idol).get("casts", ""))).is_equal(card)
	_stand(other, false)
	_idol.add_round_caster_points()
	assert_array(_pools()).is_equal(one)
	_stand(fallen, true)
	_idol.add_round_caster_points()
	assert_array(_pools()).is_equal(back)


## A game saved between the two losses has both pools again, each with its own count.
func test_a_game_saved_after_the_caster_model_fell() -> void:
	await _two_models("gf", "H", 3, CASTER)
	_idol.casts_current = 2
	_idol = GameUnit.from_dict(JSON.parse_string(JSON.stringify(_idol.to_dict())))
	assert_array(_pools()).is_equal([2, 1])
	_idol.add_round_caster_points()
	assert_array(_pools()).is_equal([2, 2])


## One own token too few and the lender's own three do not help: the spell is offered disabled.
func test_the_lenders_own_tokens_pay_no_price() -> void:
	await _table("gf", "H", 1)
	assert_bool(await _t.start(_seer)).is_true()
	assert_bool((await _offered(_seer)).get("Searing Burst  (3 tokens)", true)).is_false()


## Its own cast never takes its accumulator token.
func test_its_own_cast_leaves_the_accumulator_token() -> void:
	await _table("gf", "H", 3)
	_idol.casts_current = 2
	assert_bool(await _t.start(_idol)).is_true()
	assert_bool((await _offered(_idol)).get("Searing Burst  (3 tokens)", true)).is_false()


func test_a_shaken_one_lends_nothing() -> void:
	await _table("gf", "H", 2)
	_idol.is_shaken = true
	assert_bool(await _t.start(_seer)).is_true()
	assert_bool((await _offered(_seer)).get("Searing Burst  (3 tokens)", true)).is_false()


## A boost of 2 takes the accumulator token first, then one of the lender's own (within 18").
func test_a_boost_takes_the_accumulator_token_first() -> void:
	await _table("gf", "H", 3)
	assert_bool(await _t.start(_seer)).is_true()
	await _cast(2)
	assert_array(_pools()).override_failure_message("\n".join(_t.lines)).is_equal([2, 0])


## The foe answers with 2 tokens. The accumulator tokens are for other units' casters: without another caster of the foe the model
## with both rules pays with its own tokens only; beside another caster (without tokens) it pays from both pools.
func test_an_answered_interference(other: bool, left: Array, test_parameters := [[false, [1, 1]], [true, [2, 0]]]) -> void:
	await _table("gf", "H", 3, 2)
	if other:
		_t.unit("gf", 2, "Shaman", 1, 3, -9.0, 2.0, {}, ["Caster(1)"]).casts_current = 0
	assert_bool(await _t.start(_seer)).is_true()
	await _cast(2)
	assert_array(_pools()).override_failure_message("\n".join(_t.lines)).is_equal(left)
	await _t.end(_seer)
	assert_array(_pools()).override_failure_message("\n".join(_t.lines)).is_equal(left)


## The answer itself takes the tokens from the pool each key names, before the core's end arrives.
func test_the_answer_spends_the_pool_its_key_names() -> void:
	await _table("gf", "H", 3, 2)
	var payers := [[_idol.unit_id + "+", 1], [_idol.unit_id, 3]]
	CoreActivation._land_interference(_t.main, {}, payers, 2)
	assert_array(_pools()).is_equal([2, 0])


## The rules core's end count of the second pool lands on it, and only there.
func test_the_cores_end_count_lands_on_the_second_pool() -> void:
	await _table("gf", "H", 3)
	CoreActivation.land_delta(_t.main, [{"unit": _idol.unit_id, "unknown": false, "alive": 1, "shaken": false, "moved": false,
		"removed": [], "fatigued": false, "casts": 3, "lends": 0, "stamps": {}, "pools": {}}], [], {"cx": {"human": true}})
	assert_array(_pools()).is_equal([3, 0])


func test_the_save_keeps_both_and_an_older_save_gets_its_pool() -> void:
	await _table("gf", "H", 3)
	_idol.casts_current = 2
	_idol.pool.casts_current = 0
	var data: Dictionary = JSON.parse_string(JSON.stringify(_idol.to_dict()))
	var loaded := GameUnit.from_dict(data)
	assert_array([loaded.casts_current, loaded.pool.casts_current, loaded.pool.unit_id]).is_equal([2, 0, _idol.unit_id + "+"])
	data.erase("lends")
	assert_int(GameUnit.from_dict(data).pool.casts_current).is_equal(1)
	assert_object(GameUnit.from_dict(JSON.parse_string(JSON.stringify(_seer.to_dict()))).pool).is_null()


## Another player holds the model with both rules in the hand. Whether its tokens are asked for is measured from where it rests, not
## from where it is shown meanwhile: for a boost of its own side (`side` 1) and for an interference.
func test_a_held_model_is_asked_for_tokens_where_it_rests(side: int, rests: float, shown: float, asked: bool, test_parameters := [
		[1, -30.0, -8.0, false], [1, -8.0, -30.0, true], [2, -30.0, -8.0, false], [2, -8.0, -30.0, true]]) -> void:
	await _table("gf", "O", 3, side)
	_t.seat_guest(2.0)
	var om: Node3D = _t.main.object_manager
	om._network_manager = _t.net
	var node: Node3D = _idol.models[0].node
	node.global_position.x = rests * 0.0254
	assert_bool(await _t.start(_seer)).is_true()
	var nid := int(node.get_meta("network_id"))
	om.note_move_preview(nid, node, 2)
	node.global_position.x = shown * 0.0254
	var keep := func() -> void: om.note_move_preview(nid, node, 2)
	_t.main.get_tree().process_frame.connect(keep)
	await _cast(2)
	_t.main.get_tree().process_frame.disconnect(keep)
	var log := "\n".join(_t.lines)
	assert_float(node.global_position.x / 0.0254).override_failure_message("the hand let go").is_equal_approx(shown, 0.01)
	assert_int(_seer.casts_current).override_failure_message(log).is_equal(0)
	var word := "boost" if side == 1 else "interference"
	assert_int(_t.count("Searing Burst: no caster of P%d within 18\", no line of sight needed — no %s" % [side, word])) \
		.override_failure_message(log).is_equal(0 if asked else 1)
	if side == 1:
		assert_array(_pools()).override_failure_message(log).is_equal([2, 0] if asked else [3, 1])


## Who may give tokens was asked when the card opened: a model moved out of reach by hand while the card stands pays what it promised.
func test_a_payer_moved_while_the_card_stands_pays(what: String, own: int, answer: int, left: Array, test_parameters := [
		["boost", 3, 2, [2, 0]], ["interference", 3, 2, [1, 1]], ["price", 2, 0, [3, 0]]]) -> void:
	await _table("gf", "H", own, 2 if what == "interference" else 1)
	assert_bool(await _t.start(_seer)).is_true()
	await _cast(answer, _seer, func() -> void: _idol.models[0].node.global_position.x -= 20.0 * 0.0254)
	assert_array(_pools()).override_failure_message("\n".join(_t.lines)).is_equal(left)
	assert_int(_seer.casts_current).is_equal(0)


func _the_model_is(what: String) -> void:
	match what:
		"spent":
			_idol.casts_current = 0
			_idol.pool.casts_current = 0
		"fallen":
			_idol.models[0].wounds_current = 0
			_idol.models[0].is_alive = false
		"Shaken":
			_idol.is_shaken = true


## A boost is promised, and while the card stands its tokens are spent, its last model falls, or the lender of the price is marked Shaken
## (what the rules core refuses in its dry run): the cast is refused, nobody pays, and no line says that tokens were given.
func test_a_refused_cast_tells_of_no_boost(what: String, own: int, why: String, left: Array, test_parameters := [
		["spent", 3, "Idol no longer has the spell tokens", [0, 0]], ["fallen", 3, "Idol no longer has the spell tokens", [3, 1]],
		["Shaken", 2, "cast 0: ", [3, 1]]]) -> void:
	await _table("gf", "H", own)
	assert_bool(await _t.start(_seer)).is_true()
	await _cast(2, _seer, _the_model_is.bind(what))
	var log := "\n".join(_t.lines)
	assert_int(_t.count("Seer cannot cast Searing Burst: %s" % why)).override_failure_message(log).is_equal(1)
	assert_int(_t.count("Boost: ")).override_failure_message(log).is_equal(0)
	assert_array(_pools() + [_seer.casts_current]).override_failure_message(log).is_equal(left + [own])
