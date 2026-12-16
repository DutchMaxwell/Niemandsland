extends GdUnitTestSuite
## GF v3.6.1 p.2 Caster and High Elf Fleets, Caster Group.
## Record the member ids at planning entry, before a planner choice can draw a die.


class Planner extends SoloController:
	func _plan_member_cast(_unit: GameUnit, member: GameUnit, _hold: Array = []) -> Dictionary:
		return {"id": member.unit_id}


class Table extends "res://scripts/main.gd":
	pass


class Probe:
	func caster_rule_active(_caster, _group, _empty, _live_caster, _live_group): return false
	func cast_sides(_owner, _solo, _human, _ai, _slots): return {"own": 9, "foes": [8]}


func _unit(id: String, slot: int, rules: Array = []) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = id
	u.unit_properties = {"player_id": slot, "game_system": "gf", "faction_folder": "high_elf_fleets", "special_rules": rules}
	var model := ModelInstance.new()
	model.is_alive = true
	u.models.append(model)
	return u


func test_planning_checks_the_members_own_book_and_skips_a_dead_carrier() -> void:
	var planner: Planner = auto_free(Planner.new())
	planner.army_manager = auto_free(OPRArmyManager.new())
	var group := _unit("pool", 2, [{"name": "Caster Group"}])
	var hero := _unit("seer", 2, ["Caster(1)"])
	EquipmentDistributor.attach_hero_to_unit(hero, group)
	assert_array(planner._plan_casts(group)).is_equal([{"id": "pool"}, {"id": "seer"}])
	hero.models[0].is_alive = false
	assert_array(planner._plan_casts(group)).is_equal([{"id": "pool"}])
	group.unit_properties.faction_folder = "battle_brothers"
	assert_array(planner._plan_casts(group)).is_empty()
	hero.unit_properties.erase("attached_to")


func test_local_opponents_are_sorted_and_solo_only_falls_back_for_an_unowned_caster() -> void:
	var table: Table = auto_free(Table.new())
	table.opr_army_manager = auto_free(OPRArmyManager.new())
	var caster := _unit("caster", 2)
	for slot in [4, 2, 1, 4, 0]:
		var id := str(table.opr_army_manager.game_units.size())
		table.opr_army_manager.game_units[id] = _unit(id, slot)
	assert_dict(table._solo_cast_sides(caster)).is_equal({"own": 2, "foes": [1, 4]})
	table.solo_controller = auto_free(Planner.new())
	table.solo_controller.ai_slot = 3
	table.solo_ai_slots = {3: true}
	assert_dict(table._solo_cast_sides(caster)).is_equal({"own": 2, "foes": [3]})
	caster.unit_properties.erase("player_id")
	assert_dict(table._solo_cast_sides(caster)).is_equal({"own": 1, "foes": [3]})


func test_the_table_takes_both_core_answers() -> void:
	var table: Table = auto_free(Table.new())
	table.opr_army_manager = auto_free(OPRArmyManager.new())
	var caster := _unit("pool", 2, ["Caster Group"])
	var real := AiEv.core
	AiEv.core = Probe.new()
	var allowed := SoloController._caster_rule_active(caster)
	var sides := table._solo_cast_sides(caster)
	AiEv.core = real
	assert_bool(allowed).is_false()
	assert_dict(sides).is_equal({"own": 9, "foes": [8]})
