class_name TablePreviewRender
extends Node
## The setup preview's picture of the real table (openspec/specs/table-setup/layout-preview/spec.md): the cache of the last pictures by
## layout key, and the one build at a time that fills it. A request waits `debounce_s` of quiet before its build starts,
## so a run of "Generate again" presses builds once, for the last layout; a newer request makes a running build stale,
## and a stale build's picture is dropped. Without a builder (headless, tests) nothing is built and `picture` is null.

## A picture for `key` is in the cache now.
signal rendered(key: String)

## Bumped whenever the look of a render changes: every cached picture of an older look is a miss.
const RENDER_VERSION := 1
## Pictures kept in memory (a 1024 px picture is 4 MB).
const CACHE_SIZE := 6
## Pictures kept on disk under user data (oldest evicted first after each write).
const DISK_CACHE_DIR := "user://preview_cache"
const DISK_CACHE_LIMIT := 50
const PNG_MAGIC := [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
## Quiet time before a build starts, in seconds.
const DEBOUNCE_S := 0.5
## The spec fields that make the picture; anything else in a spec (deployment, objectives) is the overlay.
const LOOK_FIELDS := ["way", "feet", "biome"]
const LAYOUT_FIELDS := ["walls", "objects", "rotation"]
const BOARD_FIELDS := ["id", "version", "seed"]

## (spec: Dictionary, is_current: Callable) -> Texture2D, may await; null = no picture. Invalid = no builds.
var builder := Callable()
var debounce_s := DEBOUNCE_S
var disk_cache_dir := DISK_CACHE_DIR
var disk_cache_limit := DISK_CACHE_LIMIT
var render_version := RENDER_VERSION
var _cache := {}                  # key -> Texture2D
var _order: Array[String] = []    # cache keys, oldest first
var _disk_seq := {}               # filename -> monotonic write ordinal for same-second mtime tie-break
var _disk_tick := 0
var _wanted := {}                 # the spec of the newest request not in the cache
var _wanted_key := ""
var _due_ms := -1                 # when the newest request's build may start; -1 = none waiting
var _generation := 0              # bumped by every new request and by cancel: a build of an older one is stale
var _building := false
var _builds_started := 0
var _failed := {}                 # keys whose build gave no picture: not built again, logged once


func _ready() -> void:
	if not builder.is_valid() and DisplayServer.get_name() != "headless":
		builder = _stage_picture


## The default builder: the stage's render of the table.
func _stage_picture(spec: Dictionary, is_current: Callable) -> Texture2D:
	return await TablePreviewStage.render(self, spec, is_current)


## The cache key of `spec` (`{way, feet, biome, cells, walls, objects, rotation, board}`). Pure.
static func key_of(spec: Dictionary, version := RENDER_VERSION) -> String:
	var parts: Array = [version]
	for field: String in LOOK_FIELDS:
		parts.append(spec.get(field))
	if str(spec.get("way", "")) == "board":
		var board: Dictionary = spec.get("board", {})
		for field: String in BOARD_FIELDS:
			parts.append(board.get(field))
	else:
		var cells: Dictionary = spec.get("cells", {})
		var keys := cells.keys()
		keys.sort()   # the editor's dictionary order is not the table's
		for cell: Variant in keys:
			parts.append([cell, cells[cell]])
		for field: String in LAYOUT_FIELDS:
			parts.append(spec.get(field))
	return var_to_str(parts).sha256_text().substr(0, 16)


## The cached picture of `spec`, or null - and then a disk load (next frame, off the input path) or a build
## (after the quiet time) is asked for, unless it is the request already waiting.
func picture(spec: Dictionary) -> Texture2D:
	var key := key_of(spec, render_version)
	if _cache.has(key):
		_order.erase(key)
		_order.append(key)
		return _cache[key]
	if key == _wanted_key or _failed.has(key):
		return null
	var on_disk := _has_disk_file(key)
	if not on_disk and not builder.is_valid():
		return null
	_wanted = spec.duplicate(true)
	_wanted_key = key
	_generation += 1
	_due_ms = 0 if on_disk else Time.get_ticks_msec() + int(debounce_s * 1000.0)
	return null


## Drops the waiting request and makes a running build stale (the setup closed).
func cancel() -> void:
	_generation += 1
	_wanted = {}
	_wanted_key = ""
	_due_ms = -1


## How many builds started since this node was made (tests, the log).
func builds_started() -> int:
	return _builds_started


func _process(_delta: float) -> void:
	if _due_ms >= 0 and not _building and Time.get_ticks_msec() >= _due_ms:
		_due_ms = -1
		if _try_load_disk(_wanted_key):
			_wanted_key = ""
			return
		if builder.is_valid():
			_build(_wanted, _wanted_key, _generation)
		else:
			_wanted_key = ""


func _build(spec: Dictionary, key: String, generation: int) -> void:
	_building = true
	_builds_started += 1
	var is_current := func() -> bool: return generation == _generation and is_inside_tree()
	var texture: Texture2D = await builder.call(spec, is_current)
	_building = false
	if not is_current.call():
		return
	_wanted_key = ""
	if texture == null:
		_failed[key] = true
		print("[PREVIEW] no render for %s" % key)
		return
	_write_disk(key, texture)
	_remember(key, texture)


func _remember(key: String, texture: Texture2D) -> void:
	_cache[key] = texture
	_order.erase(key)
	_order.append(key)
	while _order.size() > CACHE_SIZE:
		_cache.erase(_order.pop_front())
	rendered.emit(key)


func _disk_path(key: String) -> String:
	return "" if disk_cache_dir.is_empty() or key.is_empty() else disk_cache_dir.path_join("%s.png" % key)


func _has_disk_file(key: String) -> bool:
	var path := _disk_path(key)
	return not path.is_empty() and FileAccess.file_exists(path)


func _try_load_disk(key: String) -> bool:
	var path := _disk_path(key)
	if path.is_empty() or not FileAccess.file_exists(path):
		return false
	var bytes := FileAccess.get_file_as_bytes(path)
	var image := Image.new()
	if bytes.size() < 8 or bytes.slice(0, 8) != PackedByteArray(PNG_MAGIC) \
			or image.load_png_from_buffer(bytes) != OK or image.is_empty():
		DirAccess.remove_absolute(path)
		return false
	_remember(key, ImageTexture.create_from_image(image))
	return true


func _write_disk(key: String, texture: Texture2D) -> void:
	var path := _disk_path(key)
	if path.is_empty() or texture == null:
		return
	var image := texture.get_image()
	if image == null or image.is_empty():
		return
	var bytes := image.save_png_to_buffer()
	if bytes.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(disk_cache_dir)
	var part := path + ".part"
	var file := FileAccess.open(part, FileAccess.WRITE)
	if file == null:
		return
	file.store_buffer(bytes)
	file.close()
	DirAccess.rename_absolute(part, path)
	_disk_tick += 1
	_disk_seq["%s.png" % key] = _disk_tick
	_evict_disk()


func _evict_disk() -> void:
	var dir := DirAccess.open(disk_cache_dir)
	if dir == null:
		return
	var pngs: Array = Array(dir.get_files()).filter(func(f: String) -> bool: return f.ends_with(".png"))
	if pngs.size() <= disk_cache_limit:
		return
	var entries: Array = []
	for name: String in pngs:
		entries.append({
			"name": name,
			"mtime": FileAccess.get_modified_time(disk_cache_dir.path_join(name)),
			"seq": int(_disk_seq.get(name, 0)),
		})
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["mtime"]) != int(b["mtime"]):
			return int(a["mtime"]) < int(b["mtime"])
		if int(a["seq"]) != int(b["seq"]):
			return int(a["seq"]) < int(b["seq"])
		return str(a["name"]) < str(b["name"]))
	for i in entries.size() - disk_cache_limit:
		var old_name := str(entries[i]["name"])
		dir.remove(old_name)
		_disk_seq.erase(old_name)
