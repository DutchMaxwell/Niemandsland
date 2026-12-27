extends GdUnitTestSuite
## GF / AoF army books 3.6.1: "<X> Aura" gives X to its bearer and the bearer's unit. From 199 (`EPOCH_199_MARK_GRANTS`) every
## member of the unit loses X with the last living bearer: the joined Hero, or the one model that carries the banner.

const EPOCH := 199
const AOFR_JOINED_AURA := 222   # PENDING_EPOCH_AOFR_JOINED_AURA (core/nml-core/src/acts.rs)
const CHARGE := CoreActivation.CAP_CHARGE
const LOSS := "Warriors loses Rapid Charge - the aura's bearer has fallen"

var _t: SkirmishTable
var _epoch0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests


## Three plain Warriors and their Hero, before anybody has an aura.
func _table(seat: String, system: String, faction: String, epoch := 0) -> Array[GameUnit]:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(EPOCH)
	if epoch > 0:
		AiActRecorder.rules_epoch = epoch
	var host := _t.unit(system, 1, "Warriors", 3, 1, 0.0, 0.0)
	var hero := _t.unit(system, 1, "Hero", 1, 3, 0.0, 4.0)
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	for u: GameUnit in [host, hero]:
		u.unit_properties["faction_folder"] = faction
	return [host, hero]


## The rules of both as the list has them, then the import's own aura pass.
func _lend(units: Array[GameUnit], host_rules: Array, hero_rules: Array) -> void:
	for i in 2:
		var rules: Array[String] = []   # typed, as every imported unit has them
		rules.assign([host_rules, ["Hero"] + hero_rules][i])
		units[i].unit_properties["special_rules"] = rules
		units[i].unit_properties.erase("aura_granted")
	OPRArmyManager.expand_auras_of([units[0]], {units[0]: units[0]})


## One of the Warriors carries a banner with `aura`; the unit's rules name it too, as the import writes them.
func _banner(host: GameUnit, aura: String) -> ModelInstance:
	host.unit_properties["item_grants"] = {"Banner": [aura]}
	(host.models[0] as ModelInstance).properties["equipment"] = ["Banner"]
	return host.models[0]


func _stand(m: ModelInstance, stands: bool) -> void:
	m.is_alive = stands
	m.wounds_current = m.wounds_max if stands else 0


func _charge(u: GameUnit) -> float:
	return _t.cap_inches(u.models[u.models.size() - 1], CHARGE)


func _reads(u: GameUnit, rule: String) -> bool:
	return (BattleSim._unit_profile(u)["special_rules"] as Array).has(rule)


func _log() -> String:
	return "\n".join(_t.lines)


## The Hero falls: 4 inches less for the unit's Charge, said once. He stands up again: they are back.
func test_the_charge_ends_with_the_hero(seat: String, system: String, faction: String, test_parameters := [
		["H", "gf", "alien_hives"], ["S", "aof", "dark_elves"], ["O", "gf", "alien_hives"], ["H", "aof", "daemons_of_war"]]) -> void:
	var units := await _table(seat, system, faction)
	_lend(units, [], ["Rapid Charge Aura"])
	assert_float(_charge(units[0])).is_equal(16.0)
	_stand(units[1].models[0], false)
	assert_float(_charge(units[0])).is_equal(12.0)
	assert_float(_charge(units[0])).is_equal(12.0)
	assert_int(_t.count(LOSS)).override_failure_message(_log()).is_equal(1)
	_stand(units[1].models[0], true)
	assert_float(_charge(units[0])).is_equal(16.0)


## AoF: Regiments 3.6.1 (`PENDING_EPOCH_AOFR_JOINED_AURA`): the Hero's aura reaches its regiment under the book's long
## name and ends with the Hero.
func test_a_regiments_hero_aura_reaches_its_unit_and_ends_with_him() -> void:
	var units := await _table("H", "aofr", "saurians", AOFR_JOINED_AURA)
	_lend(units, [], ["Rapid Charge Aura"])
	assert_float(_charge(units[0])).is_equal(16.0)
	_stand(units[1].models[0], false)
	assert_float(_charge(units[0])).is_equal(12.0)
	assert_int(_t.count(LOSS)).override_failure_message(_log()).is_equal(1)


