extends GdUnitTestSuite
## Witness for the charge band door (`CoreActivation.charge_band_vs` -> `NmlCore.charge_vs_board`): the table's own charge
## fold against a target, frozen below as it stood before the door replaced it (SoloController.rapid_charge_reach_bonus_in,
## melee_shroud_charge_in, _shroud_gone), must give the same Rapid Charge inches and the same charge band as the door at the
## live rules epoch: chargers of the books that print Rapid Charge, targets plain and carrying every Melee/Ranged Shrouding
## family entry of their book (one and three models), no grant / a Mark (scope "melee") / a spell debuff (World of Pain, no
## scope), the target unmoved, moved last round or moved this round, bands 6", 7.5", 12" and 16".

const IN2M := 0.0254
const PLANT := 0.0   # a non-zero value shifts the frozen Rapid Charge read: the witness must turn red
const CHARGERS := [["aof", "dark_elves"], ["gff", "city_runners"], ["gf", "battle_brothers"], ["aofs", "dark_elves"]]
var _epoch0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	SoloController.fast_planner = false


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0


static func _rapid_frozen(unit: GameUnit, target: GameUnit) -> float:
	if unit == null or target == null:
		return 0.0
	var records: Array = target.unit_properties.get("spell_records", [])
	if not AiSpell.attacker_grants_from_target(records).has("Rapid Charge"):
		return 0.0
	var system := RulesRegistry.system_of_unit(unit)
	var faction := RulesRegistry.faction_of_unit(unit)
	return float(RulesRegistry.lookup(system, faction, "Rapid Charge").get("params", {}).get("rush_mod", 0)) + PLANT


static func _shroud_gone_frozen(target: GameUnit, params: Dictionary, round_now: int) -> bool:
	return round_now >= 0 and AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_110_EDITION_361 and bool(params.get("unmoved", false)) \
		and int(target.unit_properties.get("act_moved_round", -1)) == round_now


static func _shroud_frozen(rush_in: float, target: GameUnit, round_now := -1) -> float:
	if target == null:
		return rush_in
	if CoreActivation.rules_core().ev_rule_on_family(AiEv.rules_view(target), "Melee Shrouding", AiActRecorder.rules_epoch) \
			and not _shroud_gone_frozen(target, RulesRegistry.lookup(
			RulesRegistry.system_of_unit(target), RulesRegistry.faction_of_unit(target), "Melee Shrouding").get("params", {}), round_now):
		return CoreActivation.rules_core().combat_shrouded_reach(rush_in,
			float(RulesRegistry.unit_param(target, "Melee Shrouding", "move_penalty_in", CoreActivation.rules_core().combat_shroud_charge_penalty_in())),
			float(RulesRegistry.unit_param(target, "Melee Shrouding", "floor_in", CoreActivation.rules_core().combat_shroud_floor_in())))
	for prim in ["Melee Shrouding", "Ranged Shrouding"]:
		for e in RulesRegistry.unit_rules_of_primitive(target, prim):
			var ed := e as Dictionary
			var n := str(ed["name"])
			if n == "Melee Shrouding" or n == "Ranged Shrouding" or not CoreActivation.rules_core().ev_rule_on_all(AiEv.rules_view(target), n):
				continue
			var sp: Dictionary = ed.get("params", {})
			var pen := float(sp.get("move_penalty_in", sp.get("melee_move_penalty_in", 0.0)))
			if pen <= 0.0 or _shroud_gone_frozen(target, sp, round_now):
				continue
			return CoreActivation.rules_core().combat_shrouded_reach(rush_in, pen,
				float(sp.get("melee_floor_in", sp.get("floor_in", CoreActivation.rules_core().combat_shroud_floor_in()))))
	return rush_in


