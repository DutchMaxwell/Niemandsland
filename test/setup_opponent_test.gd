extends GdUnitTestSuite
## SetupOpponent, the model of step 04 "Who is at the table?": the lists of exactly the picked game system (ported
## from the AI Opponent dialog's suite), the largest bracket by default, the three labels, the fall to two players
## while Solo is off, and the choice that travels to the table.

const MANIFEST := {
	"orc_tribes": {"name": "Orc Tribes", "system": "gf", "lists": [
		{"points": 1000, "file": "orc_tribes_1000.json"}, {"points": 2000, "file": "orc_tribes_2000.json"}]},
	"aof_orc_tribes": {"name": "Orc Tribes", "system": "aof", "lists": [{"points": 1000, "file": "aof_orc_tribes_1000.json"}]},
	"alien_hives": {"name": "Alien Hives", "lists": [
		{"points": 3000, "file": "alien_hives_3000.json"}, {"points": 750, "file": "alien_hives_750.json"}]},
}


var _cleanup: Array = []


func after_test() -> void:
	ProjectSettings.set_setting(PendingOpponent.KEY, null)
	for path: String in _cleanup:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	_cleanup.clear()


class Lists extends "res://scripts/ai_lists.gd":
	var cdn: Dictionary = {}

	func fetch_text(rel_path: String) -> String:
		return str(cdn.get(rel_path, ""))


func _cache(name: String, text: String) -> String:
	var path := "%s/%s" % [AiLists.CACHE_DIR, name]
	DirAccess.make_dir_recursive_absolute(AiLists.CACHE_DIR)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	_cleanup.append(path)
	return path


func _lists() -> Node:
	return auto_free(Lists.new())


func _model(system: String = "gf", manifest: Dictionary = MANIFEST) -> SetupOpponent:
	var m := SetupOpponent.new()
	m.set_system(system)
	m.set_manifest(manifest)
	return m


func _names(m: SetupOpponent) -> Array:
	return m.factions().map(func(f: Array) -> String: return f[1])


func test_a_gf_table_is_offered_only_the_gf_lists() -> void:
	assert_array(_names(_model("gf"))).is_equal(["Alien Hives", "Orc Tribes"])


func test_an_aof_table_is_offered_only_the_aof_lists() -> void:
	assert_array(_names(_model("aof"))).is_equal(["Orc Tribes"])


func test_a_system_without_lists_falls_to_two_players() -> void:
	var m := _model("aof", {"alien_hives": MANIFEST["alien_hives"]})
	assert_bool(m.solo_available()).is_false()
	assert_str(m.who).is_equal("local")
	assert_str(m.off_line()).is_equal("No NACHTMAHR lists for %s yet." % GameSystem.label("aof"))


func test_the_largest_bracket_is_the_default() -> void:
	var m := _model()
	assert_str(m.faction).is_equal("alien_hives")
	assert_array(m.brackets()).is_equal([3000, 750])
	assert_int(m.bracket).is_equal(0)
	m.choose_faction("orc_tribes")
	assert_int(m.bracket).is_equal(1)


func test_a_system_change_keeps_the_faction_while_it_is_offered() -> void:
	var m := _model()
	m.choose_faction("orc_tribes")
	m.set_system("gf")
	assert_str(m.faction).is_equal("orc_tribes")
	m.set_system("aof")
	assert_str(m.faction).is_equal("aof_orc_tribes")
	m.set_system("gff")
	assert_str(m.who).is_equal("local")
	m.set_system("gf")
	assert_str(m.who).is_equal("solo")


func test_the_three_labels() -> void:
	var m := _model()
	assert_str(m.label()).is_equal("NACHTMAHR · Alien Hives · 3000")
	m.choose_who("local")
	assert_str(m.label()).is_equal("Two players, one screen")
	m.choose_who("online")
	assert_str(m.label()).is_equal("Online room")


func test_solo_is_off_while_loading_and_without_a_manifest() -> void:
	var m := SetupOpponent.new()
	m.loading = true
	m.set_system("gf")
	assert_str(m.off_line()).is_equal("Loading NACHTMAHR's lists ...")
	assert_str(m.who).is_equal("local")
	m.set_manifest({})
	assert_str(m.off_line()).is_equal("NACHTMAHR's lists need a connection the first time.")
	m.set_manifest(MANIFEST)
	assert_str(m.who).is_equal("solo")
	assert_str(m.off_line()).is_equal("")