func test_a_regiments_hero_aura_keeps_the_old_reading_below_the_gate() -> void:
	var units := await _table("H", "aofr", "saurians", AOFR_JOINED_AURA - 1)
	_lend(units, [], ["Rapid Charge Aura"])
	assert_float(_charge(units[0])).is_equal(12.0)


func test_the_range_ends_with_the_hero() -> void:
	var units := await _table("H", "gf", "alien_hives")
	_lend(units, [], ["Increased Shooting Range Aura"])
	assert_int(CoreActivation.boardless_range_bonus_in(units[0])).is_equal(6)
	_stand(units[1].models[0], false)
	assert_int(CoreActivation.boardless_range_bonus_in(units[0])).is_equal(0)


## The dice: a volley at the unit meets its Regeneration while the Hero stands.
func test_the_dice_end_with_the_hero(stands: bool, test_parameters := [[true], [false]]) -> void:
	var units := await _table("H", "gf", "alien_hives")
	_lend(units, [], ["Regeneration Aura"])
	_stand(units[1].models[0], stands)
	# Scripted volley: three hits at Quality 2 (any face but 1) and three saves of 1 give three wounds, so a
	# model falls whatever the owner picks (Tough 1 squad, Tough 3 Hero); no Regeneration die without the aura.
	var foe := _t.unit("gf", 2, "Wall", 1, 1, 12.0, 0.0,
		{"name": "Rifle", "range_in": 24, "attacks": 3, "count": 1, "rules": []})
	foe.unit_properties["quality"] = 2
	assert_bool(await _t.start(units[0])).is_true()
	assert_bool(await _t.press(units[0], "End activation")).is_true()
	assert_bool(await _t.start(foe)).override_failure_message(_log()).is_true()
	assert_bool(SkirmishTable.next_dice(_t.main, [0, 0, 0, 1, 1, 1])).override_failure_message(
		"no seed rolls the volley").is_true()
	await _t.shoot(foe, units[0])
	assert_bool(_log().contains("regeneration dice")).override_failure_message(_log()).is_equal(stands)


## The model with the banner falls: the unit and its Hero lose the rule. Any other model may fall.
func test_a_banner_ends_with_its_model(system: String, faction: String, test_parameters := [["gf", "alien_hives"], ["aof", "dark_elves"], ["gf", "eternal_dynasty"]]) -> void:
	var units := await _table("H", system, faction)
	var bearer := _banner(units[0], "Rapid Charge Aura")
	_lend(units, ["Rapid Charge Aura"], [])
	_stand(units[0].models[1], false)
	for u in units:
		assert_float(_charge(u)).override_failure_message("%s with the banner" % u.get_name()).is_equal(16.0)
	_stand(bearer, false)
	for u in units:
		assert_float(_charge(u)).override_failure_message("%s without the banner" % u.get_name()).is_equal(12.0)


func test_a_banner_ends_in_a_unit_without_a_hero() -> void:
	var units := await _table("H", "gf", "alien_hives")
	var lone := _t.unit("gf", 1, "Lone", 3, 1, 0.0, 12.0, {}, ["Rapid Charge Aura"])
	lone.unit_properties["faction_folder"] = "alien_hives"
	var bearer := _banner(lone, "Rapid Charge Aura")
	OPRArmyManager.expand_auras_of([lone], {lone: lone})
	assert_float(_charge(lone)).is_equal(16.0)
	_stand(bearer, false)
	assert_float(_charge(lone)).is_equal(12.0)
	assert_int(units.size()).is_equal(2)