func _unit(pid: int, uid: String, system: String, faction: String, rules: Array, x_in: float, models := 1) -> GameUnit:
	var unit := GameUnit.new()
	unit.unit_id = uid
	unit.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": rules,
		"game_system": system, "faction_folder": faction, "base_is_oval": false, "base_width_mm": 32, "base_depth_mm": 32,
		"base_size_round": 32}
	for k in models:
		var model := ModelInstance.new()
		model.is_alive = true
		model.unit = unit
		var node := Node3D.new()
		add_child(node)
		node.global_position = Vector3(x_in * IN2M, 0, 1.5 * k * IN2M)
		model.node = node
		unit.models.append(model)
	var source := OPRApiClient.OPRUnit.new()
	var weapon := OPRApiClient.OPRWeapon.new()
	weapon.name = "CCW"
	weapon.range_value = 0
	weapon.attacks = 3
	weapon.count = 1
	source.weapons.append(weapon)
	unit.source_type = "opr"
	unit.source_data = source
	return unit


func _shroud_family(system: String, faction: String) -> Array:
	var m := RulesRegistry.map_for(system)
	var out: Array = []
	for scope in [m.get("common", {}), (m.get("factions", {}) as Dictionary).get(faction, {})]:
		for n in (scope as Dictionary):
			var e: Variant = scope[n]
			if e is Dictionary and ["Melee Shrouding", "Ranged Shrouding"].has(str((e as Dictionary).get("primitive", ""))) \
					and not out.has(str(n)):
				out.append(str(n))
	return out


## GF Dark Brothers 3.6.1, Melee Shrouding and Darkborn. Before epoch 110
## Enhanced Darkborn had a distinct charge penalty, so the order is observable.
func test_capture_preserves_shroud_priority_joined_carriers_and_the_floor() -> void:
	for row: Array in [
		[109, ["Enhanced Darkborn", "Darkborn"], false, [4.0, 6.0], 8.0],
		[109, ["Darkborn", "Enhanced Darkborn"], false, [2.0, 6.0], 10.0],
		[109, ["Enhanced Darkborn", "Darkborn", "Melee Shrouding"], false, [2.0, 6.0], 10.0],
		[_epoch0, [{"name": "Darkborn"}], false, [2.0, 6.0], 10.0],
		[_epoch0, ["Melee Shrouding"], true, [2.0, 6.0], 10.0],
		# Two Darkborn carriers and a joined hero without the rule.
		[143, ["Darkborn"], true, [], 12.0],
		[152, ["Darkborn"], true, [], 12.0],
		[153, ["Darkborn"], true, [2.0, 6.0], 10.0],
		[153, ["Enhanced Darkborn"], true, [], 12.0],
		# Release pin (rules epoch 153): the live recorder epoch ships the Darkborn majority.
		[_epoch0, ["Darkborn"], true, [2.0, 6.0], 10.0],
		[_epoch0, ["Ranged Shrouding"], false, [], 12.0],
	]:
		AiActRecorder.rules_epoch = row[0]
		var army: OPRArmyManager = auto_free(OPRArmyManager.new())
		var sc: SoloController = auto_free(SoloController.new())
		add_child(sc)
		var charger := _unit(2, "c", "gf", "dark_brothers", [], 0.0)
		var target := _unit(1, "t", "gf", "dark_brothers", row[1], 12.0, 2)
		if row[2]:
			var hero := _unit(1, "h", "gf", "dark_brothers", ["Hero"], 13.5)
			target.unit_properties["attached_heroes"] = [hero]
			hero.unit_properties["attached_to"] = target
			army.game_units[hero.unit_id] = hero
		army.game_units[charger.unit_id] = charger
		army.game_units[target.unit_id] = target
		army.current_round = 2
		sc.setup(army, null, null, 1, 2)
		var d := CoreActivation.charge_band_vs(sc, charger, target, 12.0)
		assert_array(d["shroud"]).override_failure_message(str([row, d])).is_equal(row[3])
		assert_float(float(d["charge_band"])).is_equal(row[4])
		if row[2] and row[1] == ["Darkborn"]:
			var shot := CoreActivation.shoot_reach(sc, charger, target, 12.0)
			assert_float(float(shot["reach_in"])).override_failure_message(str([row, shot])).is_equal(8.0 if row[0] >= 153 else 12.0)
			assert_str(str(shot["shroud"])).is_equal("Darkborn" if row[0] >= 153 else "")
		var short := CoreActivation.charge_band_vs(sc, charger, target, 7.0)
		assert_float(float(short["charge_band"])).is_equal(7.0 if row[3].is_empty() else 6.0)
		for u: GameUnit in army.game_units.values():
			for mi in u.models:
				mi.node.queue_free()
			u.unit_properties.erase("attached_to")
			u.unit_properties.erase("attached_heroes")


