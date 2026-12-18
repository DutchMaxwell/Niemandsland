extends GdUnitTestSuite
## The casting net is the rules core's (`NmlCore.casting_net` -> spell.rs `casting_net` / `cast_base_target`, the function the
## core's own cast reads through `sim::casting_net_of`). The AI's interference plan and its log line read it through
## `SoloController.caster_cast_target`, the foe's interference dialog through `caster_casting_net`.
## Each case pins the table's answer to fixed numbers AND to the core's door on the same records: run against the old
## GDScript arithmetic every case agrees (the two could not differ on these inputs), after the move the table only asks.

var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch   # the live epoch; restored, so no later suite reads a planted one


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch


func _unit(records: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "u%d" % records.size()
	u.unit_properties = {"player_id": 1, "name": "Caster", "special_rules": ["Caster(2)"], "spell_records": records,
		"game_system": "gf", "faction_folder": "battle_brothers"}
	return u


func _rec(mod: int, scope: String = "", duration: String = "round") -> Dictionary:
	return {"spell": "Casting Mod %+d" % mod, "hit_mod": 0, "def_mod": 0, "casting_mod": mod, "morale_mod": 0, "range_in": 0,
		"advance_in": 0, "rush_in": 0, "grants_rule": "", "scope": scope, "beneficiary": "", "duration": duration}


func _check(caster: GameUnit, conduit: int, net: int, target: int) -> void:
	var table := SoloController.caster_casting_net(caster, conduit)
	var chain: Array = [caster.unit_properties.get("spell_records", [])]
	if caster.get_attached_to() != null:
		chain.append((caster.get_attached_to() as GameUnit).unit_properties.get("spell_records", []))
	var core: Dictionary = CoreActivation.rules_core().casting_net(chain, 0, conduit, 4, _epoch)
	assert_int(int(table["net"])).is_equal(net)
	assert_int(int(table["target"])).is_equal(target)
	assert_int(int(core["net"])).is_equal(net)
	assert_int(int(core["target"])).is_equal(target)


func test_no_records_cast_on_four() -> void:
	_check(_unit([]), 0, 0, 4)


func test_a_casting_debuff_worsens_the_target() -> void:
	_check(_unit([_rec(-1)]), 0, -1, 5)


func test_the_joined_hosts_record_counts_and_cancels() -> void:
	var caster := _unit([_rec(-1, "", "once")])
	var host := _unit([_rec(1)])
	caster.unit_properties["attached_to"] = host
	_check(caster, 0, 0, 4)


func test_melee_and_charging_scoped_records_do_not_count() -> void:
	_check(_unit([_rec(-1, "melee"), _rec(-1, "charging"), _rec(1, "shooting")]), 0, 1, 3)


func test_the_conduit_mod_adds_and_the_target_stays_within_two_and_six() -> void:
	_check(_unit([_rec(-1)]), 1, 0, 4)
	_check(_unit([_rec(4)]), 3, 7, 2)
	_check(_unit([_rec(-5)]), 0, -5, 6)


func test_records_after_a_save_round_trip_count_alike() -> void:
	var saved: Array = JSON.parse_string(JSON.stringify([_rec(-1), _rec(2, "shooting")]))
	_check(_unit(saved), 0, 1, 3)