func test_the_stored_choice() -> void:
	var m := _model()
	m.choose_bracket(1)
	m.choose_seat(1)
	m.commit()
	assert_dict(ProjectSettings.get_setting(PendingOpponent.KEY)).is_equal(
		{"who": "solo", "file": "alien_hives_750.json", "slot": 1, "label": "NACHTMAHR · Alien Hives · 750"})
	m.choose_who("local")
	m.commit()
	assert_dict(ProjectSettings.get_setting(PendingOpponent.KEY)).is_equal(
		{"who": "local", "label": "Two players, one screen"})


## Spec 97 (step 97.12): the setup remembers the opponent in the menu config (red before: no default_pick).
const CFG := "user://setup_opponent_test_menu.cfg"


func _clean_cfg() -> void:
	if FileAccess.file_exists(CFG):
		DirAccess.remove_absolute(CFG)


func test_the_pick_round_trips_and_keeps_the_other_menu_keys() -> void:
	_clean_cfg()
	assert_dict(SetupOpponent.default_pick(CFG)).is_equal({"who": "solo", "faction": "", "points": 0, "seat": 2})
	GameSystem.remember_pick("aof", CFG)
	var m := _model()
	m.choose_faction("orc_tribes")
	m.choose_seat(1)
	SetupOpponent.remember_pick(m.pick(), CFG)
	assert_dict(SetupOpponent.default_pick(CFG)).is_equal({"who": "solo", "faction": "orc_tribes", "points": 2000,
		"seat": 1})
	assert_str(GameSystem.default_pick(CFG)).is_equal("aof")
	var again := SetupOpponent.new()
	again.apply_pick(SetupOpponent.default_pick(CFG))
	again.set_system("gf")
	again.set_manifest(MANIFEST)
	assert_str(again.label()).is_equal("NACHTMAHR · Orc Tribes · 2000")
	assert_int(again.seat).is_equal(1)
	_clean_cfg()


func test_garbage_reads_as_the_defaults_and_a_lost_faction_falls_back() -> void:
	_clean_cfg()
	var cfg := ConfigFile.new()
	cfg.set_value("menu", "opponent_who", "robot")
	cfg.set_value("menu", "opponent_faction", "no_such_faction")
	cfg.set_value("menu", "opponent_points", "lots")
	cfg.set_value("menu", "opponent_seat", 7)
	cfg.save(CFG)
	var pick := SetupOpponent.default_pick(CFG)
	assert_dict(pick).is_equal({"who": "solo", "faction": "no_such_faction", "points": 0, "seat": 2})
	var m := SetupOpponent.new()
	m.apply_pick(pick)
	m.set_system("gf")
	m.set_manifest(MANIFEST)
	assert_str(m.faction).is_equal("alien_hives")
	assert_int(m.bracket).is_equal(0)
	_clean_cfg()


## E8: a stale cached manifest says so, Retry reloads it, and the picked faction/points stay when they still exist.
func test_a_stale_cached_manifest_says_so_and_retries_to_the_new_index() -> void:
	if FileAccess.file_exists("%s/_manifest.json" % AiLists.DIR):
		return
	var m: Variant = SetupOpponent.new()
	assert_bool(m.has_method("retry")).override_failure_message("no manifest retry").is_true()
	if not m.has_method("retry"):
		return
	_cache("_manifest.json", "{\"aof_goblins\": {\"name\": \"Goblins\", \"system\": \"aof\", \"lists\": []}}")
	var lists: Node = _lists()
	m.set_system("aofr")
	m.lists = lists
	m.set_manifest(await lists.manifest(), lists.manifest_cached)
	assert_bool(m.solo_available()).is_false()
	assert_str(m.off_line()).is_equal("NACHTMAHR's lists are from the last connection.")
	assert_bool(m.can_retry()).is_true()
	lists.cdn = {AiLists.CDN_PATH + "/_manifest.json": "{\"aofr_beastmen\": {\"name\": \"Beastmen\", \"system\": \"aofr\", \"lists\": [{\"points\": 1000, \"file\": \"aofr_beastmen_1000.json\"}, {\"points\": 2000, \"file\": \"aofr_beastmen_2000.json\"}]}}"}
	await m.retry()
	assert_bool(m.solo_available()).is_true()
	assert_str(m.label()).is_equal("NACHTMAHR · Beastmen · 2000")
	assert_str(m.off_line()).is_equal("")
	assert_bool(m.can_retry()).is_false()


