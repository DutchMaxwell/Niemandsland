extends GdUnitTestSuite
## Extended Buff Range in Firefight and Skirmish (army books 3.6.1): a friendly unit with the rule within 6" of the picking
## Hero relays that Hero's 12" friendly picks to a unit with the rule within 24" of the relay. In GF the relay stays the
## unit the Hero is in.
## Real: the main scene, the list import with its upgrade items, the card's Activate and End activation, the core's pick
## card, the computer's activation, the cast door's note. Constructed: the lists (names and items as the books have them)
## and where the models stand.

const EbrFacade := preload("res://test/support/ebr_facade.gd")
const INCH := 0.0254
const BUFF := "Precision Shooter Buff"
const EPOCH := 199
const BOOKS := {"gf": "human_defense_force", "gff": "human_defense_force", "aofs": "human_empire"}
const LINE := "Extended Buff Range: Leader picks Far beyond 12\" with Precision Shooter Buff"

var _t: SkirmishTable
var _asked: Array = []


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	_asked = []


func _rule(name: String, rating := 0) -> Dictionary:
	return {"id": name, "name": name} if rating == 0 else {"id": name, "name": name, "rating": rating, "value": rating}


## One list entry; `items` maps an upgrade item's name to the rule it grants, as the card list carries it.
func _entry(id: String, size: int, rules: Array, items: Dictionary = {}) -> Dictionary:
	var weapon := {"name": "Rifle", "type": "ArmyBookWeapon", "range": 24, "attacks": 1, "count": size, "specialRules": [],
		"label": "Rifle"}
	var gear: Array = items.keys().map(func(n: String) -> Dictionary:
		return {"type": "ArmyBookItem", "name": n, "content": [{"type": "ArmyBookRule", "id": items[n], "name": items[n]}],
			"label": "%s (%s)" % [n, items[n]], "count": 1})
	return {"id": id, "selectionId": id + "-0", "name": id, "customName": "", "size": size, "cost": 50, "quality": 4,
		"defense": 4, "bases": {"round": "25", "square": "20"}, "rules": rules, "items": gear, "weapons": [weapon],
		"loadout": [weapon] + gear, "upgrades": [], "combined": false, "armyId": "synthetic", "selectedUpgrades": []}


## Import `entries` for `player` on a table of `seat`; `spots` places each unit by name at (x, z) inches. Returns by name.
func _table(sys: String, seat: String, player: int, entries: Array, spots: Dictionary) -> Dictionary:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(EPOCH)
	await _t.import_data({"id": "ebr", "name": "EBR", "gameSystem": sys, "forceOrg": false, "pointsLimit": 500,
		"listPoints": 500, "modelCount": 8, "activationCount": entries.size(), "specialRules": [], "forceOrgErrors": [],
		"units": entries}, player)
	if seat == "S":
		SoloHarness.start(_t.main, [2], 1)   # an import seats a player: hand the side back to the computer
	var units := {}
	for u: GameUnit in _t.main.opr_army_manager.game_units.values():
		u.unit_properties["faction_folder"] = BOOKS[sys]
		units[u.get_name()] = u
	for name: String in spots:
		var u := units[name] as GameUnit
		for i in u.models.size():
			(u.models[i] as ModelInstance).node.global_position = Vector3(spots[name].x * INCH, 0.0,
				(spots[name].y + 1.2 * i) * INCH)
	_t.unit(sys, 3 - player, "Foe", 1, 3, -30.0, 30.0)
	return units


## The x centre distance in inches that leaves `gap` inches between two 25 mm bases.
func _apart(gap: float) -> float:
	return gap + 25.0 / 25.4


## The Hero "Leader" with the buff, "Relay" `relay_gap` from them and "Far" `far_gap` behind the relay. Three "Near" units
## stand beside the Leader: the buff picks up to three, so the owner is asked whether or not "Far" is legal.
func _three(sys: String, seat: String, player: int, relay_gap: float, far_gap: float, item := "Field Radio",
		extra: Array = [], extra_spots: Dictionary = {}) -> Dictionary:
	var entries := [_entry("Leader", 1, [_rule("Hero"), _rule("Tough", 9), _rule("Immobile")], {"Munitioner": BUFF}),
		_entry("Far", 1, [_rule("Tough", 6)], {item: "Extended Buff Range"}),
		_entry("Relay", 1, [_rule("Tough", 3)], {item: "Extended Buff Range"}), _entry("Near1", 1, [_rule("Tough", 3)]),
		_entry("Near2", 1, [_rule("Tough", 3)]), _entry("Near3", 1, [_rule("Tough", 3)])] + extra
	var spots := {"Leader": Vector2(0.0, 0.0), "Relay": Vector2(_apart(relay_gap), 0.0),
		"Far": Vector2(_apart(relay_gap) + _apart(far_gap), 0.0), "Near1": Vector2(0.0, _apart(2.0)),
		"Near2": Vector2(0.0, -_apart(2.0)), "Near3": Vector2(-_apart(2.0), 0.0)}
	spots.merge(extra_spots)
	return await _table(sys, seat, player, entries, spots)


