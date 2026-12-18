extends GdUnitTestSuite
## NACHTMAHR's CDN list names carry the list generator's German strength word ("Orc Marauders kriegsherr 800pts").
## The game UI is English only: the table drops that word from the army name it shows, on a fresh list and on the
## tray of a save written before. A player's own list name is never touched.

## Called by name so the suite still parses on a table without the function (it then fails, it does not vanish).
func _shown(army_name: String) -> String:
	var lists: Node = auto_free(AiLists.new())
	return str(lists.call("display_army_name", army_name))


func test_the_german_strength_word_leaves_an_ai_list_name() -> void:
	assert_str(_shown("Orc Marauders kriegsherr 800pts")).is_equal("Orc Marauders 800pts")
	assert_str(_shown("Alien Hives Kriegsherr 1000pts")).is_equal("Alien Hives 1000pts")
	assert_str(_shown("Goblins rekrut 300pts")).is_equal("Goblins 300pts")
	assert_str(_shown("Ghostly Undead albtraum 1000pts")).is_equal("Ghostly Undead 1000pts")


func test_any_other_name_stays_as_written() -> void:
	for n: String in ["Battle Brothers", "Veteran Hunters 750pts", "My  spaced   list", ""]:
		assert_str(_shown(n)).is_equal(n)


func test_an_older_save_shows_the_english_name_on_the_tray() -> void:
	var save_manager := SaveManager.new()
	var army_manager := OPRArmyManager.new()
	var object_manager := ObjectManager.new()
	for n: Node in [object_manager, army_manager, save_manager]:
		add_child(n)
		auto_free(n)
	army_manager.object_manager = object_manager
	save_manager.army_manager = army_manager
	save_manager.object_manager = object_manager
	var unit := GameUnit.new()
	unit.unit_id = "ai_name_unit"
	unit.source_type = "opr"
	unit.unit_properties = {"name": "Synthetic Unit", "size": 1, "player_id": 2, "special_rules": []}
	save_manager._loaded_game_units[unit.unit_id] = {"game_unit": unit}
	save_manager.restore_army_trays_after_load({"2": "Orc Marauders kriegsherr 800pts"})
	var tray = army_manager.army_trays.get(2)
	assert_object(tray).is_not_null()
	assert_str(str(tray.get_meta("army_name", ""))).is_equal("Orc Marauders 800pts")
