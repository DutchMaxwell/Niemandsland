extends PromptCard
## The tray previews only. The activation replays the answer from the original pose.

var unit: GameUnit
var tray: RegimentTray
var mode := ""
var turning := false
var grab: Variant


func _init(gu: GameUnit, block: RegimentTray) -> void:
	unit = gu
	tray = block
	super("After melee", '%s destroyed the enemy unit.\nMove up to 3", turn in place up to 180°, or stay.' % unit.get_name(), "Move", "Stay")
	ok_value = "move"
	cancel_value = "stay"
	add_action("Turn", "turn")


func pick(main, retry: Dictionary) -> String:
	var table: int = main._table_generation
	var round_no: int = main.opr_army_manager.current_round
	var key: String = main._bind_owner_cancel(func(): resolve("auto"))
	var lock := {"unit": unit, "band": 3.0, "out": []}
	CoreActivation.replace_pick = lock
	main.add_child(self)
	beside_rect(Rect2(0, 0, 900, 450))
	_reset()
	var stay := tray.core_pose()
	if not retry.is_empty():
		var parts := str(retry.option).trim_prefix("pose:").split(";")
		var coords := parts[1].split(",") if parts.size() == 2 else PackedStringArray()
		# Reject non-numbers and values outside the range of the tray's single-precision transform.
		if coords.size() == 2 and [parts[0], coords[0], coords[1]].all(func(s: String) -> bool: return s.is_valid_float() and absf(float(s)) <= 3.40282346e38):
			tray.global_rotation.y = float(parts[0])
			tray.global_position = Vector3(float(coords[0]), tray.stood.origin.y, float(coords[1])) - tray.facing_dir() * tray.front_edge_offset(unit)
			resolve("move" if is_zero_approx(angle_difference(stay.facing, tray.global_rotation.y)) else "turn")
		main._solo_show_toast(retry.reason, 0)
	var answer := "auto"
	while not lock.is_empty() and is_same(CoreActivation.replace_pick, lock) and is_instance_valid(tray) and tray.is_inside_tree() \
			and table == main._table_generation and round_no == main.opr_army_manager.current_round and not main._solo_leaving and not main._solo_game_finished:
		if tray.preview.is_empty() and tray.visible and _outcome != ["auto"]:
			_outcome.clear()
			_reset()
			show()
		if not tray.visible or not _outcome.is_empty():
			if _outcome != ["auto"]:
				var pose := tray.core_pose() if tray.visible else stay
				answer = "pose:%.9f;%.9f,%.9f" % [pose.facing, pose.anchor.x, pose.anchor.z]
			break
		await main.get_tree().process_frame
	main._solo_owner_cancel.erase(key)
	if is_same(CoreActivation.replace_pick, lock):
		CoreActivation.replace_pick = {}
	if is_instance_valid(tray) and tray.is_inside_tree() and tray.preview.get("picker", self) == self:
		_reset(false)
	queue_free()
	return answer


func _reset(reopen := true) -> void:
	get_parent()._solo_hide_toast(true)
	turning = false
	grab = null
	tray.turn_selected = false
	tray.global_transform = tray.stood
	tray.preview = {"stood": tray.stood, "picker": self} if reopen else {}


func resolve(value: Variant) -> void:
	if value not in ["move", "turn"]:
		super(value)
		return
	hide()
	mode = value
	var words := 'Drag %s up to 3" in any direction.' if mode == "move" else "Hold R and move the mouse to turn %s up to 180°."
	get_parent()._solo_show_toast(words % unit.get_name() + " Enter to confirm, Esc to go back.", 0)


func _input(event: InputEvent) -> void:
	if not is_instance_valid(tray) or tray.preview.get("picker") != self or not _outcome.is_empty():
		return
	if visible:
		super(event)
		return
	get_viewport().set_input_as_handled()
	if event is InputEventKey:
		if event.keycode == KEY_R: turning = event.pressed
		if event.is_action_pressed("ui_cancel"):
			_reset()
			show()
		elif event.is_action_pressed("ui_accept"):
			if tray.global_position.distance_to(tray.stood.origin) > 3 * 0.0254 + 0.000001:
				get_parent()._solo_show_toast('Move up to 3". Drag closer or press Esc to go back.', 0)
			else:
				resolve("done")
	elif event is InputEventMouse:
		var cam := get_viewport().get_camera_3d()
		var at: Variant = Plane(Vector3.UP, tray.stood.origin.y).intersects_ray(cam.project_ray_origin(event.position), cam.project_ray_normal(event.position))
		if at == null: return
		if mode == "turn":
			if turning and event is InputEventMouseMotion:
				var offset: Vector3 = at - tray.stood.origin
				tray.global_rotation.y = atan2(offset.x, offset.z)
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			var local := tray.to_local(at).abs()
			grab = at - tray.global_position if event.pressed and local.x <= tray._half_extents.x and local.z <= tray._half_extents.y else null
		elif event is InputEventMouseMotion and grab != null:
			tray.global_position = at - grab
