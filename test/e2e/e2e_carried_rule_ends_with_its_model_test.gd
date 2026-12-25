extends GdUnitTestSuite
## GF / AoF / GFF / AoFS army books 3.6.1: an upgrade for one model gives that model the rules of its item. From 199
## (`EPOCH_199_MARK_GRANTS`) the unit has them while a model that carries the item lives. Made-up lists, read by the real import.

const EPOCH := 199
const ITEM := "Odd Relic"
const LOSS := "Riders loses %s - the model that carried it has fallen"

var _t: SkirmishTable
var _epoch0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests


## Three Riders of `faction`, or six from two halves with `second_half` carriers in the other one; `carriers` of them have the item, which gives `rule` (with `rating`, 0 = none).
func _riders(seat: String, system: String, faction: String, rule: String, rating: int, carriers := 1, epoch := EPOCH, more: Array = [],
		second_half := 0) -> GameUnit:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(EPOCH)
	AiActRecorder.rules_epoch = epoch
	var gives := {"name": rule, "type": "ArmyBookRule"}
	if rating > 0:
		gives["rating"] = rating
	var am: OPRArmyManager = _t.main.opr_army_manager
	var units := [{"id": "u1", "selectionId": "u1", "name": "Riders", "size": 3, "cost": 0, "quality": 4, "defense": 4,
		"rules": [{"name": "Fast", "label": "Fast"}], "items": [], "loadout": [
		{"name": "Blade", "type": "ArmyBookWeapon", "count": 3, "range": 0, "attacks": 1, "specialRules": [], "label": "Blade (A1)"},
		{"name": ITEM, "type": "ArmyBookItem", "count": carriers, "label": ITEM, "content": [gives]}] + more}]
	if second_half > 0:   # a combined unit: the same entry again, with as many carriers
		units.append((units[0] as Dictionary).duplicate(true).merged({"id": "u2", "selectionId": "u2", "joinToUnit": "u1"}, true))
		units[1]["loadout"][1]["count"] = second_half
		for half: Dictionary in units:
			half["combined"] = true
	var army: OPRApiClient.OPRArmy = am.api_client.build_army_offline({"id": "carried", "name": "carried", "gameSystem": system, "units": units})
	army.player_id = 1
	am.armies[1] = army
	await am.spawn_army(army)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	for u: GameUnit in am.get_all_game_units():
		if u.get_name() == "Riders":
			u.unit_properties["faction_folder"] = faction
			return u
	return null


func _carriers(u: GameUnit) -> Array:
	return u.models.filter(func(m: ModelInstance) -> bool: return m.properties.get("equipment", []).has(ITEM))


func _stand(m: ModelInstance, stands: bool) -> void:
	m.is_alive = stands
	m.wounds_current = m.wounds_max if stands else 0


## Whether every reader still gives the unit `rule`: the board the core plays on, the rule checks and the list of the items.
func _reads(u: GameUnit, rule: String) -> Array:
	var p: Dictionary = BattleSim._unit_profile(u)
	var bare := func(r: Variant) -> bool: return RulesRegistry.base_rule_name(str(r)) == rule
	return [(p["special_rules"] as Array).any(bare), (p["item_grants"] as Array).any(bare), RulesRegistry.unit_rule_active(u, rule)]


func _log() -> String:
	return "\n".join(_t.lines)


## The rule ends with the last model that carries the item and is back when one stands up again; each loss is said once.
func test_a_carried_rule_ends_with_its_last_carrier(seat: String, system: String, faction: String, rule: String, rating: int,
		carriers: int, test_parameters := [
		["H", "gf", "blessed_sisters", "Fear", 1, 1], ["S", "gf", "blessed_sisters", "Precision Target", 1, 2], ["O", "gf", "alien_hives", "Caster", 2, 1],
		["H", "aof", "saurians", "Precision Spotter", 0, 1], ["H", "gff", "human_defense_force", "Extended Buff Range", 0, 1],
		["H", "aofs", "saurians", "Precision Spotter", 0, 2]]) -> void:
	var u := await _riders(seat, system, faction, rule, rating, carriers)
	var printed := rule if rating == 0 else "%s(%d)" % [rule, rating]
	assert_int(_carriers(u).size()).is_equal(carriers)
	assert_array(_reads(u, rule)).override_failure_message("standing: %s" % [_reads(u, rule)]).is_equal([true, true, true])
	for i in carriers:
		_stand(_carriers(u)[i], false)
		var left := i < carriers - 1
		assert_array(_reads(u, rule)).override_failure_message("%d of %d fell: %s" % [i + 1, carriers, _reads(u, rule)]).is_equal([left, left, left])
	assert_int(_t.count(LOSS % printed)).override_failure_message(_log()).is_equal(1)
	_stand(_carriers(u)[0], true)
	assert_array(_reads(u, rule)).is_equal([true, true, true])
	_stand(_carriers(u)[0], false)
	assert_array(_reads(u, rule)).is_equal([false, false, false])
	assert_int(_t.count(LOSS % printed)).override_failure_message(_log()).is_equal(2)


