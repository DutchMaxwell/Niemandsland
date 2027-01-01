class_name RegimentExitGhost
extends PlacementGhost
## AoF: Regiments: a ranked block at the cursor before it leaves its transport - one square per model and the triangle of
## the trays ahead of its front.
## R turns it in the steps of every placement at the cursor. The rules core judges the whole block at every spot
## (`NmlCore.regiment_exit`), so the green and the red are its answer.

const GAP_M := 0.002   # between two squares, so that each model is seen
const LOOK_AGAIN_MS := 200   # while the mouse rests: others come and go

var _ask := func() -> Dictionary: return {}   # the core about the spot under the cursor, on the table as it stands now
var _spot: Dictionary = {}                    # its last answer
var _asked_at := 0
var _front: RegimentFacingVisualizer = null


## Hangs `unit`'s block at the first spot the core finds beside `transport`. False when it finds none: nothing opens then.
## `commit` gets the core's answer for the front and the spot the player clicked.
func hang(main, unit: GameUnit, transport: GameUnit, commit: Callable, called_off: Callable) -> bool:
	var first := RegimentExitTable.first_spot(main, unit, transport)
	if first.is_empty():
		return false
	var q: Dictionary = first["query"]
	var half: Array = q["half"]
	var shape: Array = []
	for i in half.size():
		shape.append({"off": Vector2(q["slots"][i][0], q["slots"][i][1]), "r": half[i][0]})
	begin(shape, {}, [], Rect2(), func(_spots: Array) -> void: commit.call(_spot), called_off)
	var reach := Vector2.ZERO
	for i in half.size():
		var box := BoxMesh.new()
		box.size = Vector3(half[i][0] * 2.0 - GAP_M, 0.004, half[i][1] * 2.0 - GAP_M)
		(_discs[i] as MeshInstance3D).mesh = box
		reach = reach.max(shape[i]["off"].abs() + Vector2(half[i][0], half[i][1]))
	_front = RegimentFacingVisualizer.new()
	add_child(_front)
	_front.rebuild(reach)
	_ask = func() -> Dictionary: return RegimentExitTable.ask(main, unit, transport, _rot, Vector2(_cursor.x, _cursor.z))
	_rot = q["yaw"]
	_cursor = Vector3(first["at"].x, 0.0, first["at"].y)
	_refresh()
	return true


func _process(delta: float) -> void:
	super(delta)
	if Time.get_ticks_msec() - _asked_at >= LOOK_AGAIN_MS and not is_queued_for_deletion():
		_refresh()


func is_valid_now() -> bool:
	_asked_at = Time.get_ticks_msec()
	_spot = _ask.call()
	return _spot.get("fits", false)


## The seats turn with the tray: its local +Z is the front.
func placement_positions() -> Array:
	var turned := Basis(Vector3.UP, _rot)
	return _shape.map(func(s: Dictionary) -> Vector3: return Vector3(_cursor.x, 0.0, _cursor.z) + turned * Vector3(s["off"].x, 0.0, s["off"].y))


func _refresh() -> void:
	super._refresh()
	for disc: MeshInstance3D in _discs:
		disc.rotation.y = _rot
	if _front != null:
		_front.transform = Transform3D(Basis(Vector3.UP, _rot), Vector3(_cursor.x, 0.0, _cursor.z))
