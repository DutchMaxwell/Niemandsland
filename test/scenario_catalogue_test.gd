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