## The answer is kept between two questions: it follows who lives (the number stays the same here), what the unit has now and the
## rules version, and what a reader does with its list stays with that reader.
func test_the_kept_answer_follows_the_table() -> void:
	var u := await _riders("H", "gf", "blessed_sisters", "Fear", 1)
	var carrier: ModelInstance = _carriers(u)[0]
	var other: ModelInstance = u.models.filter(func(m: ModelInstance) -> bool: return m != carrier)[0]
	_stand(other, false)
	assert_array(_reads(u, "Fear")).is_equal([true, true, true])
	_stand(other, true)
	_stand(carrier, false)
	assert_array(_reads(u, "Fear")).override_failure_message(_log()).is_equal([false, false, false])
	AiActRecorder.rules_epoch = 198
	assert_array(_reads(u, "Fear")).is_equal([true, true, true])
	AiActRecorder.rules_epoch = EPOCH
	assert_array(_reads(u, "Fear")).is_equal([false, false, false])
	AuraPicks.live_rules(u, u.get_special_rules()).clear()
	assert_array(AuraPicks.live_rules(u, u.get_special_rules())).is_equal(["Fast"])
	u.unit_properties["special_rules"].append("Stealth")
	assert_array(AuraPicks.live_rules(u, u.get_special_rules())).is_equal(["Fast", "Stealth"])


## A look at the card says nothing and takes no line away from the log: each loss is said once, by the first rule check after it.
func test_a_look_at_the_card_between_two_losses() -> void:
	var u := await _riders("H", "gf", "blessed_sisters", "Fear", 1)
	for loss in 2:
		_stand(_carriers(u)[0], false)
		assert_array(AuraPicks.gone_rules(u)).is_equal(["Fear(1)"])
		assert_int(_t.count(LOSS % "Fear(1)")).override_failure_message(_log()).is_equal(loss)
		for look in 2:
			assert_bool(RulesRegistry.unit_rule_active(u, "Fear")).is_false()
			AuraPicks.gone_rules(u)
		assert_int(_t.count(LOSS % "Fear(1)")).override_failure_message(_log()).is_equal(loss + 1)
		_stand(_carriers(u)[0], true)
		assert_array(AuraPicks.gone_rules(u)).is_empty()
		assert_bool(RulesRegistry.unit_rule_active(u, "Fear")).is_true()


## Firefight and Skirmish: the item gives an aura that also reaches up to two picked friends. Its carrier falls: the own unit and
## the picked unit on the table lose the rule, the picked unit in reserve keeps it, before and after it arrives. One line each.
func test_a_picking_aura_of_an_item_ends_with_its_carrier(seat: String, system: String, faction: String, epoch: int, test_parameters := [
		["H", "gff", "human_defense_force", 199], ["S", "aofs", "saurians", 199], ["O", "gff", "human_defense_force", 199],
		["H", "gff", "human_defense_force", 198]]) -> void:
	var u := await _riders(seat, system, faction, "Regeneration Aura", 0, 1, epoch)
	var near := _t.unit(system, 1, "Near", 1, 1, 0.0, 3.0)
	var late := _t.unit(system, 1, "Late", 1, 1, 0.0, 6.0)
	u.unit_properties["aura_picks"] = {"Regeneration Aura": [near.unit_id, late.unit_id]}
	AuraPicks.at_battle_start(_t.main.opr_army_manager)
	late.unit_properties["ambush_reserve"] = true
	var has := func() -> Array: return [u, near, late].map(func(g: GameUnit) -> bool:
		return (BattleSim.unit_profile_dyn(g)["special_rules"] as Array).any(func(r: Variant) -> bool: return str(r).trim_suffix(AuraPicks.MARK) == "Regeneration"))
	assert_array(has.call()).is_equal([true, true, true])
	_t.lines.clear()
	_stand(_carriers(u)[0], false)
	AuraPicks.settle()   # the arrival step's look
	late.unit_properties["ambush_reserve"] = false
	var ends := epoch == EPOCH
	assert_array(has.call()).override_failure_message("%s\n%s" % [has.call(), _log()]).is_equal([not ends, not ends, true])
	has.call()   # read again: said once
	for name in ["Riders", "Near"]:
		assert_int(_t.count("%s loses Regeneration - the aura's bearer has fallen" % name)).override_failure_message(_log()).is_equal(int(ends))
	assert_int(_t.count("Late keeps Regeneration")).override_failure_message(_log()).is_equal(int(ends))
	assert_int(_t.count("Late loses")).is_equal(0)
	_stand(_carriers(u)[0], true)
	assert_array(has.call()).override_failure_message("the carrier stands up again: " + _log()).is_equal([true, true, true])