## The whole squad has fallen, the model with the banner first or with the others, and the Hero acts for the unit: no Dash at the
## End, and one line for the loss. A Hero that bears the aura as well keeps it.
func test_a_lone_hero_has_no_dash_of_the_banner(seat: String, hero_bears: bool, banner_first: bool, test_parameters := [
		["H", false, false], ["H", false, true], ["S", false, true], ["O", false, false], ["H", true, true]]) -> void:
	var units := await _table(seat, "gf", "custodian_brothers")
	var bearer := _banner(units[0], "Dash Aura")
	_lend(units, ["Dash Aura"], ["Dash Aura"] if hero_bears else [])
	for u in units:   # both have it while the banner stands (a loss said in the case before is forgotten with this)
		assert_array(AuraPicks.kept_rules(u)).contains(["Dash"])
	if banner_first:
		_stand(bearer, false)
		for u in units:
			AuraPicks.kept_rules(u)
	for m: ModelInstance in units[0].models:
		_stand(m, false)
	assert_bool(await _t.start(units[0])).override_failure_message(_log()).is_true()
	await _t.end(units[0])
	assert_int(_t.count("Dash: Hero rolled")).override_failure_message(_log()).is_equal(int(hero_bears))   # his own dice
	assert_int(_t.count("Dash: Warriors rolled")).override_failure_message(_log()).is_equal(0)
	for u in units:   # whoever is asked next, squad or Hero: the unit has said it already
		AuraPicks.kept_rules(u)
	assert_int(_t.count("Warriors loses Dash")).override_failure_message(_log()).is_equal(int(not hero_bears))
	assert_int(_t.count("Hero loses")).override_failure_message(_log()).is_equal(0)


## The same for the list the core reads, in both games; a game recorded below 199 and AoF: Regiments keep it.
func test_the_list_of_a_fallen_squad(system: String, faction: String, epoch: int, stays: bool, test_parameters := [
		["gf", "alien_hives", 199, false], ["aof", "dark_elves", 199, false], ["gf", "alien_hives", 198, true], ["aofr", "dark_elves", 199, true]]) -> void:
	var units := await _table("H", system, faction, epoch)
	_banner(units[0], "Rapid Charge Aura")
	_lend(units, ["Rapid Charge Aura"], [])
	for m: ModelInstance in units[0].models:
		_stand(m, false)
	assert_bool(_reads(units[0], "Rapid Charge") or _reads(units[0], "Rapid Charge Aura")).is_equal(stays)
	assert_bool(RulesRegistry.unit_rule_active(units[0], "Rapid Charge")).is_equal(stays)


## The wound is taken back and given to another model, with no look at the range in between: the banner stands again, its range too.
func test_the_range_board_sees_which_model_fell() -> void:
	var units := await _table("H", "gf", "alien_hives")
	var bearer := _banner(units[0], "Increased Shooting Range Aura")
	_lend(units, ["Increased Shooting Range Aura"], [])
	_stand(bearer, false)
	assert_int(CoreActivation.range_bonus_in(_t.main.solo_controller, units[0])).is_equal(0)
	_stand(bearer, true)
	_stand(units[0].models[1], false)
	assert_int(CoreActivation.range_bonus_in(_t.main.solo_controller, units[0])).is_equal(6)


## A rule the unit prints itself stays, and so does the rule of a second living bearer.
func test_what_the_unit_has_itself_stays() -> void:
	var units := await _table("H", "gf", "alien_hives")
	_lend(units, ["Rapid Charge"], ["Rapid Charge Aura"])
	_stand(units[1].models[0], false)
	assert_float(_charge(units[0])).is_equal(16.0)
	_stand(units[1].models[0], true)
	var bearer := _banner(units[0], "Rapid Charge Aura")
	_lend(units, ["Rapid Charge Aura"], ["Rapid Charge Aura"])
	_stand(units[1].models[0], false)
	assert_float(_charge(units[0])).is_equal(16.0)
	_stand(bearer, false)
	assert_float(_charge(units[0])).is_equal(12.0)


## Every aura of the two games whose rule the book knows: the core reads the rule while the Hero stands and not after.
func test_every_aura_ends_with_the_hero(system: String, test_parameters := [["gf"], ["aof"]]) -> void:
	var units := await _table("H", system, "alien_hives")
	var maps: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/solo/rules_mechanics_%s.json" % system))
	var seen := 0
	var wrong: Array[String] = []
	for faction: String in maps["factions"]:
		for aura: String in maps["factions"][faction]:
			if not aura.ends_with(" Aura"):
				continue
			for u in units:
				u.unit_properties["faction_folder"] = faction
			_lend(units, [], [aura])
			for lent: String in units[0].unit_properties.get("aura_granted", []):
				seen += 1
				var before := _reads(units[0], lent) or _reads(units[0], aura)
				_stand(units[1].models[0], false)
				if not before or _reads(units[0], lent) or _reads(units[0], aura):
					wrong.append("%s %s" % [faction, aura])
				_stand(units[1].models[0], true)
	assert_int(seen).is_greater(150)
	assert_array(wrong).override_failure_message("%d of %d: %s" % [wrong.size(), seen, wrong.slice(0, 12)]).is_empty()


