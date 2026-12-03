class_name TablePreviewRender
extends Node
## The setup preview's picture of the real table (docs/specs/setup-preview-render.md): the cache of the last pictures by
## layout key, and the one build at a time that fills it. A request waits `debounce_s` of quiet before its build starts,
## so a run of "Generate again" presses builds once, for the last layout; a newer request makes a running build stale,
## and a stale build's picture is dropped. Without a builder (headless, tests) nothing is built and `picture` is null.

## A picture for `key` is in the cache now.
signal rendered(key: String)

## Bumped whenever the look of a render changes: every cached picture of an older look is a miss.
const RENDER_VERSION := 1
## Pictures kept in memory (a 1024 px picture is 4 MB).
const CACHE_SIZE := 6
## Quiet time before a build starts, in seconds.
const DEBOUNCE_S := 0.5
## The spec fields that make the picture; anything else in a spec (deployment, objectives) is the overlay.
const LOOK_FIELDS := ["way", "feet", "biome"]
const LAYOUT_FIELDS := ["walls", "objects", "rotation"]
const BOARD_FIELDS := ["id", "version", "seed"]

## (spec: Dictionary, is_current: Callable) -> Texture2D, may await; null = no picture. Invalid = no builds.
var builder := Callable()
var debounce_s := DEBOUNCE_S
var _cache := {}                  # key -> Texture2D
var _order: Array[String] = []    # cache keys, oldest first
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


## The default builder: the stage's render of an editor layout; a generated board has none yet (its placeholder stays).
func _stage_picture(spec: Dictionary, is_current: Callable) -> Texture2D:
	if str(spec.get("way", "")) == "board":
		return null
	return await TablePreviewStage.render(self, spec, is_current)


## The cache key of `spec` (`{way, feet, biome, cells, walls, objects, rotation, board}`). Pure.
static func key_of(spec: Dictionary) -> String:
	var parts: Array = [RENDER_VERSION]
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


## The cached picture of `spec`, or null - and then its build is asked for (after the quiet time, unless it is the
## build already asked for).
func picture(spec: Dictionary) -> Texture2D:
	var key := key_of(spec)
	if _cache.has(key):
		_order.erase(key)
		_order.append(key)
		return _cache[key]
	if not builder.is_valid() or key == _wanted_key or _failed.has(key):
		return null
	_wanted = spec.duplicate(true)
	_wanted_key = key
	_generation += 1
	_due_ms = Time.get_ticks_msec() + int(debounce_s * 1000.0)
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
		_build(_wanted, _wanted_key, _generation)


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
	_cache[key] = texture
	_order.append(key)
	while _order.size() > CACHE_SIZE:
		_cache.erase(_order.pop_front())
	rendered.emit(key)
