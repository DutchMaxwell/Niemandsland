extends GdUnitTestSuite
## AiLists: NACHTMAHR's lists come from the bundle, the user cache and the ai_lists_v361/ CDN folder, in
## that order; a fetched file is cached; neither the cache nor the folder of an older game is ever read. The CDN fetch is a
## recorder stub: no network. Probe files are removed again after each test.

const PROBE_FILE := "_ai_lists_probe.json"
const OLD_CACHES := ["user://ai_lists_cache", "user://ai_lists_cache_v36"]   # 0.3.14; 0.3.15 to 0.3.17
const NEW_CACHE := "user://ai_lists_cache_v361"


## AiLists with the CDN answered from `cdn` (rel_path -> text) and every request recorded.
class Probe extends "res://scripts/ai_lists.gd":
	var fetched: Array = []
	var cdn: Dictionary = {}

	func fetch_text(rel_path: String) -> String:
		fetched.append(rel_path)
		return str(cdn.get(rel_path, ""))


var _wrote_manifest := false


func after_test() -> void:
	var paths: Array = (OLD_CACHES + [NEW_CACHE]).map(func(dir: String) -> String: return "%s/%s" % [dir, PROBE_FILE])
	if _wrote_manifest:
		paths.append("%s/_manifest.json" % NEW_CACHE)
	for p: String in paths:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	_wrote_manifest = false