## The Leader activates and ends on the card; the pick card gets `picks` checked. `_asked` holds the names it offered.
func _end_activation(units: Dictionary, picks: Array) -> void:
	assert_bool(await _t.start(units["Leader"])).override_failure_message(_said()).is_true()
	SoloHarness.instant(_t.main, false)   # an instant table asks nobody
	var done := [false]
	(func() -> void:
		await _t.end(units["Leader"])
		done[0] = true).call()
	var until := Time.get_ticks_msec() + 25000
	while not done[0] and Time.get_ticks_msec() < until:
		for card: PromptCard in _t.main.find_children("*", "PromptCard", false, false):
			if card.is_queued_for_deletion() or not card._outcome.is_empty():
				continue
			if card.title != BUFF:
				card.resolve(true)
				continue
			var boxes := card.rows.find_children("*", "CheckBox", true, false)
			_asked = boxes.map(func(b: CheckBox) -> String: return b.text)
			for box: CheckBox in boxes:
				box.button_pressed = picks.has(box.text)
			card.resolve(true)
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("no end: %s" % _said()).is_true()


func _said() -> String:
	return "asked %s\n%s" % [_asked, "\n".join(_t.lines)]


func _relay_lines() -> Array:
	return _t.lines.filter(func(l: String) -> bool: return l.begins_with("Extended Buff Range: Leader picks"))


## The player's card: the far unit is offered and picked, and the log names the relay.
@warning_ignore("unused_parameter")
func test_the_owner_picks_the_far_unit_through_a_relay(sys: String, item: String, test_parameters := [
		["gff", "Field Radio"], ["gff", "Radio Operator"], ["aofs", "Message Runner"]]) -> void:
	var units := await _three(sys, "H", 1, 5.0, 23.0, item)
	await _end_activation(units, ["Far", "Relay"])
	assert_array(_asked).override_failure_message(_said()).contains(["Far"])
	assert_array(_relay_lines()).override_failure_message(_said()).is_equal([LINE + ", relayed by Relay"])


## Out of the 6" or the 24", or beside another Hero only: the far unit is neither offered nor picked.
@warning_ignore("unused_parameter")
func test_no_relay_out_of_reach(relay_gap: float, far_gap: float, other_hero: bool, test_parameters := [
		[6.1, 23.0, false], [5.0, 24.1, false], [6.1, 23.0, true]]) -> void:
	var extra: Array = []
	var spots := {}
	if other_hero:
		extra = [_entry("Second", 1, [_rule("Hero"), _rule("Tough", 3)])]
		spots = {"Second": Vector2(_apart(relay_gap), _apart(1.0))}
	var units := await _three("gff", "H", 1, relay_gap, far_gap, "Field Radio", extra, spots)
	await _end_activation(units, ["Far", "Relay"])
	assert_array(_asked).override_failure_message(_said()).not_contains(["Far"])
	assert_array(_relay_lines()).override_failure_message(_said()).is_empty()


## The computer's Hero picks the far unit too.
func test_the_computer_picks_the_far_unit_through_a_relay() -> void:
	var units := await _three("gff", "S", 2, 5.0, 23.0)
	for name in ["Far", "Relay", "Near1", "Near2", "Near3"]:
		(units[name] as GameUnit).is_activated = true
	var acted: GameUnit = await _t.main._solo_activate_one_ai()
	assert_object(acted).override_failure_message(_said()).is_same(units["Leader"])
	assert_array(_relay_lines()).override_failure_message(_said()).is_equal([LINE + ", relayed by Relay"])


## "Except for spells": the cast door says the relayed friend stays out of a spell's reach.
func test_the_cast_note_names_the_relayed_friend() -> void:
	var units := await _three("gff", "H", 1, 5.0, 23.0)
	EbrFacade.log_spell_exclusion(_t.main, units["Leader"], "Test Spell", 6.0, [units["Relay"]])
	assert_int(_t.count("Extended Buff Range: Far stays out of reach for Test Spell")).override_failure_message(_said()) \
		.is_equal(1)


## GF control: the relay is the unit the Hero is in. A carrier 5" away is none; the Hero joined to a carrying squad is one.
@warning_ignore("unused_parameter")
func test_gf_relays_through_the_heros_own_unit(joined: bool, test_parameters := [[false], [true]]) -> void:
	var units: Dictionary
	if joined:
		var hero := _entry("Leader", 1, [_rule("Hero"), _rule("Tough", 3)], {"Munitioner": BUFF})
		hero["joinToUnit"] = "Squad-0"
		units = await _table("gf", "H", 1, [_entry("Squad", 3, [], {"Field Radio": "Extended Buff Range"}), hero,
			_entry("Far", 1, [_rule("Tough", 6)], {"Field Radio": "Extended Buff Range"})],
			{"Squad": Vector2(0.0, 0.0), "Leader": Vector2(-1.5, 0.0), "Far": Vector2(20.0, 0.0)})
		await _end_activation({"Leader": units["Squad"]}, ["Far", "Squad"])
		assert_array(_relay_lines().map(func(l: String) -> String: return l)).override_failure_message(_said()) \
			.is_equal([LINE])
	else:
		units = await _three("gf", "H", 1, 5.0, 23.0)
		await _end_activation(units, ["Far", "Relay"])
		assert_array(_asked).override_failure_message(_said()).not_contains(["Far"])
		assert_array(_relay_lines()).override_failure_message(_said()).is_empty()
