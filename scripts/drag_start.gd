extends RefCounted
## A drag of a unit that lacks only its Start starts its activation (openspec change drag-starts-activation). The press is
## kept and nothing is lifted or said; once the held pointer has carried START_DRAG_IN over the table, the start the
## Activate button runs happens with every figure at rest, and the drag then begins from the press point. A start that
## asked something or waited for the host lifts nothing: the player drags again.

## Inches over the table; a press that moves less stays a click. A choice of this change, not a rulebook value.
const START_DRAG_IN := 0.5

var _om: Node3D
var _press := {}   # the held press: {unit, screen, table, at}; empty = none


func _init(object_manager: Node3D) -> void:
	_om = object_manager


## True = `movable` is one unit (its joined Hero counts as it) that lacks only its Start: the press is kept for `input`.
func take(movable: Array[Node3D], screen_pos: Vector2) -> bool:
	var host := _lacks_only_its_start(movable)
	_press = {} if host == null else {"unit": host, "screen": screen_pos, "table": _om._get_table_position_at_screen(screen_pos)}
	return host != null


## Every input event while a press is kept: motion carries it; letting go, the right button and Escape call it off.
func input(event: InputEvent) -> void:
	if _press.is_empty():
		return
	var button := event as InputEventMouseButton
	if event.is_action_pressed("ui_cancel") or (button != null and (button.button_index == MOUSE_BUTTON_RIGHT and button.pressed
			or button.button_index == MOUSE_BUTTON_LEFT and not button.pressed)):
		_press = {}
	elif event is InputEventMouseMotion:
		_carried((event as InputEventMouseMotion).position)


func _carried(screen_pos: Vector2) -> void:
	var press := _press
	press["at"] = screen_pos
	if press.has("starting"):
		return
	var at: Vector3 = _om._get_table_position_at_screen(screen_pos)
	var from: Vector3 = press["table"]
	if at == Vector3.INF or Vector2(at.x - from.x, at.z - from.z).length() < START_DRAG_IN * SeparationChecker.INCHES_TO_METERS:
		return
	press["starting"] = true
	var unit: GameUnit = press["unit"]
	var frame := Engine.get_process_frames()
	await _om.get_node("/root/Main").core_activation_start(unit)
	if not is_same(press, _press):
		return   # let go, called off or pressed anew while the start ran: no figure moves without a held button
	_press = {}
	if Engine.get_process_frames() == frame and CoreActivation.session_open(unit.unit_id):
		_om._start_dragging(press["screen"])
		_om._update_drag(press["at"])


## The unit (a joined Hero acts as its unit) all of `movable` belongs to, when a drag of it is refused for nothing but
## its missing Start; else null and the drag gate answers as before.
func _lacks_only_its_start(movable: Array[Node3D]) -> GameUnit:
	var main := _om.get_node_or_null("/root/Main")
	if main == null or not main.has_method("core_activation_start") or movable.is_empty() \
			or not main.only_to_look_at().is_empty() or CoreActivation.result_open(main):
		return null
	var host: GameUnit = null
	for node in movable:
		var gu := UnitUtils.get_game_unit(node)
		if gu == null or gu.is_activated or bool(node.get_meta("deleted", false)):
			return null
		var admission: Dictionary = main._drag_admission(gu, true)
		if str(admission["drag_reason"]) != "unopened" or str(admission["reserve"]) != "":
			return null
		var of: GameUnit = main._solo_combat_unit(gu)
		if host != null and of != host:
			return null
		host = of
	return host if CoreActivation.can_begin(main, host) and CoreActivation.open_unit_name(main, host) == "" else null