func _write(dir: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open("%s/%s" % [dir, PROBE_FILE], FileAccess.WRITE)
	f.store_string(text)
	f.close()


func test_the_names_differ_from_those_of_an_older_game() -> void:
	assert_str(AiLists.CDN_PATH).is_equal("ai_lists_v361")
	assert_str(AiLists.CACHE_DIR).is_equal(NEW_CACHE)
	assert_str(AiLists.DIR).is_equal("res://assets/ai_lists")


func test_a_missing_list_is_fetched_from_the_folder_of_this_game() -> void:
	var probe: Node = auto_free(Probe.new())
	assert_str(await probe.list_text(PROBE_FILE)).is_equal("")
	assert_array(probe.fetched).is_equal(["ai_lists_v361/" + PROBE_FILE])
	assert_bool(FileAccess.file_exists("%s/%s" % [NEW_CACHE, PROBE_FILE])).is_false()


func test_a_fetched_list_is_cached_and_read_locally_next_time() -> void:
	var probe: Node = auto_free(Probe.new())
	probe.cdn = {"ai_lists_v361/" + PROBE_FILE: "from cdn"}
	assert_str(await probe.list_text(PROBE_FILE)).is_equal("from cdn")
	assert_str(FileAccess.get_file_as_string("%s/%s" % [NEW_CACHE, PROBE_FILE])).is_equal("from cdn")
	probe.cdn = {}
	assert_str(await probe.list_text(PROBE_FILE)).is_equal("from cdn")
	assert_int(probe.fetched.size()).is_equal(1)


func test_a_cached_list_is_read_before_the_cdn() -> void:
	var probe: Node = auto_free(Probe.new())
	_write(NEW_CACHE, "cached")
	assert_str(await probe.list_text(PROBE_FILE)).is_equal("cached")
	assert_array(probe.fetched).is_empty()


func test_the_cached_list_of_an_older_game_is_never_read(old_cache: String, test_parameters := [[OLD_CACHES[0]], [OLD_CACHES[1]]]) -> void:
	var probe: Node = auto_free(Probe.new())
	_write(old_cache, "old list")
	assert_str(probe.local_text(PROBE_FILE)).is_equal("")
	_write(NEW_CACHE, "new list")
	assert_str(probe.local_text(PROBE_FILE)).is_equal("new list")


func test_a_cache_write_lands_in_the_cache_of_this_game_only() -> void:
	var probe: Node = auto_free(Probe.new())
	probe.cache_write(PROBE_FILE, "new")
	assert_str(FileAccess.get_file_as_string("%s/%s" % [NEW_CACHE, PROBE_FILE])).is_equal("new")
	for old_cache: String in OLD_CACHES:
		assert_bool(FileAccess.file_exists("%s/%s" % [old_cache, PROBE_FILE])).is_false()


func test_the_manifest_is_fetched_from_the_folder_of_this_game_and_cached() -> void:
	if FileAccess.file_exists("%s/_manifest.json" % AiLists.DIR):
		return   # a dev bundle answers first; the order is proven on machines without it (CI)
	var probe: Node = auto_free(Probe.new())
	probe.cdn = {"ai_lists_v361/_manifest.json": "{\"orc_tribes\": {\"name\": \"Orc Tribes\"}}"}
	_wrote_manifest = true
	var m: Dictionary = await probe.manifest()
	assert_array(probe.fetched).is_equal(["ai_lists_v361/_manifest.json"])
	assert_str(str(m.get("orc_tribes", {}).get("name", ""))).is_equal("Orc Tribes")
	assert_bool(FileAccess.file_exists("%s/_manifest.json" % NEW_CACHE)).is_true()


func test_without_any_source_the_manifest_is_empty() -> void:
	if FileAccess.file_exists("%s/_manifest.json" % AiLists.DIR) \
			or FileAccess.file_exists("%s/_manifest.json" % NEW_CACHE):
		return   # a dev bundle or a real cache answers; the empty case is proven on a clean profile (CI)
	var probe: Node = auto_free(Probe.new())
	assert_dict(await probe.manifest()).is_empty()
	assert_array(probe.fetched).is_equal(["ai_lists_v361/_manifest.json"])


func _write_manifest(text: String) -> void:
	DirAccess.make_dir_recursive_absolute(NEW_CACHE)
	var f := FileAccess.open("%s/_manifest.json" % NEW_CACHE, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	_wrote_manifest = true


func test_a_failed_manifest_fetch_falls_back_to_the_cache_and_marks_it_cached() -> void:
	if FileAccess.file_exists("%s/_manifest.json" % AiLists.DIR):
		return   # a dev bundle answers first; the fallback is proven on machines without it (CI)
	_write_manifest("{\"aof_goblins\": {\"name\": \"Goblins\", \"system\": \"aof\", \"lists\": []}}")
	var probe: Node = auto_free(Probe.new())
	var m: Dictionary = await probe.manifest()
	assert_str(str(m.get("aof_goblins", {}).get("name", ""))).is_equal("Goblins")
	assert_bool(probe.get("manifest_cached") is bool).override_failure_message("no manifest_cached flag").is_true()
	assert_bool(probe.get("manifest_cached") == true).override_failure_message("cache fallback not marked").is_true()


func test_a_fresh_manifest_fetch_replaces_the_cached_index_and_clears_the_flag() -> void:
	if FileAccess.file_exists("%s/_manifest.json" % AiLists.DIR):
		return
	_write_manifest("{\"aof_goblins\": {\"name\": \"Goblins\", \"system\": \"aof\", \"lists\": []}}")
	var probe: Node = auto_free(Probe.new())
	await probe.manifest()
	probe.cdn = {"ai_lists_v361/_manifest.json":
		"{\"aofr_beastmen\": {\"name\": \"Beastmen\", \"system\": \"aofr\", \"lists\": []}}"}
	var m: Dictionary = await probe.manifest()
	assert_str(str(m.get("aofr_beastmen", {}).get("name", ""))).is_equal("Beastmen")
	assert_bool(probe.get("manifest_cached") is bool).override_failure_message("no manifest_cached flag").is_true()
	assert_bool(bool(probe.get("manifest_cached"))).override_failure_message("fresh fetch marked cached").is_false()
	assert_str(FileAccess.get_file_as_string("%s/_manifest.json" % NEW_CACHE)).contains("aofr_beastmen")
