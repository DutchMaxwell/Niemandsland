extends GdUnitTestSuite
## UX-AI-PATH (0.3.15): the table loads NACHTMAHR's lists through AiLists from the rules-3.6 CDN folder
## (ai_lists_v36/; the sources and caches themselves are test/ai_lists_test.gd; the system filter of the setup's
## step 04 is test/setup_opponent_test.gd).
## The CDN fetch is a recorder stub: no network. Probe files are removed again after each test.

const PROBE_FILE := "_ux_ai_path_probe.json"
const OLD_CACHE := "user://ai_lists_cache"
const NEW_CACHE := "user://ai_lists_cache_v36"


## Capture the table's toast and every requested CDN path. Only the probe file can use the local cache.
class Probe extends "res://scripts/main.gd":
	var toasts: Array = []

	func _solo_show_toast(text: String, _auto_hide_s: float = 0.0, _explain: bool = false) -> void:
		toasts.append(text)


class Lists extends AiLists:
	var fetched: Array = []

	func fetch_text(rel_path: String) -> String:
		fetched.append(rel_path)
		return ""

	func local_text(file: String) -> String:
		return super.local_text(file) if file == PROBE_FILE else ""


func after_test() -> void:
	for d: String in [OLD_CACHE, NEW_CACHE]:
		if FileAccess.file_exists("%s/%s" % [d, PROBE_FILE]):
			DirAccess.remove_absolute("%s/%s" % [d, PROBE_FILE])


func _try_list(probe: Probe, lists: Lists, file: String, list_label: String) -> void:
	probe._ai_lists = lists
	await probe._load_ai_opponent_list(file, 2, list_label)


func test_a_list_is_fetched_from_the_v36_folder() -> void:
	var probe: Probe = auto_free(Probe.new())
	var lists: Lists = auto_free(Lists.new())
	await _try_list(probe, lists, "orc_tribes_1000.json", "NACHTMAHR · Orc Tribes · 1000")
	assert_array(lists.fetched).is_equal(["ai_lists_v36/orc_tribes_1000.json"])
	assert_int(probe.toasts.size()).is_equal(1)
	assert_str(probe.toasts[0]).contains("not found").contains("Orc Tribes · 1000").not_contains(".json")


func test_a_broken_saved_list_names_the_pick_and_another_choice() -> void:
	var probe: Probe = auto_free(Probe.new())
	probe.opr_army_manager = auto_free(OPRArmyManager.new())
	probe.opr_army_manager.api_client = auto_free(OPRApiClient.new())
	var lists: Lists = auto_free(Lists.new())
	lists.cache_write(PROBE_FILE, '{"gameSystem":"gf","units":[')
	for attempt in 2:
		await _try_list(probe, lists, PROBE_FILE, "NACHTMAHR · Battle Brothers · 1500")
		assert_int(probe.toasts.size()).is_equal(attempt + 1)
		assert_str(probe.toasts.back()).contains("Battle Brothers · 1500").not_contains(PROBE_FILE)
		assert_str(probe.toasts.back()).contains("Choose another").not_contains("network")
		assert_bool(probe.opr_army_manager.armies.has(2)).is_false()
	assert_array(lists.fetched).is_empty()


## The delivery probe's default is the v36 manifest the maintainer uploads (no --path needed).
func test_the_cdn_probe_default_follows_the_v36_folder() -> void:
	var probe_tool: Variant = load("res://tools/cdn_lists_probe.gd")
	var has_default := false
	for m: Dictionary in probe_tool.get_script_method_list():
		if str(m["name"]) == "_default_path":
			has_default = true
	assert_bool(has_default).override_failure_message(
		"cdn_lists_probe has no v36 default path").is_true()
	if has_default:
		assert_str(str(probe_tool.call("_default_path"))).is_equal("ai_lists_v36/_manifest.json")
