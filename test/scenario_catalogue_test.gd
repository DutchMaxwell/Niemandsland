extends GdUnitTestSuite
## A lesson can ask for a live-only miniature before the initial catalogue request finishes.

class LateLibrary extends ModelLibrary:
	signal finish_request
	var calls := 0
	var online := true
	func _refresh_remote_manifest() -> void:
		await finish_request
		if online:
			apply_manifest_text('{"models":{"test/late":{"url":"late.glb","sha256":"abc"}}}')

	func ensure_models(_unit_specs: Array) -> void:
		calls += 1

	func get_cached_path(faction: String, unit_name: String) -> String:
		return "cache.glb" if has_model(faction, unit_name) else ""


func _prepare(lib: ModelLibrary, overlay: LoadingOverlay, result: Array) -> void:
	var specs := [{"faction": "test", "unit_name": "Late"}]
	result.append(await ScenarioLoader.prepare_models(lib, specs, overlay))


func test_initial_lookup_waits_for_a_missing_model(online: bool, test_parameters := [[true], [false]]) -> void:
	var lib: LateLibrary = auto_free(LateLibrary.new())
	lib.online = online
	add_child(lib)
	var overlay: LoadingOverlay = auto_free(LoadingOverlay.new())
	add_child(overlay)
	var result := []
	_prepare(lib, overlay, result)
	assert_array(result).is_empty()
	var labels := overlay.find_children("*", "Label", true, false)
	assert_bool(labels.any(func(label: Label) -> bool: return label.text == "CHECKING MINIATURE CATALOGUE")).is_true()
	assert_int(lib.calls).is_equal(0)
	lib.finish_request.emit()
	await get_tree().process_frame
	assert_array(result).is_equal([online])
	assert_int(lib.calls).is_equal(1)
	remove_child(overlay)


func test_known_keys_do_not_wait_for_the_catalogue() -> void:
	var lib: LateLibrary = auto_free(LateLibrary.new())
	add_child(lib)
	lib.apply_manifest_text('{"models":{"test/late":{"url":"late.glb","sha256":"abc"}}}')
	var overlay: LoadingOverlay = auto_free(LoadingOverlay.new())
	add_child(overlay)
	var result := []
	_prepare(lib, overlay, result)
	assert_array(result).is_equal([true])
	lib.finish_request.emit()
	remove_child(overlay)


func test_stalled_catalogue_releases_the_lesson_for_retry(timeout := 60000) -> void:
	var lib: LateLibrary = auto_free(LateLibrary.new())
	add_child(lib)
	var overlay: LoadingOverlay = auto_free(LoadingOverlay.new())
	add_child(overlay)
	var result := []
	var started := Time.get_ticks_msec()
	await _prepare(lib, overlay, result)
	assert_array(result).is_equal([false])
	assert_int(Time.get_ticks_msec() - started).is_greater_equal(int(AssetDownloadManager.STALL_TIMEOUT_SEC * 1000))
	assert_int(lib.calls).is_equal(0)
	assert_bool(lib.defer_refresh_until.is_null()).is_true()
	# The shared request can finish after the lesson stopped waiting.
	lib.finish_request.emit()
	_prepare(lib, overlay, result)
	assert_array(result).is_equal([false, true])
	remove_child(overlay)


# === "No miniature exists" is not "could not be fetched" (the real ModelLibrary, no stubs) ===

const OVERRIDE := "user://manifest_override.json"
## Nothing listens on the discard port: an entry pointing there is known to the catalogue and cannot be fetched.
const UNFETCHABLE := '{"models":{"test/known":{"url":"http://127.0.0.1:9/known.glb","sha256":"%s","size":1}}}'

var _skip_remote := ""
var _wrote_override := false


func before_test() -> void:
	_skip_remote = OS.get_environment("NML_SKIP_REMOTE_MANIFEST")
	OS.set_environment("NML_SKIP_REMOTE_MANIFEST", "1")   # never the public catalogue from here


func after_test() -> void:
	OS.set_environment("NML_SKIP_REMOTE_MANIFEST", _skip_remote)
	if _wrote_override:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(OVERRIDE))
		_wrote_override = false


## `catalogue` is what arrived from the live side; "" = nothing arrived (offline).
func _ready_for(catalogue: String, unit_name: String) -> Array:
	var in_the_way := FileAccess.file_exists(OVERRIDE)
	assert_bool(in_the_way).override_failure_message("a real override file is in the way").is_false()
	if in_the_way:
		return []   # a file this suite did not write is neither overwritten nor removed
	if not catalogue.is_empty():
		var f := FileAccess.open(OVERRIDE, FileAccess.WRITE)
		_wrote_override = true
		f.store_string(catalogue)
		f.close()
	var lib: ModelLibrary = auto_free(ModelLibrary.new())
	add_child(lib)
	var overlay: LoadingOverlay = auto_free(LoadingOverlay.new())
	add_child(overlay)
	var ready: bool = await ScenarioLoader.prepare_models(lib, [{"faction": "test", "unit_name": unit_name}], overlay)
	remove_child(overlay)
	return [ready]


func test_a_unit_without_a_miniature_in_the_live_catalogue_is_ready(timeout := 60000) -> void:
	assert_array(await _ready_for(UNFETCHABLE % "10", "Nobody Sculpted Me")).is_equal([true])


func test_a_miniature_that_cannot_be_fetched_is_not_ready(timeout := 60000) -> void:
	assert_array(await _ready_for(UNFETCHABLE % "11", "Known")).is_equal([false])


func test_without_a_live_catalogue_an_unknown_unit_is_not_ready(timeout := 60000) -> void:
	assert_array(await _ready_for("", "Nobody Sculpted Me")).is_equal([false])
