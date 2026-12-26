extends GdUnitTestSuite
## Tests AssetDownloadManager cache addressing + is_cached (no network involved).


## Fake downloader for the NML-958 duel tests: counts how often two requests for the
## SAME final cache path run at once (the bug), and how many downloads happened at all.
class RaceProbeManager extends AssetDownloadManager:
	static var active: Dictionary = {}   # final cache path -> currently running requests
	static var overlaps: int = 0
	static var performed: int = 0

	func _perform_request(_url: String, sha256: String) -> bool:
		var key := cache_path(sha256)
		if int(active.get(key, 0)) > 0:
			overlaps += 1
		active[key] = int(active.get(key, 0)) + 1
		performed += 1
		for _i in range(3):
			await get_tree().process_frame   # keep the download "in flight" for a while
		var f := FileAccess.open(key, FileAccess.WRITE)
		f.store_string("payload")
		f.close()
		active[key] = int(active.get(key, 0)) - 1
		return true


## Fake downloader whose request never completes (stalled download).
class StuckProbeManager extends AssetDownloadManager:
	signal never_completes

	func _perform_request(_url: String, _sha256: String) -> bool:
		await never_completes
		return false


func _mgr() -> AssetDownloadManager:
	var m := AssetDownloadManager.new()
	add_child(m)
	return auto_free(m)


## Fire-and-forget ensure; records the result once it lands (mirrors how the two
## menu libraries kick off their downloads in the same frame).
func _ensure_into(m: AssetDownloadManager, sha: String, results: Dictionary, tag: String) -> void:
	results[tag] = await m.ensure("https://cdn.invalid/" + sha, sha)


func test_cache_path_is_content_addressed() -> void:
	var m := _mgr()
	assert_str(m.cache_path("abc123")).is_equal("user://model_cache/abc123.glb")


func test_empty_sha_is_not_cached() -> void:
	var m := _mgr()
	assert_bool(m.is_cached("")).is_false()


func test_is_cached_reflects_file_presence() -> void:
	var m := _mgr()
	var sha := "deadbeef_adm_cachetest"
	var path := m.cache_path(sha)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	assert_bool(m.is_cached(sha)).is_false()

	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("x")
	f.close()
	assert_bool(m.is_cached(sha)).is_true()

	DirAccess.remove_absolute(path)  # cleanup
	assert_bool(m.is_cached(sha)).is_false()


## NML-958: two libraries (menu music + diorama war ambience) ensure the same asset
## in the same frame. Without a cross-instance guard both stream into the SAME .part
## file; the loser hashes a half-written or already-renamed file into a bogus
## "sha256 mismatch". The second caller must instead wait and reuse the winner's file.
func test_concurrent_managers_do_not_duel_on_the_same_file() -> void:
	RaceProbeManager.active = {}
	RaceProbeManager.overlaps = 0
	RaceProbeManager.performed = 0
	var a := RaceProbeManager.new()
	var b := RaceProbeManager.new()
	add_child(a)
	add_child(b)
	auto_free(a)
	auto_free(b)
	var sha := "adm_nml958_race"
	var path := a.cache_path(sha)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

	var results := {}
	_ensure_into(a, sha, results, "a")
	_ensure_into(b, sha, results, "b")
	var frames := 0
	while results.size() < 2 and frames < 120:
		await get_tree().process_frame
		frames += 1

	assert_int(results.size()).is_equal(2)
	assert_str(str(results.get("a", ""))).is_equal(path)
	assert_str(str(results.get("b", ""))).is_equal(path)
	assert_int(RaceProbeManager.overlaps).is_equal(0)
	assert_int(RaceProbeManager.performed).is_equal(1)
	DirAccess.remove_absolute(path)  # cleanup


## NML-958 guard edge: a manager freed mid-download (e.g. leaving the menu) must
## release its claim, or every later download of the same file would wait forever.
func test_guard_is_released_when_a_downloading_manager_is_freed() -> void:
	var sha := "adm_nml958_freed"
	var stuck := StuckProbeManager.new()
	add_child(stuck)
	RaceProbeManager.active = {}
	RaceProbeManager.overlaps = 0
	RaceProbeManager.performed = 0
	var b := RaceProbeManager.new()
	add_child(b)
	auto_free(b)
	var path := b.cache_path(sha)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

	_ensure_into(stuck, sha, {}, "stuck")
	await get_tree().process_frame   # let the stuck manager claim the download
	stuck.free()                     # scene swap: the node vanishes mid-download

	var results := {}
	_ensure_into(b, sha, results, "b")
	var frames := 0
	while results.size() < 1 and frames < 120:
		await get_tree().process_frame
		frames += 1

	assert_str(str(results.get("b", ""))).is_equal(path)
	DirAccess.remove_absolute(path)  # cleanup


