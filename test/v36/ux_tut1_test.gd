extends GdUnitTestSuite
## UX-TUT1: the tutorial practice armies and the arena lists carry rules 3.6 names only.
## Every name below is a 3.5 unit, weapon, rule or item name that 3.6 dropped, renamed, or kept with a
## new meaning, and that the 3.6 Battle Brothers and Robot Legions books do not carry (checked name by
## name against both books and the common rules). Names only.

const FILES := [
	"res://assets/tutorial/tutorial_army_p1.json",
	"res://assets/tutorial/tutorial_army_p2.json",
	"res://assets/tutorial/tutorial_army_caster.json",
	"res://assets/arena_lists/p1_2000.json",
	"res://assets/arena_lists/p1_3000.json",
	"res://assets/arena_lists/p2_2000.json",
	"res://assets/arena_lists/p2_3000.json",
]

const DENIED := [
	"Atom-Caster", "CCW", "Courage Aura", "D-Mark", "Destructive", "Exterminator Cannon", "Gauss Rifle",
	"Heavy CCW", "Heavy Gauss Cannon", "Jetpacks", "Lacerate", "Master Heavy Rifle", "Mobile Artillery",
	"Piercing Assault", "Piercing Assault Aura", "Re-Position Artillery", "Reaper Rifle", "Self-Repair Boost",
	"Self-Repair Boost Buff", "Shielded", "Storm Rifle", "Unique", "Versatile Attack", "Void Blade",
]


## Every String under a "name" key anywhere in the list: units, weapons, rules, items, upgrade gains.
static func _names(node: Variant, out: Dictionary) -> void:
	if node is Dictionary:
		if node.get("name") is String:
			out[node["name"]] = true
		for value in node.values():
			_names(value, out)
	elif node is Array:
		for value in node:
			_names(value, out)


func test_lists_load_and_carry_names() -> void:
	for path in FILES:
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		assert_bool(data is Dictionary).override_failure_message("%s does not parse" % path).is_true()
		var found := {}
		_names(data, found)
		assert_bool(found.has("Battle Brothers") or found.has("Warriors")) \
			.override_failure_message("%s: no core unit name found, the walker sees nothing" % path).is_true()


func test_no_list_carries_a_name_rules_3_6_removed_or_reused() -> void:
	var hits: Array[String] = []
	for path in FILES:
		var found := {}
		_names(JSON.parse_string(FileAccess.get_file_as_string(path)), found)
		for denied in DENIED:
			if found.has(denied):
				hits.append("%s: %s" % [path.get_file(), denied])
	assert_array(hits).override_failure_message("3.5-only names in the lists:\n" + "\n".join(hits)).is_empty()


func test_practice_armies_import_with_current_bases_and_paid_choices() -> void:
	var client: OPRApiClient = auto_free(OPRApiClient.new())
	var prices := {"Battle Brothers": 130, "Destroyers": 215, "Master Brother": 80,
		"Warriors": 80, "Robot Lord": 70, "Snipers": 90, "Heavy Annihilator": 190, "Guardians": 95}
	var extras := {"p1": [20, 20, 20], "caster": [20, 40], "p2": [30, 5, 35, 40]}
	for variant in ["p1", "caster", "p2"]:
		var path := "res://assets/tutorial/tutorial_army_%s.json" % variant
		var text := FileAccess.get_file_as_string(path)
		var data: Dictionary = JSON.parse_string(text)
		var army := client.build_army_offline(data)
		assert_int(army.points).is_equal(875)
		assert_int(army.units.size()).is_equal(data.units.size() - 2)
		assert_bool(text.contains("Anti-Cover")).is_false()
		assert_bool(text.contains("Ignores Cover")).is_true()
		var costs: Array = []
		var total := 0
		for unit: Dictionary in data.units:
			assert_int(int(unit.cost)).is_equal(prices[unit.name])
			total += int(unit.cost)
			for choice: Dictionary in unit.selectedUpgrades:
				var rows: Array = choice.option.costs.filter(func(row): return row.unitId == unit.id)
				assert_array(rows).has_size(1)
				if rows.size() == 1:
					total += int(rows[0].cost)
					costs.append(int(rows[0].cost))
			if unit.name == "Snipers":
				assert_array(unit.selectedUpgrades).has_size(1)
				assert_str(unit.weapons[0].name).is_equal("Spark-Sniper Carbine")
				assert_str(unit.loadout[0].name).is_equal("Reaper Sniper Rifle")
				assert_int(int(unit.loadout[0].count)).is_equal(3)
		assert_array(costs).is_equal(extras[variant])
		assert_int(total).is_equal(army.points)
		for unit in army.units:
			assert_str(unit.selection_id).is_not_empty()
			if unit.combined:
				assert_int(unit.size).is_equal(10)
			if unit.name == "Robot Lord":
				assert_bool(army.units.any(func(host): return host.selection_id == unit.join_to_unit)).is_true()


func test_practice_loadouts_and_join_survive_table_serialization() -> void:
	var client: OPRApiClient = auto_free(OPRApiClient.new())
	for variant in ["p1", "caster", "p2"]:
		var path := "res://assets/tutorial/tutorial_army_%s.json" % variant
		var army := client.build_army_offline(JSON.parse_string(FileAccess.get_file_as_string(path)))
		var by_unit := {}
		for unit in army.units:
			var nodes: Array[Node3D] = []
			for i in unit.size:
				nodes.append(auto_free(Node3D.new()))
			by_unit[unit] = EquipmentDistributor.create_from_opr_unit(unit, nodes)
		assert_array(OPRArmyManager.attach_joined_heroes_of(army.units, by_unit)).is_empty()
		var save: SaveManager = auto_free(SaveManager.new())
		save.army_manager = auto_free(OPRArmyManager.new())
		for original: GameUnit in by_unit.values():
			var restored := GameUnit.from_dict(JSON.parse_string(JSON.stringify(original.to_dict())))
			save.army_manager.game_units[restored.unit_id] = restored
			assert_int(restored.models.size()).is_equal(original.models.size())
			assert_that(restored.source_data.to_dict()).is_equal(original.source_data.to_dict())
		save._restore_hero_attachments_after_load()
		for restored: GameUnit in save.army_manager.get_all_game_units():
			if restored.get_name() == "Robot Lord":
				var host: GameUnit = restored.get_attached_to()
				assert_object(host).is_not_null()
				if host != null:
					assert_array(host.get_attached_heroes()).contains([restored])
			if restored.get_name() == "Master Brother":
				assert_int(restored.casts_per_round).is_equal(2 if variant == "caster" else 0)