## Every other table reader takes what the unit really has: the registry, the shared rules view, the door's rule groups, and the
## Hero's list the core compares for "all models have it". Here a banner lends the rule to both; a spell gives it back.
func test_every_reader_follows(stands: bool, test_parameters := [[true], [false]]) -> void:
	var units := await _table("H", "gf", "alien_hives")
	var bearer := _banner(units[0], "Regeneration Aura")
	_lend(units, ["Regeneration Aura"], [])
	_stand(bearer, stands)
	for u in units:
		assert_bool(RulesRegistry.unit_rule_active(u, "Regeneration")).override_failure_message(u.get_name()).is_equal(stands)
		assert_bool(RulesRegistry.unit_rules_of_primitive(u, "Regeneration").is_empty()).is_equal(not stands)
		assert_bool(CoreSlice.carries(u, ["Regeneration"])).is_equal(stands)
	var view := AiEv.rules_view(units[0])
	assert_bool((view["special_rules"] as Array).has("Regeneration")).is_equal(stands)
	assert_bool((view["heroes"][0]["special_rules"] as Array).has("Regeneration")).is_equal(stands)
	assert_bool((BattleSim.unit_profile_dyn(units[0])["attached_hero_rules"][0] as Array).has("Regeneration")).is_equal(stands)
	assert_int(_t.count("Warriors loses Regeneration")).is_equal(int(not stands))
	units[0].unit_properties["special_rules"].append("Regeneration (spell)")
	assert_bool(RulesRegistry.unit_rule_active(units[0], "Regeneration")).is_true()


## The card alone says nothing: the log line belongs to the game, not to a look at the card.
func test_a_look_at_the_card_logs_nothing() -> void:
	var units := await _table("H", "gf", "alien_hives")
	_lend(units, [], ["Regeneration Aura"])
	_stand(units[1].models[0], false)
	assert_array(AuraPicks.gone_rules(units[0])).is_equal(["Regeneration"])
	assert_int(_t.count("Warriors loses Regeneration")).is_equal(0)


## A unit from a file or from the other player's table still knows what was lent and by which model.
func test_a_saved_or_sent_unit_knows_its_banner() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	var lone := _t.unit("gf", 1, "Lone", 3, 1, 0.0, 12.0, {}, ["Rapid Charge Aura"])
	lone.unit_properties["faction_folder"] = "alien_hives"
	_banner(lone, "Rapid Charge Aura")
	OPRArmyManager.expand_auras_of([lone], {lone: lone})
	var copy := GameUnit.from_dict(JSON.parse_string(JSON.stringify(lone.to_dict())))
	assert_array(AuraPicks.gone_rules(copy)).is_empty()
	_stand(copy.models[0], false)
	assert_array(AuraPicks.gone_rules(copy)).contains_exactly_in_any_order(["Rapid Charge", "Rapid Charge Aura"])


## A save that is still loading holds the joined units as ids: neither the unit nor its Hero has lost anything, and nothing is said.
func test_a_loading_save_takes_nothing_away() -> void:
	var units := await _table("H", "gf", "alien_hives")
	_banner(units[0], "Rapid Charge Aura")
	_lend(units, ["Rapid Charge Aura"], ["Regeneration Aura"])
	for u in units:
		var copy := GameUnit.from_dict(JSON.parse_string(JSON.stringify(u.to_dict())))
		assert_array(AuraPicks.kept_rules(copy)).is_equal(Array(u.get_special_rules()))
		assert_array(AuraPicks.gone_rules(copy)).is_empty()
	assert_int(_t.count(" loses ")).is_equal(0)


## A game recorded below 199 and AoF: Regiments keep their reading.
func test_older_games_and_regiments_keep_the_rule(system: String, epoch: int, test_parameters := [["gf", 198], ["aofr", 199]]) -> void:
	var units := await _table("H", system, "alien_hives" if system == "gf" else "dark_elves", epoch)
	_lend(units, [], ["Rapid Charge Aura"])
	var before := _charge(units[0])
	_stand(units[1].models[0], false)
	assert_float(_charge(units[0])).is_equal(before)
	assert_int(_t.count(LOSS)).is_equal(0)