## A scene change takes the old scene out of the tree at once and frees it later in the same frame.
## A manager that waits for its turn there goes on without a tree: it gives up, claims nothing and
## asks for nothing.
func test_a_wait_for_a_busy_file_ends_when_the_manager_leaves_the_tree() -> void:
	var sha := "adm_left_single"
	var stuck := StuckProbeManager.new()
	add_child(stuck)
	auto_free(stuck)
	var m := _fresh_probe(sha)
	var results := {}
	_ensure_into(stuck, sha, {}, "stuck")
	_ensure_into(m, sha, results, "m")
	await get_tree().process_frame
	remove_child(m)
	assert_bool(await _comes(results, "m")).override_failure_message("no answer").is_true()
	assert_str(str(results.get("m", "-"))).is_empty()
	assert_int(RaceProbeManager.performed).is_equal(0)


## The other holder ends in the very frame in which the waiting manager is outside the tree.
func test_a_manager_outside_the_tree_does_not_take_over_a_file_that_comes_free() -> void:
	var sha := "adm_left_free"
	var stuck := StuckProbeManager.new()
	add_child(stuck)
	var m := _fresh_probe(sha)
	var results := {}
	_ensure_into(stuck, sha, {}, "stuck")
	_ensure_into(m, sha, results, "m")
	await get_tree().process_frame
	remove_child(m)
	stuck.free()
	assert_bool(await _comes(results, "m")).override_failure_message("no answer").is_true()
	assert_int(RaceProbeManager.performed).is_equal(0)   # no request without a tree
	var claimed := AssetDownloadManager._in_flight.has(m.cache_path(sha))
	assert_bool(claimed).override_failure_message("the file stays claimed").is_false()


## The same for the pool of a batch, the loop before each file.
func test_a_batch_that_waits_for_a_busy_file_ends_when_the_manager_leaves_the_tree() -> void:
	var path := "user://adm_left_pool.bin"
	AssetDownloadManager._in_flight[path] = true   # another manager streams it
	var m := _mgr()
	var results := {}
	_file_into(m, path, results)
	await get_tree().process_frame
	remove_child(m)
	var came := await _comes(results, "file")
	var still_theirs := AssetDownloadManager._in_flight.erase(path)
	assert_bool(still_theirs).override_failure_message("the other claim is gone").is_true()
	assert_bool(came).override_failure_message("the wait never came back").is_true()
	assert_bool(results.get("file", true)).is_false()


## A scene part added after its scene has left the tree: its manager never got ready and has no
## request node.
func test_a_manager_that_never_was_in_the_tree_asks_for_nothing() -> void:
	var m: AssetDownloadManager = auto_free(AssetDownloadManager.new())
	var results := {}
	_ensure_into(m, "adm_never_in_tree", results, "m")
	_file_into(m, "user://adm_never_in_tree.bin", results)
	assert_str(str(results.get("m", "-"))).is_empty()
	assert_bool(results.get("file", true)).is_false()


## The menu's biome picture is still being prepared when the menu goes: no forest is added to a
## scene that has left. A rock and an oak that an earlier start left in the cache are read at once,
## and the oak's worker job takes seconds: the wait goes by the clock, so no job outlives the test.
func test_a_biome_picture_that_left_the_tree_prepares_no_forest() -> void:
	var paths: Array[String] = []
	for kind: String in ["rock", "oak"]:
		var manifest := "res://assets/terrain/reference/hero/%s.json" % kind
		var entry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(manifest))
		paths.append("user://reference_terrain_cache/%s.glb" % entry.sha256)
	for path in paths:
		AssetDownloadManager._in_flight[path] = true   # on its way: nothing here asks the network
	var picture: Node3D = auto_free(preload("res://scripts/visual/grassland_reference.gd").new())
	picture.biome = "frozen_tundra"
	add_child(picture)
	var results := {}
	_prepare_into(picture, results)
	await get_tree().process_frame
	remove_child(picture)
	var came := await _comes(results, "picture", 60000)
	for path in paths:
		AssetDownloadManager._in_flight.erase(path)
	assert_bool(came).override_failure_message("the preparation never came back").is_true()
	assert_object(picture.get("_biome_forest")).is_null()


func _prepare_into(picture: Node, results: Dictionary) -> void:
	await picture.prepare()
	results["picture"] = true


func _fresh_probe(sha: String) -> RaceProbeManager:
	RaceProbeManager.active = {}
	RaceProbeManager.overlaps = 0
	RaceProbeManager.performed = 0
	var m := RaceProbeManager.new()
	add_child(m)
	if FileAccess.file_exists(m.cache_path(sha)):
		DirAccess.remove_absolute(m.cache_path(sha))
	return auto_free(m)


func _file_into(m: AssetDownloadManager, path: String, results: Dictionary) -> void:
	results["file"] = await m._download_to(m._http, "https://cdn.invalid/file", "sha", path, 0)


## True as soon as `tag` has a result; gives up after 30 frames, but not before `patience_ms`.
func _comes(results: Dictionary, tag: String, patience_ms: int = 0) -> bool:
	var until := Time.get_ticks_msec() + patience_ms
	var frames := 0
	while not results.has(tag) and (frames < 30 or Time.get_ticks_msec() < until):
		await get_tree().process_frame
		frames += 1
	return results.has(tag)
