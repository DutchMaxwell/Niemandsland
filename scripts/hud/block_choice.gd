extends PromptCard
## The tray previews only. The activation replays the answer from the original pose.
## Loose models have no tray. They are dragged as always, so their card stands beside a free table: it takes no key, and no
## click but on itself.

var unit: GameUnit
var tray: RegimentTray
var mode := ""
var turning := false
var grab: Variant
var limit := 180   # how far a block may turn (degrees); 0 = its move is a step a rule gives, and a step does not turn
var reach := 3.0   # how far a block may move (inches)
var loose: Array   # loose models: where their pick waits for "done", "auto" or "stay"
var _from: Array   # where they stood when their player was asked, and how far they may go (metres)
var _band := 0.0
var _on_right := true
var _view: Array   # what the card was placed beside, on the screen. The camera glides behind its own node, so that is no measure


## `band_in`: how far loose models may move (inches). `back`: they must move back, so they cannot stay. `step`: why they may make a step
## of their own (`band_in` 0: it names more than one distance itself). The game has no place for that one, so the player's only other answer
## is to stay.
func _init(gu: GameUnit, block: RegimentTray, shaken := false, band_in := 3.0, back := false, step := "", title := "After melee") -> void:
	unit = gu
	tray = block
	reach = band_in
	cancel_value = "stay"
	if block == null:
		var why := ('%s must move back to 1" from the enemy.' if back else "%s destroyed the enemy unit.") % unit.get_name()
		var other := "Move for me" if step.is_empty() else "Stay"
		var piece := "models" if RegimentTray.trays_of(unit.get_alive_models_with_attached()).is_empty() else "unit"
		var far := "" if band_in == 0.0 else ' up to %s"' % ("%.2f" % band_in).trim_suffix(".00")
		super(title, (why if step.is_empty() else step) + '\nDrag the %s%s, then confirm the place%s.\nEnter = Confirm place, Esc = %s.'
			% [piece, far, "" if back else ", or stay", other], "Confirm place", other)
		ok_value = "done"
		cancel_value = "auto"
		find_child("CloseButton", true, false).visible = false   # the card stands until the move is answered
		if not back and step.is_empty():
			add_action("Stay", "stay")
	elif shaken:
		limit = 90
		super("End activation", "%s are Shaken.\nTurn in place up to 90° or stay." % unit.get_name(), "Turn", "Stay")
		ok_value = "turn"
	elif not step.is_empty():
		limit = 0
		super("After melee", step + '\nMove up to %s" in any direction, or stay.' % str(reach).trim_suffix(".0"), "Move", "Stay")
		ok_value = "move"
	else:
		super("After melee", '%s destroyed the enemy unit.\nMove up to 3", turn in place up to 180°, or stay.' % unit.get_name(), "Move", "Stay")
		ok_value = "move"
		add_action("Turn", "turn")


