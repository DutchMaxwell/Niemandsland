extends GdUnitTestSuite
## Plan step 25: the two skirmish games resolve a list's faction key from the book index without the network. Their
## books share the armyIds of their GF/AoF twins but carry their own book names, so `army_books_index.json` has its own
## gff and aofs sections (tools/army_books_index.py --merge --known-only). The fixture is our own made-up unit; only the
## armyId points at a real book.

const FIXTURE := "res://test/fixtures/card_list_gff_own_stats_400.json"


func test_a_gff_list_gets_its_faction_key_offline() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	var client := OPRApiClient.new()
	var army: OPRApiClient.OPRArmy = client.build_army_offline(data)
	client.free()
	assert_object(army).is_not_null()
	assert_str(army.game_system_abbrev).is_equal("gff")
	assert_str(army.faction_folder).is_equal("orc_marauders")


func test_both_skirmish_sections_resolve_and_a_missing_book_stays_empty() -> void:
	assert_str(str(OPRApiClient.book_index_entry("1wj1ysgxpuuz9bc7", "gff").get("faction_folder", ""))).is_equal("orc_marauders")
	assert_str(str(OPRApiClient.book_index_entry("0EXXlzFwAk3q1n5e", "aofs").get("faction_folder", ""))).is_equal("halflings")
	assert_dict(OPRApiClient.book_index_entry("no-such-book", "gff")).is_empty()


## Rules 3.6.1: every faction the two skirmish maps know has its book in the index, under the name the book carries today. A book
## that is missing leaves its army on the common rules, without a word, whenever Army Forge cannot be reached.
func test_every_skirmish_faction_has_its_book_in_the_index() -> void:
	var index := JSON.parse_string(FileAccess.get_file_as_string(OPRApiClient.ARMY_BOOKS_INDEX_PATH)) as Dictionary
	for system: String in ["gff", "aofs"]:
		var sections: Dictionary = RulesRegistry.map_for(system)["factions"]
		var without_book: Array = sections.keys()
		for book_id: String in index[system]:
			var folder := str(index[system][book_id]["faction_folder"])
			var section := folder if sections.has(folder) else SpellsRegistry.book_key(system, folder)
			assert_bool(sections.has(section)).override_failure_message("%s/%s leads to no faction section" % [system, folder]).is_true()
			without_book.erase(section)
		assert_array(without_book).override_failure_message("%s: %d factions without a book: %s" % [
			system, without_book.size(), ", ".join(without_book)]).is_empty()


## The player's side of it: a list of a renamed book and of one the index lacked, read with no network, find their faction rule.
func test_a_list_finds_its_faction_rule_without_the_network(system: String, book_id: String, rule: String, test_parameters := [
	["gff", "04z57ua0bwth37zh", "Changebound"],
	["gff", "qLonG2G2KzkRQoGf", "Cyber-Eyes"],
	["aofs", "Q59-nh6A1AhRBrLR", "Defensive Frenzy"],
	["aofs", "kQRIk8Zu_bQ58pnB", "Grounded Defense"],
]) -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	data["gameSystem"] = system
	data["units"][0]["armyId"] = book_id
	var client := OPRApiClient.new()
	var army: OPRApiClient.OPRArmy = client.build_army_offline(data)
	client.free()
	assert_dict(RulesRegistry.lookup(system, "", rule)).override_failure_message("%s is a common rule, it proves nothing" % rule).is_empty()
	assert_dict(RulesRegistry.lookup(system, army.faction_folder, rule)).override_failure_message(
		"%s: '%s' does not find %s" % [system, army.faction_folder, rule]).is_not_empty()


func test_the_snapshot_path_reads_a_gff_book() -> void:
	var dir := "user://skirmish_book_index_test"
	DirAccess.make_dir_recursive_absolute(dir.path_join("gff"))
	var f := FileAccess.open(dir.path_join("gff/1wj1ysgxpuuz9bc7.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": "Test Book"}))
	f.close()
	var before := OS.get_environment(OPRApiClient.SNAPSHOT_DIR_ENV)
	OS.set_environment(OPRApiClient.SNAPSHOT_DIR_ENV, ProjectSettings.globalize_path(dir))
	# the static read `_snapshot_book` makes, without its once-per-process pin (other suites share the process)
	var book: Dictionary = OPRApiClient._snapshot_json("gff/1wj1ysgxpuuz9bc7.json")
	OS.set_environment(OPRApiClient.SNAPSHOT_DIR_ENV, before)
	assert_str(str(book.get("name", ""))).is_equal("Test Book")