func test_the_door_answers_the_frozen_table_fold() -> void:
	var calls := 0
	var diffs := 0
	var shrouded := 0
	var granted := 0
	for ctx: Array in CHARGERS:
		var target_rules: Array = [[]]
		for n in _shroud_family(ctx[0], ctx[1]):
			target_rules.append([n])
		var units: Array = [_unit(2, "c0", ctx[0], ctx[1], [], 0.0)]
		for j in target_rules.size():
			units.append(_unit(1, "t%d" % j, ctx[0], ctx[1], target_rules[j], 40.0 + 3.0 * j))
			units.append(_unit(1, "m%d" % j, ctx[0], ctx[1], target_rules[j], 80.0 + 3.0 * j, 3))
		var army: OPRArmyManager = auto_free(OPRArmyManager.new())
		for u in units:
			army.game_units[(u as GameUnit).unit_id] = u
		army.current_round = 2
		var sc: SoloController = auto_free(SoloController.new())
		add_child(sc)
		sc.setup(army, null, null, 1, 2)
		var cu: GameUnit = units[0]
		for ti in range(1, units.size()):
			var tgt: GameUnit = units[ti]
			for mark in ["none", "melee", ""]:
				tgt.unit_properties["spell_records"] = [{"spell": "Rapid Charge Mark" if mark == "melee" else "World of Pain",
					"hit_mod": 0, "def_mod": 0, "casting_mod": 0, "morale_mod": 0, "range_in": 0, "advance_in": 0, "rush_in": 0,
					"grants_rule": "Rapid Charge", "scope": mark, "beneficiary": "attackers", "duration": "once",
					"no_live_grant": true}] if mark != "none" else []
				for moved in [-1, 1, 2]:
					if moved < 0:
						tgt.unit_properties.erase("act_moved_round")
					else:
						tgt.unit_properties["act_moved_round"] = moved
					var rapid := _rapid_frozen(cu, tgt)
					for band in [6.0, 7.5, 12.0, 16.0]:
						var d := CoreActivation.charge_band_vs(sc, cu, tgt, band)
						var want := _shroud_frozen(band + rapid, tgt, army.current_round)
						calls += 1
						if want < band + rapid:
							shrouded += 1
						if rapid > 0.0:
							granted += 1
						if float(d["rapid_mark_in"]) != rapid or float(d["charge_band"]) != want:
							diffs += 1
							if diffs <= 10:
								print("CHARGE-BAND WITNESS DIFF %s/%s t=%s models=%d mark=%s moved=%d band=%.1f table=(%.1f, %.1f) door=(%.1f, %.1f)" % [
									ctx[0], ctx[1], str(tgt.get_special_rules()), tgt.models.size(), mark, moved, band, rapid, want,
									float(d["rapid_mark_in"]), float(d["charge_band"])])
		for u in units:
			for mi in (u as GameUnit).models:
				(mi as ModelInstance).node.queue_free()
	print("CHARGE-BAND WITNESS calls=%d shrouded=%d granted=%d diffs=%d" % [calls, shrouded, granted, diffs])
	assert_int(diffs).override_failure_message("the door left the table's charge fold in %d of %d cases" % [diffs, calls]).is_equal(0)
	assert_int(shrouded).override_failure_message("no shrouded case: the witness cannot fail on Melee Shrouding").is_greater(0)
	assert_int(granted).override_failure_message("no granted case: the witness cannot fail on Rapid Charge").is_greater(0)
