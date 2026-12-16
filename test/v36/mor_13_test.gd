extends GdUnitTestSuite
## Rules 3.6 wave, row MOR-13 (lead ruling D-SPELL-LOS): the friendly casters that boost a cast and the
## enemy casters that resist it count within 18" of the caster, whether the caster's unit sees them or
## not. Rules 3.5 (the frozen EPOCH_72 leg) still asked for a line of sight; those cases stay as
## `_at_epoch_72` controls. The pool builder is SoloController._aura_casters, read here on a bare
## controller (the test/solo_shaken_caster_support_test.gd fixture style, no scene boot) whose sight
## checker sees nobody. The battle-log lines are proven end to end in
## test/e2e/e2e_no_tick_online_cast_test.gd, next to their own `_at_epoch_72` pins.

const INCH_M := 0.0254

var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests: restore
	RulesRegistry.reset_cache()


func _unit(pid: int, uid: String, x_in: float) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": ["Caster(2)"]}
	var m := ModelInstance.new()
	m.is_alive = true
	var n: Node3D = auto_free(Node3D.new())
	add_child(n)
	n.global_position = Vector3(x_in * INCH_M, 0, 0)
	m.node = n
	u.models.append(m)
	u.initialize_caster_points()
	return u


## A caster of P2 at the origin, a friendly caster of P2 east (10" by default) and an enemy caster of P1 10" west, both
## holding tokens. The sight checker answers "no" for every pair: a wall between all.
func _hidden_table(distance_in := 10.0) -> Dictionary:
	var caster := _unit(2, "caster", 0.0)
	var helper := _unit(2, "helper", distance_in)
	var foe := _unit(1, "foe", -10.0)
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {caster.unit_id: caster, helper.unit_id: helper, foe.unit_id: foe}
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	solo.unit_los_checker = func(_a: GameUnit, _b: GameUnit) -> bool: return false
	return {"solo": solo, "caster": caster}


## The unit ids of `slot`'s casters in the caster's boost (own slot) or resist (enemy slot) pool.
func _pool_ids(table: Dictionary, slot: int) -> Array:
	var ids: Array = []
	for h in (table["solo"] as SoloController)._aura_casters(slot, table["caster"], table["caster"]):
		ids.append(((h as Dictionary)["unit"] as GameUnit).unit_id)
	return ids


# Controls first: see the declaration-order note in test/solo_shaken_caster_support_test.gd.
func test_a_hidden_friendly_caster_stays_out_of_the_boost_pool_at_epoch_72() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var ids := _pool_ids(_hidden_table(), 2)
	assert_array(ids).override_failure_message("rules 3.5 needs a line of sight, the hidden helper joined: %s" % str(ids)) \
		.not_contains(["helper"])


func test_a_hidden_enemy_caster_stays_out_of_the_resist_pool_at_epoch_72() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var ids := _pool_ids(_hidden_table(), 1)
	assert_array(ids).override_failure_message("rules 3.5 needs a line of sight, the hidden foe joined: %s" % str(ids)) \
		.not_contains(["foe"])


func test_a_hidden_friendly_caster_joins_the_boost_pool_at_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var ids := _pool_ids(_hidden_table(), 2)
	assert_array(ids).override_failure_message("rules 3.6: a friendly caster 10\" away boosts unseen, pool: %s" % str(ids)) \
		.contains(["helper"])


func test_a_hidden_enemy_caster_joins_the_resist_pool_at_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var ids := _pool_ids(_hidden_table(), 1)
	assert_array(ids).override_failure_message("rules 3.6: an enemy caster 10\" away resists unseen, pool: %s" % str(ids)) \
		.contains(["foe"])


func test_missing_caster_keys_use_the_core_target_and_inclusive_reach() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var params: Dictionary = RulesRegistry.lookup("gf", "", "Caster")["params"]
	params.erase("cast_target")
	params.erase("aura_in")
	var table := _hidden_table(18.0)
	var solo: SoloController = table["solo"]
	assert_int(solo.caster_cast_target(table["caster"], true)).is_equal(4)
	assert_array(_pool_ids(table, 2)).contains(["helper"])
	assert_array(_pool_ids(_hidden_table(18.01), 2)).is_empty()


