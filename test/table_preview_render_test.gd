extends GdUnitTestSuite
## The setup preview's render cache (openspec/specs/table-setup/layout-preview/spec.md, ticket 1): the key of a layout, the last six
## pictures, one build at a time after a quiet spell, a stale build dropped, no build without a builder (headless).
## Red before the ticket: there is no res://scripts/table_preview_render.gd.

const SCRIPT := "res://scripts/table_preview_render.gd"
const CELLS := {Vector2i(3, 4): 1, Vector2i(5, 6): 2}
const DISK_DIR := "user://preview_cache"


func _clear_disk_cache() -> void:
	var dir := DirAccess.open(DISK_DIR)
	if dir == null:
		return
	for name in dir.get_files():
		dir.remove(name)


func before_test() -> void:
	_clear_disk_cache()


func after_test() -> void:
	_clear_disk_cache()


func _render() -> Node:
	assert_bool(ResourceLoader.exists(SCRIPT)).override_failure_message("no preview render module").is_true()
	if not ResourceLoader.exists(SCRIPT):
		return null
	var render: Node = auto_free(load(SCRIPT).new())
	render.set("debounce_s", 0.0)
	add_child(render)
	return render


func _layout(cells := CELLS, biome := "alien_jungle") -> Dictionary:
	return {"way": "generated", "feet": Vector2(6, 4), "biome": biome, "system": "gf", "cells": cells,
		"walls": [{"wall_key": "w", "edge_cell": Vector2i(3, 4)}], "objects": [], "rotation": 0.0, "board": {}}


func _board(seed_value: int) -> Dictionary:
	return {"way": "board", "feet": Vector2(4, 4), "biome": "urban_ruins", "system": "gff", "cells": {},
		"walls": [], "objects": [], "rotation": 0.0,
		"board": {"id": "tiefwerk", "theme": "deepworks", "seed": seed_value, "version": 1}}


func _picture(colour: Color) -> Texture2D:
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(colour)
	return ImageTexture.create_from_image(image)


func test_the_same_layout_has_the_same_key_and_any_change_another() -> void:
	var render := _render()
	if render == null:
		return
	var script: GDScript = render.get_script()
	var key: String = script.call("key_of", _layout())
	var reordered := {Vector2i(5, 6): 2, Vector2i(3, 4): 1}   # the editor's cells in another order: the same table
	assert_str(script.call("key_of", _layout(reordered))).is_equal(key)
	assert_str(script.call("key_of", _layout({Vector2i(3, 4): 1}))).is_not_equal(key)
	assert_str(script.call("key_of", _layout(CELLS, "arid_desert"))).is_not_equal(key)
	var bigger := _layout()
	bigger["feet"] = Vector2(4, 4)
	assert_str(script.call("key_of", bigger)).is_not_equal(key)
	assert_str(script.call("key_of", _board(7))).is_not_equal(script.call("key_of", _board(8)))


func test_deployment_and_objectives_are_the_overlay_not_the_key() -> void:
	var render := _render()
	if render == null:
		return
	var script: GDScript = render.get_script()
	var with_overlay := _layout()
	with_overlay["deployment_type"] = 2
	with_overlay["objectives"] = [Vector2(10, 10)]
	assert_str(script.call("key_of", with_overlay)).is_equal(script.call("key_of", _layout()))


func test_without_a_builder_nothing_is_built_and_nothing_fails() -> void:
	var render := _render()
	if render == null:
		return
	assert_object(render.call("picture", _layout())).is_null()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_object(render.call("picture", _layout())).is_null()
	assert_int(int(render.call("builds_started"))).is_equal(0)


func test_ten_quick_requests_build_once_for_the_last_layout() -> void:
	var render := _render()
	if render == null:
		return
	var built: Array[String] = []
	var script: GDScript = render.get_script()
	render.set("builder", func(spec: Dictionary, _current: Callable) -> Texture2D:
		built.append(script.call("key_of", spec))
		return _picture(Color.RED))
	render.set("debounce_s", 0.2)
	var last := {}
	for i in 10:
		last = _board(100 + i)
		render.call("picture", last)
	var monitor := monitor_signals(render)
	await assert_signal(monitor).wait_until(2000).is_emitted("rendered", [script.call("key_of", last)])
	assert_array(built).is_equal([script.call("key_of", last)])
	assert_object(render.call("picture", last)).is_not_null()


func test_a_build_overtaken_by_a_newer_request_is_dropped() -> void:
	var render := _render()
	if render == null:
		return
	var script: GDScript = render.get_script()
	var first := _board(1)
	var second := _board(2)
	render.set("builder", func(spec: Dictionary, current: Callable) -> Texture2D:
		for i in 3:
			await get_tree().process_frame
		return _picture(Color.BLUE) if current.call() else null)
	render.call("picture", first)
	await get_tree().process_frame
	await get_tree().process_frame   # the first build is running now
	render.call("picture", second)
	var monitor := monitor_signals(render)
	await assert_signal(monitor).wait_until(2000).is_emitted("rendered", [script.call("key_of", second)])
	assert_object(render.call("picture", first)).override_failure_message("a stale build was kept").is_null()
	assert_int(int(render.call("builds_started"))).is_equal(2)


func test_the_cache_keeps_the_last_six_pictures() -> void:
	var render := _render()
	if render == null:
		return
	var script: GDScript = render.get_script()
	render.set("builder", func(_spec: Dictionary, _current: Callable) -> Texture2D: return _picture(Color.GREEN))
	for i in 7:
		render.call("picture", _board(i))
		var monitor := monitor_signals(render)
		await assert_signal(monitor).wait_until(2000).is_emitted("rendered", [script.call("key_of", _board(i))])
	render.set("builder", Callable())   # a miss must not start a new build for the evicted one
	assert_object(render.call("picture", _board(0))).override_failure_message("the oldest was kept").is_null()
	for i in range(1, 7):
		assert_object(render.call("picture", _board(i))).override_failure_message("picture %d dropped" % i).is_not_null()


