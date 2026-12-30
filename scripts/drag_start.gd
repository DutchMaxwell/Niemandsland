extends RefCounted
## A drag of a unit that lacks only its Start starts its activation (openspec change drag-starts-activation). The press is
## kept and nothing is lifted or said; once the held pointer has carried START_DRAG_IN over the table, the start the
## Activate button runs happens with every figure at rest, and the drag then begins from the press point. A start that
## asked something or waited for the host lifts nothing: the player drags again. The kept press ends wherever the drag
## machine would end a drag: letting go, the right button, Escape, a cancel, a changed selection or blocked input.

## Inches over the table; a press that moves less stays a click. A choice of this change, not a rulebook value.
const START_DRAG_IN := 0.5

var _om: Node3D
var _press := {}   # the held press: {unit, movable, screen, table, at}; empty = none


func _init(object_manager: Node3D) -> void:
	_om = object_manager


## True = the selection is one unit (its joined Hero counts as it) that lacks only its Start, all of it may move and the
## press lies on the table: the press is kept for `input`.
func take(movable: Array[Node3D], screen_pos: Vector2) -> bool:
	var table: Vector3 = _om._get_table_position_at_screen(screen_pos)
	var host := _lacks_only_its_start(movable) if table != Vector3.INF and movable.size() == _om._selected_objects.size() else null
	_press = {} if host == null else {"unit": host, "movable": movable, "screen": screen_pos, "table": table}
	return host != null


func drop() -> void:
	_press = {}


## Every input event while a press is kept: motion with the button held carries it. Any left or right button event (letting
## go, or a new press after a lost release), a motion without the left button and Escape call it off; an ordinary press is
## kept anew by `take`, which runs after this.
func input(event: InputEvent) -> void:
	if _press.is_empty():
		return
	var button := event as InputEventMouseButton
	var motion := event as InputEventMouseMotion
	if event.is_action_pressed("ui_cancel") or (motion != null and not motion.button_mask & MOUSE_BUTTON_MASK_LEFT) \
			or (button != null and button.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]):
		drop()
	elif motion != null:
		_carried(motion.position)


func _carried(screen_pos: Vector2) -> void:
	if _om._is_game_blocking_input():
		return
	if _om._movable_selection(true) != _press["movable"]:
		drop()   # deselected, locked or freed since the press
		return
	var at: Vector3 = _om._get_table_position_at_screen(screen_pos)
	if at == Vector3.INF or _press["table"].distance_to(at) < START_DRAG_IN * SeparationChecker.INCHES_TO_METERS:
		return
	var press := _press
	_press = {}
	var unit: GameUnit = press["unit"]
	var done := [false]   # still false after the call: the start asks something or waits for the host
	var start := func() -> void:
		await _om.get_node("/root/Main").core_activation_start(unit)
		done[0] = true
	start.call()
	if done[0] and not _om._is_game_blocking_input() and CoreActivation.session_open(unit.unit_id):
		_om._start_dragging(press["screen"])
		_om._update_drag(screen_pos)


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
