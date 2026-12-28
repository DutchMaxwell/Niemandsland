extends PromptCard
## The tray previews only. The activation replays the answer from the original pose.

var unit: GameUnit
var tray: RegimentTray
var mode := ""
var turning := false
var grab: Variant
var limit := 180


func _init(gu: GameUnit, block: RegimentTray, shaken := false) -> void:
	unit = gu
	tray = block
	if shaken:
		limit = 90
		super("End activation", "%s are Shaken.\nTurn in place up to 90° or stay." % unit.get_name(), "Turn", "Stay")
		ok_value = "turn"
	else:
		super("After melee", '%s destroyed the enemy unit.\nMove up to 3", turn in place up to 180°, or stay.' % unit.get_name(), "Move", "Stay")
		ok_value = "move"
		add_action("Turn", "turn")
	cancel_value = "stay"


func pick(main, retry: Dictionary) -> String:
	var table: int = main._table_generation
	var round_no: int = main.opr_army_manager.current_round
	var key: String = main._bind_owner_cancel(func(): resolve("auto"))
	var lock := {"unit": unit, "band": 3.0, "out": []}
	CoreActivation.replace_pick = lock
	main.add_child(self)
	var vp := get_viewport().get_visible_rect().size
	if vp.x < 900 + WIDTH + 32:
		beside_rect(Rect2(0, 0, minf(vp.x / 2.0, vp.x - WIDTH - 32), 450))
		_holder.offset_bottom = minf(vp.y, 400)
	else:
		beside_rect(Rect2(0, 0, 900, 450))
	_reset()
	var stay := tray.core_pose()
	if not retry.is_empty():
		if limit == 90:
			var option := str(retry.option).trim_prefix("pivot:")
			if option.is_valid_float() and absf(float(option)) <= 3.40282346e38:
				tray.global_rotation.y += deg_to_rad(float(option))
				resolve("turn")
		else:
			var parts := str(retry.option).trim_prefix("pose:").split(";")
			var coords := parts[1].split(",") if parts.size() == 2 else PackedStringArray()
			# Reject non-numbers and values outside the range of the tray's single-precision transform.
			if coords.size() == 2 and [parts[0], coords[0], coords[1]].all(func(s: String) -> bool: return s.is_valid_float() and absf(float(s)) <= 3.40282346e38):
				tray.global_rotation.y = float(parts[0])
				tray.global_position = Vector3(float(coords[0]), tray.stood.origin.y, float(coords[1])) - tray.facing_dir() * tray.front_edge_offset(unit)
				resolve("move" if is_zero_approx(angle_difference(stay.facing, tray.global_rotation.y)) else "turn")
		main._solo_show_toast(retry.reason, 0)
	var sent_at := -1000
	var sent_pose := Transform3D.IDENTITY
	var answer := "" if limit == 90 else "auto"
	while not lock.is_empty() and is_same(CoreActivation.replace_pick, lock) and is_instance_valid(tray) and tray.is_inside_tree() \
			and table == main._table_generation and round_no == main.opr_army_manager.current_round and not main._solo_leaving and not main._solo_game_finished:
		if _covered():
			# Mouse-up or R-up may go to the other prompt.
			grab = null
			turning = false
		if tray.preview.is_empty() and tray.visible and _outcome != ["auto"]:
			_outcome.clear()
			_reset()
			show()
		if not tray.visible or not _outcome.is_empty():
			if limit == 90 and _outcome != ["auto"]:
				answer = "pivot:%.1f" % rad_to_deg(_angle()) if tray.visible else "pivot:0"
			elif _outcome != ["auto"]:
				var pose := tray.core_pose() if tray.visible else stay
				answer = "pose:%.9f;%.9f,%.9f" % [pose.facing, pose.anchor.x, pose.anchor.z]
			break
		var now := Time.get_ticks_msec()
		var interval := 1000 if tray.global_transform == sent_pose else 66
		if now - sent_at >= interval and main.network_manager != null and main.network_manager.is_multiplayer_active():
			sent_at = now
			sent_pose = tray.global_transform
			main.network_manager.send_command("block_preview", {"unit": unit.unit_id, "at": sent_pose})
		await main.get_tree().process_frame
	main._solo_owner_cancel.erase(key)
	if is_same(CoreActivation.replace_pick, lock):
		CoreActivation.replace_pick = {}
	if is_instance_valid(tray) and tray.is_inside_tree() and tray.preview.get("picker", self) == self:
		_reset(false)
	queue_free()
	return answer


func _angle() -> float:
	return angle_difference(tray.stood.basis.get_euler().y, tray.global_rotation.y)


func _preview() -> void:
	tray.path_preview = {"ok": true, "left_rad": deg_to_rad(limit) - absf(_angle())}
	tray.turn_selected = mode != "move"


func _reset(reopen := true) -> void:
	get_parent()._solo_hide_toast(true)
	turning = false
	grab = null
	mode = ""
	tray.global_transform = tray.stood
	tray.preview = {"stood": tray.stood, "picker": self} if reopen else {}
	if reopen:
		_preview()
	else:
		tray.turn_selected = false
		tray.path_preview = {}


func resolve(value: Variant) -> void:
	if value not in ["move", "turn"]:
		super(value)
		return
	hide()
	mode = value
	_preview()
	var words := 'Drag %s up to 3" in any direction.' % unit.get_name() if mode == "move" else \
		"Hold R and move the mouse to turn %s up to %d°." % [unit.get_name(), limit]
	get_parent()._solo_show_toast(words + " Enter to confirm, Esc to go back.", 0)


func _covered() -> bool:
	if get_tree().get_nodes_in_group(COVERING).any(_is_up):
		return true
	for card: PromptCard in get_tree().get_nodes_in_group(PROMPTS):
		if card != self and card.visible and card.get_viewport() == get_viewport():
			if card.layer > layer or (card.layer == layer and card.is_greater_than(self)):
				return true
	return false


func _input(event: InputEvent) -> void:
	if not is_instance_valid(tray) or tray.preview.get("picker") != self or not _outcome.is_empty():
		return
	if _covered():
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
			if absf(rad_to_deg(_angle())) > limit + 0.0001:
				get_parent()._solo_show_toast("Turn up to 90°. Turn back or press Esc to go back.", 0)
			elif tray.global_position.distance_to(tray.stood.origin) > 3 * 0.0254 + 0.000001:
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
				_preview()
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			var local := tray.to_local(at).abs()
			grab = at - tray.global_position if event.pressed and local.x <= tray._half_extents.x and local.z <= tray._half_extents.y else null
		elif event is InputEventMouseMotion and grab != null:
			tray.global_position = at - grab
			_preview()