func test_a_retry_keeps_the_pick_while_it_is_still_offered() -> void:
	if FileAccess.file_exists("%s/_manifest.json" % AiLists.DIR):
		return
	var m: Variant = SetupOpponent.new()
	if not m.has_method("retry"):
		return
	_cache("_manifest.json", "{\"aof_goblins\": {\"name\": \"Goblins\", \"system\": \"aof\", \"lists\": [{\"points\": 1000, \"file\": \"aof_goblins_1000.json\"}, {\"points\": 2000, \"file\": \"aof_goblins_2000.json\"}]}}")
	var lists: Node = _lists()
	m.set_system("aof")
	m.lists = lists
	m.set_manifest(await lists.manifest(), lists.manifest_cached)
	m.choose_faction("aof_goblins")
	m.choose_bracket(0)
	lists.cdn = {AiLists.CDN_PATH + "/_manifest.json": "{\"aof_goblins\": {\"name\": \"Goblins\", \"system\": \"aof\", \"lists\": [{\"points\": 1000, \"file\": \"aof_goblins_1000.json\"}]}, \"aof_orcs\": {\"name\": \"Orcs\", \"system\": \"aof\", \"lists\": [{\"points\": 2000, \"file\": \"aof_orcs_2000.json\"}]}}"}
	await m.retry()
	assert_str(m.faction).is_equal("aof_goblins")
	assert_int(m.bracket).is_equal(0)
	assert_str(m.label()).is_equal("NACHTMAHR · Goblins · 1000")
	assert_bool(m.can_retry()).is_false()


## Guards for the two right cases: a) fresh index on an empty cache, d) warm cache with no network.
func test_a_fresh_index_offers_the_systems_factions_and_points() -> void:
	if FileAccess.file_exists("%s/_manifest.json" % AiLists.DIR):
		return
	_cache("_manifest.json", "{}")
	var lists: Node = _lists()
	lists.cdn = {AiLists.CDN_PATH + "/_manifest.json": "{\"aofr_beastmen\": {\"name\": \"Beastmen\", \"system\": \"aofr\", \"lists\": [{\"points\": 1000, \"file\": \"aofr_beastmen_1000.json\"}, {\"points\": 2000, \"file\": \"aofr_beastmen_2000.json\"}, {\"points\": 3000, \"file\": \"aofr_beastmen_3000.json\"}]}}"}
	var m: Variant = SetupOpponent.new()
	if not m.has_method("retry"):
		return
	m.set_system("aofr")
	m.lists = lists
	m.set_manifest(await lists.manifest(), lists.manifest_cached)
	assert_array(_names(m)).is_equal(["Beastmen"])
	assert_array(m.brackets()).is_equal([1000, 2000, 3000])
	assert_str(m.label()).is_equal("NACHTMAHR · Beastmen · 3000")
	assert_str(m.off_line()).is_equal("")
	assert_bool(m.can_retry()).is_false()


func test_a_warm_cache_without_network_still_offers_the_systems_lists() -> void:
	if FileAccess.file_exists("%s/_manifest.json" % AiLists.DIR):
		return
	_cache("_manifest.json", "{\"aofr_beastmen\": {\"name\": \"Beastmen\", \"system\": \"aofr\", \"lists\": [{\"points\": 1000, \"file\": \"aofr_beastmen_1000.json\"}, {\"points\": 2000, \"file\": \"aofr_beastmen_2000.json\"}, {\"points\": 3000, \"file\": \"aofr_beastmen_3000.json\"}]}}")
	var lists: Node = _lists()
	var m: Variant = SetupOpponent.new()
	if not m.has_method("retry"):
		return
	m.set_system("aofr")
	m.lists = lists
	m.set_manifest(await lists.manifest(), lists.manifest_cached)
	assert_array(_names(m)).is_equal(["Beastmen"])
	assert_array(m.brackets()).is_equal([1000, 2000, 3000])
	assert_str(m.off_line()).is_equal("NACHTMAHR's lists are from the last connection.")
	assert_bool(m.can_retry()).is_true()
