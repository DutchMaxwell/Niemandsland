extends GdUnitTestSuite
## A skirmish aura gives its rule to the bearer's unit and to up to two friendly units picked before the game (GF: Firefight
## and AoF: Skirmish army books 3.6.1). The table reads the rule for a picked unit as for the bearer: the morale bonus, the
## range without a board and the move bands. When the bearer falls, the picked unit reads it no more.
## Real: main.tscn, the import's aura pass, the grant at battle start, the mechanics maps, the rules core, the drag's cap.
## Constructed: only the units.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const EPOCH := 199   # EPOCH_199_MARK_GRANTS (core/nml-core/src/acts.rs)
const PICKED_ROWS := 334   # the picking aura rows of both games; a change to a map moves it on purpose

var _t: SkirmishTable
var _made := 0
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests


func _loose(system: String, faction: String, rule: String) -> GameUnit:
	_made += 1
	var u: GameUnit = E2EBoot.make_unit(_t.main, 1, "Loose %d" % _made, [Vector3.ZERO])
	u.unit_properties.merge({"game_system": system, "faction_folder": faction, "special_rules": [rule]}, true)
	OPRArmyManager.expand_auras_of([u], {u: u})
	return u


func _reads(u: GameUnit) -> Dictionary:
	var bands: Dictionary = SoloController.move_bands_for_unit(u, _t.main.movement_range_controller)
	return {"morale": SoloController.morale_bonus_of(u), "range": CoreActivation.boardless_range_bonus_in(u),
		"advance": bands["advance"], "rush": bands["rush"], "charge": bands["charge"]}


## Every picking aura of both books: the picked unit is read as the unit that carries the aura.
func test_a_picked_unit_is_read_as_the_bearer() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var rows := 0
	var apart: Array[String] = []
	for system: String in ["gff", "aofs"]:
		var factions: Dictionary = RulesRegistry.map_for(system)["factions"]
		for faction: String in factions:
			for aura: String in factions[faction]:
				var params: Dictionary = (factions[faction][aura] as Dictionary).get("params", {})
				if not bool(params.get("aura_expand", false)) or int(params.get("max_picks", 0)) < 2:
					continue
				rows += 1
				var own := _reads(_loose(system, faction, aura))
				var picked := _reads(_loose(system, faction, aura.trim_suffix(" Aura") + " (aura)"))
				if own != picked:
					apart.append("%s %s %s: bearer %s, picked %s" % [system, faction, aura, own, picked])
	assert_int(rows).is_equal(PICKED_ROWS)
	assert_array(apart).override_failure_message("%d of %d rows:\n%s" % [apart.size(), rows, "\n".join(apart)]).is_empty()


## A game recorded before 199 keeps its own reading.
func test_an_older_game_keeps_its_reading() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(EPOCH)
	AiActRecorder.rules_epoch = EPOCH - 1
	assert_dict(_reads(_loose("gff", "battle_brothers", "Bravery (aura)"))).is_equal(_reads(_loose("gff", "battle_brothers", "Unplayed Rule")))
	assert_dict(_reads(_loose("gff", "alien_hives", "Rapid Charge (aura)"))).is_equal(_reads(_loose("gff", "alien_hives", "Unplayed Rule")))


## The bearer of `aura` and one friend near it, both as the battle starts: the friend got the grant from the table.
func _battle(seat: String, system: String, faction: String, aura: String) -> Array[GameUnit]:
	_t = await SkirmishTable.boot(self, seat)
	var bearer := _t.unit(system, 1, "Bearer", 1, 3, -6.0, 0.0, {}, [aura])
	var friend := _t.unit(system, 1, "Friend", 1, 3, 0.0, 0.0)
	_t.unit(system, 2, "Enemy", 1, 3, 20.0, 10.0)
	for u: GameUnit in [bearer, friend]:
		u.unit_properties["faction_folder"] = faction
	AuraPicks.at_battle_start(_t.main.opr_army_manager)
	assert_array(friend.get_special_rules()).override_failure_message("the friend was not picked").contains([aura.trim_suffix(" Aura") + " (aura)"])
	return [bearer, friend]


func _fall(u: GameUnit) -> void:
	for m: ModelInstance in u.models:
		m.is_alive = false
		m.wounds_current = 0


## The morale test the core rolls for the friend: one easier while the bearer lives, plain again once it has fallen.
func test_the_morale_test_of_a_picked_unit(system: String, faction: String, aura: String, test_parameters := [
		["gff", "battle_brothers", "Bravery Aura"], ["gff", "battle_brothers", "Courage Aura"],
		["aofs", "ogres", "Bravery Aura"], ["aofs", "ogres", "Courage Aura"]]) -> void:
	var units := await _battle("H", system, faction, aura)
	assert_int(MoraleHarness.morale_target(_t.main, units[1])).is_equal(3)
	_fall(units[0])
	assert_int(MoraleHarness.morale_target(_t.main, units[1])).override_failure_message("the bonus stayed").is_equal(4)
	var lost := "Friend loses %s - the aura's bearer has fallen" % aura.trim_suffix(" Aura")
	assert_int(_t.count(lost)).override_failure_message("\n".join(_t.lines)).is_equal(1)


## The player's own drag of the friend: 4 inches more for a Charge, and only while the bearer lives.
func test_the_charge_drag_of_a_picked_unit(seat: String, system: String, faction: String, test_parameters := [
		["H", "gff", "alien_hives"], ["S", "gff", "alien_hives"], ["O", "gff", "alien_hives"], ["H", "aofs", "crazed_zealots"]]) -> void:
	var units := await _battle(seat, system, faction, "Rapid Charge Aura")
	var model: ModelInstance = units[1].models[0]
	assert_float(_t.cap_inches(model, CoreActivation.CAP_CHARGE)).is_equal(16.0)
	assert_float(_t.cap_inches(model, CoreActivation.CAP_RUSH)).is_equal(12.0)
	_fall(units[0])
	assert_float(_t.cap_inches(model, CoreActivation.CAP_CHARGE)).override_failure_message("the inches stayed").is_equal(12.0)
