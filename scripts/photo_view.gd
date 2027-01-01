class_name PhotoView
extends Node

const MARK_LAYER := 1 << 17
const MARK_GROUP := &"photo_mark"

var _main: Node
var _viewport: Viewport
var _on := false
var _wait := 0.0
var _mask := 0
var _camera: Camera3D
var _camera_masks := {}
var _marked := {}
static var _active: PhotoView = null

func _ready() -> void:
	name = "PhotoView"
	_main = get_parent()
	_viewport = get_viewport()

func _owned(node: Node) -> bool:
	if node == null: return false
	if node is UnitBoundaryVisualizer or node is RegimentFacingVisualizer or node is MoveTrails or node is SightFanController or node is MovementRangeController or node is PinnedRuler or node is SeparationVisualizer or node is CoherencyVisualizer or node is FloatingRuleText or node is ResultPips or node is VolleyCue: return true
	return _owned(node.get_parent())

func is_on() -> bool:
	return _on

static func mark(instance: Node) -> void:
	if not (instance is VisualInstance3D): return
	instance.add_to_group(MARK_GROUP)
	if _active != null and is_instance_valid(_active):
		_active._mark_one(instance)

static func mark_tree(root: Node) -> void:
	mark(root)
	for child in root.get_children():
		mark_tree(child)

func _is_camera_key(event: InputEventKey) -> bool:
	if event.keycode in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]: return true
	if not (event.keycode in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E]): return false
	if event.ctrl_pressed or event.alt_pressed or event.meta_pressed: return false
	return not (event.shift_pressed and event.keycode in [KEY_W, KEY_A, KEY_S, KEY_D])

func _input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key := event as InputEventKey
		if not _on: return
		if not key.echo and key.pressed and not _is_camera_key(key): leave()
		get_viewport().set_input_as_handled()
		return
	if not _on: return
	if event is InputEventMouseButton or event is InputEventMouseMotion:
		_camera_input(event)
		get_viewport().set_input_as_handled()

func _camera_input(event: InputEvent) -> void:
	var camera = _main.camera_pivot
	if camera == null: return
	if event is InputEventMouseButton:
		camera._unhandled_input(event)
	elif event is InputEventMouseMotion:
		camera._input(event)

func _mark_one(node: Node) -> void:
	if not _on or not (node is VisualInstance3D): return
	var visual := node as VisualInstance3D
	if not _marked.has(visual):
		_marked[visual] = visual.layers
	visual.layers = MARK_LAYER

func _enter() -> void:
	_on = true
	_active = self
	_wait = 0.0
	_mask = _viewport.canvas_cull_mask
	_viewport.canvas_cull_mask = 0
	_viewport.gui_release_focus()
	for node in get_tree().get_nodes_in_group(MARK_GROUP):
		_mark_one(node)
	for node in _viewport.find_children("*", "VisualInstance3D", true, false):
		if _owned(node): mark(node)
	_camera = null
	_attach()
	_main.object_manager.photo_view(true)
	_main.camera_pivot._photo = true

func _attach() -> void:
	var camera := _viewport.get_camera_3d()
	if camera == _camera: return
	if is_instance_valid(_camera) and _camera_masks.has(_camera):
		_camera.cull_mask = int(_camera_masks[_camera])
	_camera = camera
	if camera == null: return
	if not _camera_masks.has(camera):
		_camera_masks[camera] = camera.cull_mask
	camera.cull_mask = int(_camera_masks[camera]) & ~MARK_LAYER

func leave() -> void:
	_wait = 0.0
	if not _on:
		if _active == self: _active = null
		return
	_on = false
	_viewport.canvas_cull_mask = _mask
	for node in _marked:
		if is_instance_valid(node):
			(node as VisualInstance3D).layers = int(_marked[node])
	_marked.clear()
	for camera in _camera_masks:
		if is_instance_valid(camera):
			(camera as Camera3D).cull_mask = int(_camera_masks[camera])
	_camera_masks.clear()
	_camera = null
	if _active == self: _active = null
	if _main.camera_pivot != null:
		_main.camera_pivot.release_held_buttons()
		_main.camera_pivot._photo = false
	_main.object_manager.photo_view(false)