func test_caster_overrides_win_before_the_clamp_and_sight_check() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var params: Dictionary = RulesRegistry.lookup("gf", "", "Caster")["params"]
	params["cast_target"] = 5
	params["aura_in"] = 9.0
	var table := _hidden_table(9.0)
	var solo: SoloController = table["solo"]
	assert_int(solo.caster_cast_target(table["caster"], true)).is_equal(5)
	assert_int(SoloController.caster_casting_net(table["caster"], 7)["target"]).is_equal(2)
	assert_array(_pool_ids(table, 2)).contains(["helper"])
	assert_array(_pool_ids(_hidden_table(9.01), 2)).is_empty()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_array(_pool_ids(table, 2)).is_empty()
	assert_int(solo.caster_cast_target(table["caster"], true)).is_equal(4)


func test_lending_indices_match_the_table_for_both_sides_and_sight_epochs() -> void:
	var core: Object = AiEv.core
	assert_bool(core.has_method("spell_lenders")).is_true()
	if not core.has_method("spell_lenders"):
		return
	var table := _hidden_table()
	var solo: SoloController = table.solo
	var caster: GameUnit = table.caster
	var hero := _unit(2, "hero", 4)
	hero.casts_current = 1
	EquipmentDistributor.attach_hero_to_unit(hero, caster)
	var empty := _unit(2, "empty", 1)
	empty.casts_current = 0
	var cell := _unit(2, "cell", 10)
	var shaken := _unit(2, "shaken", 8)
	var dual := _unit(2, "dual", 18)
	for u in [cell, shaken, dual]:
		u.unit_properties.special_rules = ["Spell Accumulator(2)"]
	dual.unit_properties.special_rules.append("Caster(2)")
	shaken.is_shaken = true
	dual.is_shaken = true
	for u in [hero, empty, cell, shaken, dual]:
		solo.army_manager.game_units[u.unit_id] = u
	for epoch in [AiActRecorder.EPOCH_72_PLAYTEST_RULES, AiActRecorder.EPOCH_73_V36]:
		AiActRecorder.rules_epoch = epoch
		for side in [1, 2]:
			var rows := []
			var members := []
			for host in solo.army_manager.get_game_units_for_player(side):
				for u in [host] + host.get_attached_heroes():
					var d := MoveIntent.distance_inches(solo.unit_centre(caster), solo.unit_centre(u))
					members.append(u)
					rows.append({"id": u.get_instance_id(), "tokens": u.casts_current, "d": d,
						"live": true, "host_live": true, "held": false, "same": host == caster,
						"caster": u.is_caster(), "battery": u.has_special_rule("Spell Accumulator"),
						"blocked": u.is_shaken})
			var hidden := func(_i: int) -> bool: return false
			var indices: PackedInt64Array = core.spell_lenders(
				rows, caster.get_instance_id(), 18.0, epoch, hidden)
			var answer := []
			for i in indices:
				answer.append({"unit": members[i], "tokens": rows[i].tokens, "d": rows[i].d})
			assert_array(answer).is_equal(solo._aura_casters(side, caster, caster))
			if side == 2:
				var ids := answer.map(func(r: Dictionary): return r.unit.unit_id)
				assert_array(ids).is_equal(["hero"] if epoch == AiActRecorder.EPOCH_72_PLAYTEST_RULES \
					else ["hero", "helper", "cell", "dual"])
	caster.unit_properties.erase("attached_heroes")
	hero.unit_properties.erase("attached_to")


func test_nearest_first_draw_keeps_equal_distance_members_in_roster_order() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var table := _hidden_table()
	var solo: SoloController = table.solo
	var near := _unit(2, "near", 5)
	near.casts_current = 1
	var held := _unit(2, "held", 1)
	held.unit_properties.ambush_reserve = true
	var cell := _unit(2, "cell", 12.01)
	cell.unit_properties.special_rules = ["Spell Accumulator(2)"]
	for u in [_unit(2, "tie", -10), near, held, cell]:
		solo.army_manager.game_units[u.unit_id] = u
	var pool := solo._aura_casters(2, table.caster, table.caster)
	var paid := SoloController._draw_aura_tokens(pool, 4)
	var balance := func(row): return [row.unit.unit_id, row.tokens]
	assert_array(pool.map(balance)).is_equal([["near", 1], ["helper", 2], ["tie", 2]])
	assert_array(paid.map(balance)).is_equal([["near", 1], ["helper", 2], ["tie", 1]])
