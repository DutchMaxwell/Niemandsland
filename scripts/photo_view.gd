class_name PhotoView
extends Node
## F9 photo view: hides everything but the battlefield, one owner.

const MARK_LAYER := 1 << 17
const HINT := "Photo view: F9 or Esc brings everything back."
const HINT_DELAY := 1.5
const CLOSE_FIRST := "Photo view: close the open question first."
const MARK_GROUP := &"photo_mark"

class _KeyRelay extends Node:
	var view: Node

	func _input(event: InputEvent) -> void:
		if event is InputEventKey and not event.echo and event.keycode == KEY_F9:
			if not event.pressed:
				view._f9_released()
			get_viewport().set_input_as_handled()

var _main: Node
var _viewport: Viewport
var _on := false
var _wait := 0.0
var _seen := false
var _mask := 0
var _camera: Camera3D
var _camera_masks := {}
var _marked := {}
var _panels: Array[Node] = []
static var _active: PhotoView = null

func _ready() -> void:
	name = "PhotoView"
	_main = get_parent()
	_viewport = get_viewport()
	for node in _viewport.find_children("*", "", true, false):
		_watch(node)
	get_tree().node_added.connect(_watch)

func _watch(node: Node) -> void:
	if node is Window and node != _viewport and not node.has_node("PhotoRelay"):
		var relay := _KeyRelay.new()
		relay.view = self
		relay.name = "PhotoRelay"
		node.add_child(relay)
	if _is_panel(node) and not node in _panels:
		_panels.append(node)
		var changed: Callable = _panel_changed.bind(node)
		if not node.visibility_changed.is_connected(changed):
			node.visibility_changed.connect(changed)
		var gone: Callable = _panel_gone.bind(node)
		if not node.tree_exited.is_connected(gone):
			node.tree_exited.connect(gone)
		if _on and _up(node) and not _is_allowed(node): leave()
	elif _on and node is VisualInstance3D:
		if node.is_in_group(MARK_GROUP) or _owned(node): mark(node)

func _owned(node: Node) -> bool:
	if node == null: return false
	if node is UnitBoundaryVisualizer or node is RegimentFacingVisualizer or node is MoveTrails or node is SightFanController or node is MovementRangeController or node is PinnedRuler or node is SeparationVisualizer or node is CoherencyVisualizer or node is FloatingRuleText or node is ResultPips or node is VolleyCue: return true
	return _owned(node.get_parent())

func _is_panel(node: Node) -> bool:
	return node != _viewport and node != _main._plain_toast and node != _main._solo_toast and node != _main.battle_log_panel and (node is CanvasLayer or node is Window or node is CanvasItem and node.get_parent() is CanvasLayer)

func _is_allowed(node: Node) -> bool:
	if node == _main.get_node_or_null("UI") or node == _main.get_node_or_null("UI/HUD"): return true
	if node == _main._plain_toast or node == _main._solo_toast or node == _main.battle_log_panel: return true
	if node == _main.opr_stats_tooltip: return true
	if node == _main.combat_stage: return true
	return node == _main.get_node_or_null("ControlHintsController")

func _up(node) -> bool:
	if not is_instance_valid(node) or node.is_queued_for_deletion(): return false
	var current: Node = node
	while current != null:
		if current is CanvasItem:
			if not (current as CanvasItem).visible: return false
		elif current is CanvasLayer or current is Window:
			if not bool(current.get("visible")): return false
		current = current.get_parent()
	return true

func _panel_changed(node: Node) -> void:
	if _on and _up(node) and not _is_allowed(node): leave()

func _panel_gone(node: Node) -> void:
	_panels.erase(node)

func _table_has_pick() -> bool:
	if _main.solo_owns_mouse() or CoreActivation.choosing != "": return true
	if not CoreActivation.push_pick.is_empty() or not CoreActivation.replace_pick.is_empty(): return true
	return not (_main._solo_vip_pick.is_empty() and _main._solo_secret_pick.is_empty() \
			and _main._solo_defender_markers_pick.is_empty())

func _table_is_quiet() -> bool:
	if _table_has_pick(): return false
	for node in _panels:
		if _up(node) and not _is_allowed(node): return false
	return true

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

func toggle() -> void:
	_f9_released()

func _f9_released() -> void:
	if _on:
		leave()
		return
	if _wait > 0.0:
		leave()
		return
	if _main._scene_leaving or _main._closing: return
	if not _table_is_quiet():
		_main._show_toast(CLOSE_FIRST)
		return
	if not _can_enter():
		return
	if _seen:
		_enter()
		return
	_seen = true
	_main.battle_log.log_event(BattleLog.Category.GENERAL, HINT)
	_wait = HINT_DELAY

func _can_enter() -> bool:
	if Input.is_anything_pressed(): return false
	if _main._scene_leaving or _main._closing: return false
	var objects = _main.object_manager
	return not (objects.is_dragging() or objects.turn_is_held() or objects.group_turn_is_held())

func _process(delta: float) -> void:
	if _wait > 0.0:
		_wait -= delta
		if _wait > 0.0: return
		_wait = 0.0
		if _table_is_quiet() and _can_enter(): _enter()
	elif _on:
		if _main._is_reconnecting or _main._host_lost_after >= 0 or _table_has_pick(): leave()
		else: _attach()

func _is_camera_key(event: InputEventKey) -> bool:
	if event.keycode in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]: return true
	if not (event.keycode in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E]): return false
	if event.ctrl_pressed or event.alt_pressed or event.meta_pressed: return false
	return not (event.shift_pressed and event.keycode in [KEY_W, KEY_A, KEY_S, KEY_D])

func _input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.keycode == KEY_F9:
			if not key.echo and not key.pressed: _f9_released()
			get_viewport().set_input_as_handled()
			return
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

func _exit_tree() -> void:
	leave()
	if _active == self: _active = null
