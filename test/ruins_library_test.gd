extends GdUnitTestSuite
## Tests RuinsLibrary manifest parsing + cache resolution (no network involved).
## Mirrors biome_library_test.gd; see docs/ASSET_DELIVERY.md.


func _lib() -> RuinsLibrary:
	var lib := RuinsLibrary.new()
	add_child(lib)
	return auto_free(lib)


func _manifest(panels: Dictionary) -> String:
	return JSON.stringify({"version": 1, "base_url": "https://cdn/", "panels": panels})


func test_manifest_parse_and_has_panel() -> void:
	var lib := _lib()
	lib.apply_manifest_text(_manifest({"solid_a": {"url": "s.webp", "sha256": "abc", "size": 10}}))
	assert_bool(lib.has_panel("solid_a")).is_true()
	assert_bool(lib.has_panel("nope")).is_false()


func test_unknown_panel_returns_empty_cached_path() -> void:
	var lib := _lib()
	assert_str(lib.get_cached_path("unknown")).is_equal("")


func test_all_panels_cached_false_before_download() -> void:
	var lib := _lib()
	var panels := {}
	for panel in RuinsLibrary.RUNTIME_PANELS:
		panels[panel] = {"url": panel + ".webp", "sha256": "ruinslib_missing_" + panel, "size": 1}
	lib.apply_manifest_text(_manifest(panels))
	assert_bool(lib.all_panels_cached()).is_false()


## A biome whose manifest declares NO themed floor panels has nothing to fetch → floor_panels_cached
## is true, so the optional themed floors never gate the wall build (the renderer keeps its bundled
## floor fallback). This is the regression guard for Phase 1's no-regression promise.
func test_floor_panels_cached_true_when_no_floor_entries() -> void:
	var lib := _lib()
	lib.apply_manifest_text(_manifest({"solid_a": {"url": "s.webp", "sha256": "abc", "size": 10}}))
	assert_bool(lib.floor_panels_cached("")).is_true()
	assert_bool(lib.floor_panels_cached("desert_")).is_true()


## Once a biome DECLARES a themed floor panel that isn't cached yet, floor_panels_cached reports
## false so SandboxTerrainProp triggers the (best-effort) fetch + rebuild.
func test_floor_panels_cached_false_when_declared_but_uncached() -> void:
	var lib := _lib()
	var panels := {}
	for panel in RuinsLibrary.FLOOR_PANELS:
		panels["desert_" + panel] = {"url": panel + ".webp", "sha256": "floor_missing_" + panel, "size": 1}
	lib.apply_manifest_text(_manifest(panels))
	assert_bool(lib.floor_panels_cached("desert_")).is_false()
	# A different biome without entries is still "nothing to fetch".
	assert_bool(lib.floor_panels_cached("tundra_")).is_true()


func test_get_cached_path_when_file_present() -> void:
	var lib := _lib()
	var sha := "ruinslib_cachetest_123"
	lib.apply_manifest_text(_manifest({"solid_a": {"url": "s.webp", "sha256": sha, "size": 1}}))
	# Not downloaded yet → empty.
	assert_str(lib.get_cached_path("solid_a")).is_equal("")

	# Simulate a cached download.
	var path := "user://ruins_cache/%s.webp" % sha
	DirAccess.make_dir_recursive_absolute("user://ruins_cache")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("x")
	f.close()

	assert_str(lib.get_cached_path("solid_a")).is_equal(path)
	DirAccess.remove_absolute(path)  # cleanup


func test_get_texture_uncached_panel_is_null() -> void:
	var lib := _lib()
	lib.apply_manifest_text(_manifest({"solid_a": {"url": "s.webp", "sha256": "ruinslib_nofile", "size": 1}}))
	assert_object(lib.get_texture("solid_a")).is_null()
	assert_object(lib.get_texture("unknown")).is_null()


## A library whose panel lies on the disk.
class DiskLibrary extends RuinsLibrary:
	var file := ""

	func get_cached_path(_panel: String) -> String:
		return file


func _panel_file(colour: Color) -> String:
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(colour)
	var path := "user://ruins_library_%d.webp" % Time.get_ticks_usec()
	img.save_webp(path)
	return path


## The table and the main menu's board each have a library of their own and wear the same panels.
func test_two_libraries_share_the_texture_of_a_file() -> void:
	var first: DiskLibrary = auto_free(DiskLibrary.new())
	first.file = _panel_file(Color.RED)
	var second: DiskLibrary = auto_free(DiskLibrary.new())
	second.file = first.file
	var texture := first.get_texture("solid_a")
	assert_object(texture).is_not_null()
	assert_object(second.get_texture("solid_a")).is_same(texture)
	second.file = _panel_file(Color.BLUE)
	assert_object(second.get_texture("solid_a")).is_not_same(texture)
	for lib: DiskLibrary in [first, second]:
		DirAccess.remove_absolute(lib.file)


## Many themes in one evening do not pile up.
func test_only_the_panels_of_two_themes_are_kept() -> void:
	var lib: DiskLibrary = auto_free(DiskLibrary.new())
	lib.file = _panel_file(Color.RED)
	var first_file := lib.file
	var texture := lib.get_texture("solid_a")
	for i in RuinsLibrary.KEPT_PANELS:
		lib.file = _panel_file(Color.GREEN)
		lib.get_texture("solid_a")
		DirAccess.remove_absolute(lib.file)
	lib.file = first_file
	assert_object(lib.get_texture("solid_a")).is_not_same(texture)
	DirAccess.remove_absolute(first_file)


## Measuring a panel and dressing a wall with it decodes the file once; the picture keeps the file's own pixels.
func test_the_picture_that_was_measured_becomes_the_texture() -> void:
	var lib: DiskLibrary = auto_free(DiskLibrary.new())
	lib.file = _panel_file(Color.RED)
	var img := lib.get_image("solid_a")
	assert_bool(img.has_mipmaps()).is_false()
	DirAccess.remove_absolute(lib.file)   # a second decode would find nothing
	assert_object(lib.get_texture("solid_a")).is_not_null()
	assert_object(lib.get_image("solid_a")).is_null()
