extends GdUnitTestSuite
## The game table's texture sets (openspec skirmish-game-table, task 1.1): each board kit lists its CC0 Poly Haven set at 2048 px and real
## scale, content-addressed like every kit file, and the kit's loader resolves it from a cache. No network: the files are stubs in a
## dev folder (the TiefwerkLibrary dev override), the manifest entries are the shipped ones.

const KITS := {"tiefwerk": {"source": "polyhaven:metal_plate_02", "repeat_m": 2.0},
		BoardgenTheme.TOWN_LIBRARY: {"source": "polyhaven:weathered_brown_planks", "repeat_m": 1.8}}
const STUB_DIR := "user://game_table_sets_test"


static func _manifest(theme: String) -> Dictionary:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(BoardgenKit.manifest_path_of(theme)))
	return data if typeof(data) == TYPE_DICTIONARY else {}


func test_each_kit_lists_its_game_table_set_with_source_licence_and_size() -> void:
	for theme: String in KITS:
		var e: Dictionary = _manifest(theme).get("sets", {}).get(BoardgenTheme.GAME_TABLE_SET, {})
		assert_dict(e).override_failure_message("%s: no game table set" % theme).is_not_empty()
		if e.is_empty():
			continue
		assert_str(e["source"]).is_equal(KITS[theme]["source"])
		assert_str(e["license"]).is_equal("CC0-1.0")
		assert_int(int(e["px"])).is_equal(2048)
		# Real scale: one texture repeat in inches of board (a plate about 2 ft, a plank about 6 in wide at 1.8 m per repeat).
		assert_float(float(e["tile_in"])).is_equal_approx(float(KITS[theme]["repeat_m"]) / 0.0254, 0.01)
		assert_int((e["albedo_mean_srgb"] as Array).size()).is_equal(3)
		for c: float in e["albedo_mean_srgb"]:
			assert_bool(c > 0.0 and c < 1.0).override_failure_message("%s: mean colour %s" % [theme, e["albedo_mean_srgb"]]).is_true()
		for map: String in TiefwerkLibrary.MAPS:
			var f: Dictionary = e[map]
			assert_str(f["url"]).is_equal(str(f["sha256"]) + ".ctex")
			assert_int(str(f["sha256"]).length()).is_equal(64)
			assert_int(int(f["size"])).is_greater(0)


func test_the_kit_loader_resolves_the_game_table_set_from_its_cache() -> void:
	for theme: String in KITS:
		var dir := "%s/%s" % [STUB_DIR, theme]
		DirAccess.make_dir_recursive_absolute(dir)
		for old: String in DirAccess.get_files_at(dir):   # a run before this one left its stubs: start empty
			DirAccess.remove_absolute(dir.path_join(old))
		var m := _manifest(theme)
		var only := {"version": 1, "godot_version": m["godot_version"], "base_url": m["base_url"],
				"sets": {BoardgenTheme.GAME_TABLE_SET: m["sets"][BoardgenTheme.GAME_TABLE_SET]}}
		FileAccess.open(dir.path_join("manifest.json"), FileAccess.WRITE).store_string(JSON.stringify(only))
		var lib_theme := "gametable%s" % theme   # (a dev override of its own: the real kit's cache stays untouched)
		OS.set_environment(TiefwerkLibrary.dev_env_of(lib_theme), ProjectSettings.globalize_path(dir))
		var lib: TiefwerkLibrary = auto_free(TiefwerkLibrary.new(lib_theme))
		add_child(lib)
		assert_bool(lib.sets_cached()).override_failure_message("%s: cached before the files are there" % theme).is_false()
		for e: Dictionary in lib.set_files(BoardgenTheme.GAME_TABLE_SET):
			FileAccess.open(dir.path_join(str(e["url"])), FileAccess.WRITE).store_string("stub")
		OS.unset_environment(TiefwerkLibrary.dev_env_of(lib_theme))
		assert_int(lib.set_files(BoardgenTheme.GAME_TABLE_SET).size()).is_equal(3)
		assert_bool(lib.has_set(BoardgenTheme.GAME_TABLE_SET)).is_true()
		assert_bool(lib.sets_cached()).override_failure_message("%s: not resolved from the cache" % theme).is_true()
		assert_float(lib.tile_in(BoardgenTheme.GAME_TABLE_SET)).is_equal_approx(float(KITS[theme]["repeat_m"]) / 0.0254, 0.01)