func test_cancel_drops_the_waiting_request() -> void:
	var render := _render()
	if render == null:
		return
	render.set("builder", func(_spec: Dictionary, _current: Callable) -> Texture2D: return _picture(Color.WHITE))
	render.set("debounce_s", 0.1)
	render.call("picture", _layout())
	render.call("cancel")
	await get_tree().create_timer(0.3).timeout
	assert_int(int(render.call("builds_started"))).is_equal(0)


func test_render_written_by_one_cache_instance_is_read_by_a_fresh_instance() -> void:
	var first := _render()
	if first == null:
		return
	var spec := _board(42)
	var colour := Color(0.2, 0.6, 0.8, 1.0)
	var key: String = first.get_script().call("key_of", spec)
	first.set("builder", func(_s: Dictionary, _c: Callable) -> Texture2D: return _picture(colour))
	var m1 := monitor_signals(first)
	first.call("picture", spec)
	await assert_signal(m1).wait_until(2000).is_emitted("rendered", [key])
	assert_int(int(first.call("builds_started"))).is_equal(1)

	var fresh := _render()
	var m2 := monitor_signals(fresh)
	assert_object(fresh.call("picture", spec)).override_failure_message(
		"disk read must stay off the input path"
	).is_null()
	await assert_signal(m2).wait_until(2000).is_emitted("rendered", [key])
	assert_int(int(fresh.call("builds_started"))).is_equal(0)
	var got: Texture2D = fresh.call("picture", spec)
	assert_object(got).override_failure_message("fresh instance did not load disk render").is_not_null()
	if got != null:
		var px := got.get_image().get_pixel(0, 0)
		assert_float(px.r).is_equal_approx(colour.r, 0.02)
		assert_float(px.g).is_equal_approx(colour.g, 0.02)
		assert_float(px.b).is_equal_approx(colour.b, 0.02)


func test_disk_cache_ignores_files_written_by_another_render_version() -> void:
	var first := _render()
	if first == null:
		return
	var spec := _board(77)
	var old_key: String = first.get_script().call("key_of", spec)
	first.set("builder", func(_s: Dictionary, _c: Callable) -> Texture2D: return _picture(Color.RED))
	var m1 := monitor_signals(first)
	first.call("picture", spec)
	await assert_signal(m1).wait_until(2000).is_emitted("rendered", [old_key])

	var fresh := _render()
	var next_ver: int = int(first.get_script().get("RENDER_VERSION")) + 1
	fresh.set("render_version", next_ver)
	var new_key: String = fresh.get_script().call("key_of", spec, next_ver)
	assert_str(new_key).is_not_equal(old_key)
	fresh.set("builder", func(_s: Dictionary, _c: Callable) -> Texture2D: return _picture(Color.BLUE))
	var m2 := monitor_signals(fresh)
	fresh.call("picture", spec)
	await assert_signal(m2).wait_until(2000).is_emitted("rendered", [new_key])
	assert_int(int(fresh.call("builds_started"))).is_equal(1)
	var got: Texture2D = fresh.call("picture", spec)
	assert_object(got).is_not_null()
	if got != null:
		assert_float(got.get_image().get_pixel(0, 0).b).is_equal_approx(1.0, 0.02)


func test_disk_cache_caps_at_50_files_and_evicts_oldest_first() -> void:
	var render := _render()
	if render == null:
		return
	var script: GDScript = render.get_script()
	render.set("builder", func(_s: Dictionary, _c: Callable) -> Texture2D: return _picture(Color.GREEN))
	var keys: Array[String] = []
	for i in 53:
		var spec := _board(1000 + i)
		var key: String = script.call("key_of", spec)
		keys.append(key)
		var m := monitor_signals(render)
		render.call("picture", spec)
		await assert_signal(m).wait_until(2000).is_emitted("rendered", [key])
	var dir := DirAccess.open(DISK_DIR)
	assert_object(dir).override_failure_message("disk cache directory missing").is_not_null()
	if dir == null:
		return
	var pngs: Array = Array(dir.get_files()).filter(func(f: String) -> bool: return f.ends_with(".png"))
	assert_int(pngs.size()).is_equal(50)
	for i in 3:
		assert_bool(pngs.has("%s.png" % keys[i])).override_failure_message(
			"oldest file %d should have been evicted" % i
		).is_false()
	for i in range(3, 53):
		assert_bool(pngs.has("%s.png" % keys[i])).override_failure_message(
			"recent file %d should be kept" % i
		).is_true()


func test_corrupt_disk_cache_file_is_ignored_and_rebuilt() -> void:
	var render := _render()
	if render == null:
		return
	var spec := _board(99)
	var key: String = render.get_script().call("key_of", spec)
	DirAccess.make_dir_recursive_absolute(DISK_DIR)
	var f := FileAccess.open(DISK_DIR.path_join("%s.png" % key), FileAccess.WRITE)
	f.store_string("not a png")
	f.close()
	render.set("builder", func(_s: Dictionary, _c: Callable) -> Texture2D: return _picture(Color.YELLOW))
	var m := monitor_signals(render)
	render.call("picture", spec)
	await assert_signal(m).wait_until(2000).is_emitted("rendered", [key])
	assert_int(int(render.call("builds_started"))).is_equal(1)
	var got: Texture2D = render.call("picture", spec)
	assert_object(got).is_not_null()
	if got != null:
		assert_float(got.get_image().get_pixel(0, 0).r).is_equal_approx(1.0, 0.02)
