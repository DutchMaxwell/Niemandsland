extends GdUnitTestSuite
## The net of a unit's live spell and token modifiers (the battle snapshot's `mods`) is the rules core's answer
## (`NmlCore.spell_net`, `mods::table_net`). GF Advanced Rulebook v3.6.0, Rules Priority & Stacking Effects: "Effects
## from multiple instances of the same special rule or spell don't stack, unless it is a rule with (X) in its name, or
## unless it is specified otherwise." No spell record carries an (X) name, so the same effect counts once.


## A probe core: plants the net and records every request.
class Probe extends NmlCore:
	var net := {}
	var asked: Array = []
	@warning_ignore("native_method_override")
	func spell_net(records):
		asked.append((records as Array).size())
		return net


var _real: Object


func before_test() -> void:
	_real = AiEv.core


func after_test() -> void:
	AiEv.core = _real   # statics leak across gdUnit tests


func _unit(records: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_properties = {"player_id": 1, "name": "Squad", "spell_records": records}
	return u


func _rec(spell: String, fields: Dictionary) -> Dictionary:
	var r := {"spell": spell, "hit_mod": 0, "def_mod": 0, "casting_mod": 0, "morale_mod": 0, "range_in": 0,
		"advance_in": 0, "rush_in": 0, "grants_rule": "", "scope": "", "beneficiary": "self", "duration": "round"}
	r.merge(fields, true)
	return r


## The snapshot reads the core's net: a planted +3 to hit for a unit holding one +1 record.
func test_the_spell_net_is_the_cores_answer() -> void:
	var probe := Probe.new()
	probe.net = {"hit": 3, "def": 0, "morale": 0, "range_in": 0.0, "advance": 0.0, "rush": 0.0}
	AiEv.core = probe
	var net := SoloController.active_mod_net_of(_unit([_rec("Blessing", {"hit_mod": 1})]))
	AiEv.core = _real
	assert_array(probe.asked).is_equal([1])
	assert_int(int(net["hit"])).override_failure_message("the core's net: %s" % net).is_equal(3)


## With the real core: the same spell twice counts once, two different spells add up, and a melee- and a
## shooting-scoped record each count once although the snapshot reads both attack types.
func test_the_same_spell_twice_counts_once() -> void:
	var bless := _rec("Blessing", {"hit_mod": 1, "def_mod": 1})
	var twice := SoloController.active_mod_net_of(_unit([bless, bless.duplicate(true)]))
	assert_array([int(twice["hit"]), int(twice["def"])]).override_failure_message("no stacking: %s" % twice) \
		.is_equal([1, 1])
	var two := SoloController.active_mod_net_of(_unit([bless, _rec("War Cry", {"hit_mod": 1})]))
	assert_int(int(two["hit"])).override_failure_message("two spells add up").is_equal(2)
	var scoped := SoloController.active_mod_net_of(_unit([_rec("Fury", {"hit_mod": 1, "scope": "melee"}),
		_rec("Aim", {"hit_mod": 1, "scope": "shooting"})]))
	assert_int(int(scoped["hit"])).is_equal(2)
	var haste := _rec("Haste", {"advance_in": 2, "rush_in": 4, "morale_mod": -1})
	var fast := SoloController.active_mod_net_of(_unit([haste, haste.duplicate(true)]))
	assert_array([float(fast["advance"]), float(fast["rush"]), int(fast["morale"])]).is_equal([2.0, 4.0, -1])
	assert_float(float(SoloController.active_mod_net_of(_unit([]))["range_in"])).is_equal(0.0)