## The card of loose models, `band_in` inches from their move at the least. Whoever waits for `out` takes it away again.
func stand_beside(main, out: Array, band_in: float) -> void:
	loose = out
	for model: ModelInstance in unit.get_alive_models_with_attached().filter(func(m: ModelInstance) -> bool: return m.node != null):
		_from.append(model.node.global_position)
	_band = band_in * 0.0254
	main.add_child(self)
	($Shield as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	_process(0.0)


## The open last move of an activation, `last` of the rules core's door: the step after a shot, or a Dash. The card stands as long as that is
## open. The place is confirmed by the End of the activation; to stay takes the drags back first. An End that is refused leaves the card.
## When the host is away it goes with the other questions, and comes back with the step.
func ask_last_move(main, last: Dictionary) -> void:
	CoreActivation.last_card = self
	add_to_group(&"table_question")
	stand_beside(main, [], last["in"])
	var units: Array = [unit] + unit.get_attached_heroes()
	var asked: Dictionary = main.object_manager.loose_places(unit)
	var since := Time.get_ticks_usec()
	while is_inside_tree() and is_same(CoreActivation.open_last_move(unit), last) and not is_queued_for_deletion():
		if not loose.is_empty():
			var stays := str(loose[0]) != "done"
			loose.clear()
			main.object_manager.put_down(stays, stays)
			if stays:
				main.undo_manager.undo_since(units, asked, since)
			main.radial_menu_controller.card_end_activation(unit)
		await PromptCard.next_frame(self)
	if is_inside_tree() and not is_queued_for_deletion():
		main.answer_stands(asked, since)   # the last move is over, and with it the turns of its loose figures
	queue_free()


## Loose models: beside them and every place they may reach, on the side of the screen with more room. The player may turn and move
## the camera meanwhile: the card follows, and changes sides only when its own is taken. The open unit card takes room on the right.
func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if _from.is_empty() or cam == null:
		return
	var vp := get_viewport().get_visible_rect().size
	var wide := vp.x
	var open: Rect2 = get_parent().unit_dock.presented_rect()
	if open.position.x > wide / 2.0:
		vp.x = open.position.x
	var left := vp.x
	var right := 0.0
	for at: Vector3 in _from:
		for k in 16:   # corners around the circle of the move
			var corner := at + Vector3.RIGHT.rotated(Vector3.UP, TAU * k / 16.0) * _band / cos(PI / 16.0)
			if not cam.is_position_behind(corner):
				var x := cam.unproject_position(corner).x
				left = minf(left, x)
				right = maxf(right, x)
	if _view == [left, right, vp]:
		return
	if _view.is_empty() or (vp.x - right if _on_right else left) < WIDTH + 32:
		_on_right = vp.x - right >= left
	_view = [left, right, vp]
	_holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_holder.offset_right = (vp.x if _on_right else clampf(left, WIDTH + 32, vp.x)) - wide
	if _on_right:
		_holder.offset_left = clampf(right, 0.0, vp.x - WIDTH - 32)


func _beside_the_table() -> void:
	var vp := get_viewport().get_visible_rect().size
	if vp.x < 900 + WIDTH + 32:
		beside_rect(Rect2(0, 0, minf(vp.x / 2.0, vp.x - WIDTH - 32), 450))
		_holder.offset_bottom = minf(vp.y, 400)
	else:
		beside_rect(Rect2(0, 0, 900, 450))


func pick(main, retry: Dictionary) -> String:
	var table: int = main._table_generation
	var round_no: int = main.opr_army_manager.current_round
	var key: String = main._bind_owner_cancel(func(): resolve("auto"))
	var lock := {"unit": unit, "band": reach, "out": []}
	CoreActivation.replace_pick = lock
	main.add_child(self)
	_beside_the_table()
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
	var answer: String = {90: "", 0: "stay"}.get(limit, "auto")
	while is_inside_tree() and not lock.is_empty() and is_same(CoreActivation.replace_pick, lock) and is_instance_valid(tray) and tray.is_inside_tree() \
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
				var stands := is_zero_approx(_angle()) and CoreActivation.stands_at(tray.global_position, tray.stood.origin)
				var pose := tray.core_pose() if tray.visible and not stands else stay   # up to 0.1 inch is no move, as at every drop
				answer = "pose:%.9f;%.9f,%.9f" % [pose.facing, pose.anchor.x, pose.anchor.z]
			break
		var now := Time.get_ticks_msec()
		var interval := 1000 if tray.global_transform == sent_pose else 66
		if now - sent_at >= interval and main.network_manager != null and main.network_manager.is_multiplayer_active():
			sent_at = now
			sent_pose = tray.global_transform
			main.network_manager.send_command("block_preview", {"unit": unit.unit_id, "at": sent_pose})
		await PromptCard.next_frame(self)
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
	if get_parent() != null:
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
	if value in ["done", "auto", "stay"] and tray == null:
		loose.append(value)
		return
	if value not in ["move", "turn"]:
		super(value)
		return
	hide()
	mode = value
	_preview()
	var words := 'Drag %s up to %s" in any direction.' % [unit.get_name(), str(reach).trim_suffix(".0")] if mode == "move" else \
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
			elif tray.global_position.distance_to(tray.stood.origin) > reach * 0.0254 + 0.000001:
				get_parent()._solo_show_toast('Move up to %s". Drag closer or press Esc to go back.' % str(reach).trim_suffix(".0"), 0)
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