## Two halves of a combined unit, one with the item on every model: all its models carry it, so the rule stays until each has fallen.
func test_a_half_that_has_the_item_on_every_model(first: int, second: int, test_parameters := [[3, 1], [1, 3], [3, 2]]) -> void:
	var u := await _riders("H", "gf", "blessed_sisters", "Fear", 1, first, EPOCH, [], second)
	assert_int(u.models.size()).is_equal(6)
	var known := _carriers(u)
	assert_int(known.size()).is_equal(first + second)
	var order: Array = known + u.models.filter(func(m: ModelInstance) -> bool: return not known.has(m))
	for m: ModelInstance in order.slice(0, first + second - 1):   # whoever carries it, one of them still stands
		_stand(m, false)
	assert_array(_reads(u, "Fear")).override_failure_message(_log()).is_equal([true, true, true])
	_stand(order[first + second - 1], false)
	assert_array(_reads(u, "Fear")).override_failure_message(_log()).is_equal([false, false, false])


## Another model falls, a game recorded earlier, AoF: Regiments, and Vengeance, which is counted when the game begins.
func test_what_stays(system: String, faction: String, rule: String, rating: int, epoch: int, carrier_falls: bool, test_parameters := [
		["gf", "blessed_sisters", "Fear", 1, 199, false], ["gf", "blessed_sisters", "Fear", 1, 198, true],
		["aofr", "saurians", "Fear", 1, 199, true], ["gf", "eternal_dynasty", "Vengeance", 0, 199, true]]) -> void:
	var u := await _riders("H", system, faction, rule, rating, 1, epoch)
	var before := _reads(u, rule)
	for m: ModelInstance in u.models:
		if _carriers(u).has(m) == carrier_falls:
			_stand(m, false)
	assert_array(_reads(u, rule)).override_failure_message("before %s, after %s" % [before, _reads(u, rule)]).is_equal(before)
	assert_int(_t.count("Riders loses")).override_failure_message(_log()).is_equal(0)


## The caster has fallen: the unit gets no spell tokens at the start of a round and offers no spell.
func test_no_caster_without_the_model() -> void:
	var u := await _riders("H", "gf", "alien_hives", "Caster", 2)
	assert_int(u.get_caster_value()).is_equal(2)
	assert_bool(u.is_caster()).is_true()
	_stand(_carriers(u)[0], false)
	assert_bool(u.is_caster()).is_false()
	assert_array(AuraPicks.gone_rules(u)).is_equal(["Caster(2)"])   # what the unit card leaves out
	assert_int(_t.count("Riders loses")).override_failure_message("a look at the card logs nothing: " + _log()).is_equal(0)
	assert_int(u.get_caster_value()).is_equal(0)
	var held := u.casts_current
	u.add_round_caster_points()
	assert_int(u.casts_current).is_equal(held)
	_stand(_carriers(u)[0], true)   # back again: the next round brings tokens
	u.add_round_caster_points()
	assert_int(u.casts_current).is_equal(held + 2)


## A Caster and a Spell Accumulator from two models of one unit: each pool of tokens ends with its own model.
func test_two_token_items_on_two_models(first: String, one: Array, test_parameters := [[ITEM, [false, 1, 2]], ["Odd Vessel", [true, 2, 1]]]) -> void:
	var u := await _riders("H", "gf", "change_disciples", "Caster", 1, 1, EPOCH, [{"name": "Odd Vessel", "type": "ArmyBookItem",
		"count": 1, "label": "Odd Vessel", "content": [{"name": "Spell Accumulator", "rating": 1, "type": "ArmyBookRule"}]}])
	var carrier := func(item: String) -> ModelInstance: return u.models.filter(func(m: ModelInstance) -> bool: return m.properties.get("equipment", []).has(item))[0]
	assert_object(carrier.call(ITEM)).is_not_same(carrier.call("Odd Vessel"))
	var pools := func() -> Array: return [u.is_caster(), u.casts_current, u.pool.casts_current]
	assert_array(pools.call()).is_equal([true, 1, 1])
	_stand(carrier.call(first), false)
	u.add_round_caster_points()
	assert_array(pools.call()).override_failure_message(_log()).is_equal(one)
	_stand(carrier.call("Odd Vessel" if first == ITEM else ITEM), false)
	u.add_round_caster_points()
	assert_array(pools.call()).override_failure_message(_log()).is_equal([false, one[1], one[2]])
