extends GdUnitTestSuite
## The rules core's late once-record pick (`NmlCore.late_once_ids`) against the live table ruling
## (`CoreActivation.land_late_once_records`) on the same inputs: the records the landing hands to the
## table's spend per unit must be the core's pick, record for record. The live caller is not switched.


## Stands in for main: the table's once-records per unit and the spend the landing calls, recorded.
class FakeMain:
	extends RefCounted
	var _solo_spell_mods := {}
	var spent := {}

	func _solo_spend_once_mods(uu: GameUnit, _roles: Array, _melee: bool, _keep: String, _attacking: bool, only: Array) -> void:
		spent[uu.get_instance_id()] = only.duplicate(true)


var _seen0: Dictionary


func before_test() -> void:
	_seen0 = CoreActivation._once_seen


func after_test() -> void:
	CoreActivation._once_seen = _seen0
	CoreActivation.land_late_once = true


func _rec(spell: String, extra: Dictionary = {}) -> Dictionary:
	return {"spell": spell, "duration": "once", "scope": "", "beneficiary": ""}.merged(extra, true)


## Runs the live landing and the core's pick on the same board; returns [table picks, core picks] per unit id.
func _both(fake: FakeMain, seen: Dictionary, h: int, att: GameUnit, targets: Array, skip: Array = []) -> Array:
	CoreActivation._once_seen = seen
	fake.spent = {}
	CoreActivation.land_late_once_records(fake, h, att, targets, skip)
	var core := CoreActivation.rules_core()
	var picks := {}
	for id in fake._solo_spell_mods:
		var recs: Array = fake._solo_spell_mods[id]
		var known: Array = (seen["mods"] as Dictionary).get(id, [])
		var ids: PackedInt64Array = core.late_once_ids(h, int(seen["h"]), known, recs, recs.map(CoreActivation.rec_sig), skip)
		var late: Array = []
		for i in ids:
			late.append(recs[i])
		if not late.is_empty():
			picks[id] = late
	return [fake.spent, picks]


func test_core_pick_matches_the_live_landing() -> void:
	var att: GameUnit = auto_free(GameUnit.new())
	var host: GameUnit = auto_free(GameUnit.new())
	var foe: GameUnit = auto_free(GameUnit.new())
	att.unit_properties["attached_to"] = host
	var fake := FakeMain.new()
	var mark := _rec("Shred Mark", {"grants_rule": "Shred"})
	var ward := _rec("Ward", {"def_mod": 1})
	var cast := _rec("Bolt Hex", {"hit_mod": -1})
	var aura := _rec("Aura", {"duration": "round"})
	fake._solo_spell_mods = {att.get_instance_id(): [ward, mark], host.get_instance_id(): [mark], foe.get_instance_id(): [ward, cast]}
	var seen := {"h": 7, "mods": CoreActivation._once_sigs(fake)}
	# After the capture: a second equal Mark (duplicate), a reordered list, a cast's record, a non-once aura, and a late copy with granted_to.
	fake._solo_spell_mods[att.get_instance_id()] = [mark, ward, mark.merged({"granted_to": [1]}), aura]
	fake._solo_spell_mods[host.get_instance_id()] = [mark, ward]
	fake._solo_spell_mods[foe.get_instance_id()] = [cast, ward, cast, mark]
	var r := _both(fake, seen, 7, att, [foe], ["Bolt Hex"])
	assert_dict(r[0]).is_equal(r[1])
	assert_int((r[1] as Dictionary).size()).is_equal(3)
	assert_array(r[1][att.get_instance_id()]).has_size(1)
	assert_array(r[1][foe.get_instance_id()]).is_equal([mark])
	# Empty capture: every once record is late on both sides.
	r = _both(fake, {"h": 7, "mods": {}}, 7, att, [foe])
	assert_dict(r[0]).is_equal(r[1])
	assert_array(r[1][foe.get_instance_id()]).has_size(4)
	# Stale handle and no handle: nothing on both sides.
	for hs in [[8, 7], [0, 0]]:
		r = _both(fake, {"h": hs[1], "mods": {}}, hs[0], att, [foe])
		assert_dict(r[0]).is_empty()
		assert_dict(r[1]).is_empty()
