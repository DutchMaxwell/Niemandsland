class_name UiMotion
extends RefCounted
## Centralised UI micro-interaction motion (hover / press) from HudTokens Motion tokens.
## Honours GraphicsSettings.reduce_motion (collapses to instant — WCAG 2.3.3). Attach to a
## Control once via attach_button(); a global wirer can call this for every BaseButton so
## there is no per-call-site Tween code. Render-only `scale` (pivot-centred) so layout and
## neighbours never shift.

const T := preload("res://scripts/hud/hud_tokens.gd")
const META_TWEEN := "_ui_motion_tw"
## A control with this meta answers the pointer with its own fill and tick, never with a scale: a row that
## draws its own text turns soft when scaled, and a focused row stays soft.
const META_FLAT := "ui_motion_flat"


## Room a scroll keeps between its left / right clipping edge and its content, in px, so a control flush with that
## edge is drawn whole while lifted (hover and focus scale it by SCALE_HOVER about its centre) and ringed: half the
## lift of a row up to 600 px wide (6 px) plus the focus ring's expand margin (3 px). A layout that must not move takes
## it out of its own padding around the scroll.
const LIFT_ROOM_X := 9
## The same room at the top and bottom, for a scroll whose first or last row is a control: the lift of a 44 px row
## (under 1 px) plus the focus ring (3 px).
const LIFT_ROOM_Y := 4

## True when motion should be suppressed. Reads the GraphicsSettings autoload if present
## (guarded so tests / headless tools don't crash).
static func reduced() -> bool:
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		var gs: Node = (loop as SceneTree).root.get_node_or_null("GraphicsSettings")
		if gs and "reduce_motion" in gs:
			return gs.reduce_motion
	return false


## Keeps LIFT_ROOM_X between `scroll`'s left / right clipping edge and its content (its panel's content margins), and
## LIFT_ROOM_Y at the top and bottom when `vertical`, so the lift and the focus ring of a control on that edge are not
## cut off. Called again it replaces its own room.
static func give_lift_room(scroll: ScrollContainer, vertical := false) -> void:
	if not is_instance_valid(scroll):
		return
	scroll.remove_theme_stylebox_override(&"panel")
	var current := scroll.get_theme_stylebox(&"panel")
	var box: StyleBox = current.duplicate() if current != null else StyleBoxEmpty.new()
	box.content_margin_left = maxf(box.get_margin(SIDE_LEFT), LIFT_ROOM_X)
	box.content_margin_right = maxf(box.get_margin(SIDE_RIGHT), LIFT_ROOM_X)
	if vertical:
		box.content_margin_top = maxf(box.get_margin(SIDE_TOP), LIFT_ROOM_Y)
		box.content_margin_bottom = maxf(box.get_margin(SIDE_BOTTOM), LIFT_ROOM_Y)
	scroll.add_theme_stylebox_override(&"panel", box)


## Give a control tactile hover (1.02) + press-in (0.97) + release-punch (1.06) feedback.
static func attach_button(c: Control) -> void:
	if not is_instance_valid(c):
		return
	c.pivot_offset = c.size * 0.5
	c.resized.connect(func() -> void:
		if is_instance_valid(c):
			c.pivot_offset = c.size * 0.5)
	c.mouse_entered.connect(func() -> void: _scale_to(c, T.SCALE_HOVER, T.DUR_HOVER))
	c.mouse_exited.connect(func() -> void: _scale_to(c, 1.0, T.DUR_HOVER))
	if c is BaseButton:
		var b := c as BaseButton
		b.button_down.connect(func() -> void: _scale_to(c, T.SCALE_PRESS, T.DUR_PRESS))
		b.button_up.connect(func() -> void: _punch(c))
		b.focus_entered.connect(func() -> void: _scale_to(c, T.SCALE_HOVER, T.DUR_HOVER))
		b.focus_exited.connect(func() -> void: _scale_to(c, 1.0, T.DUR_HOVER))


static func _scale_to(c: Control, s: float, dur: float) -> void:
	if not is_instance_valid(c) or not c.is_inside_tree() or c.has_meta(META_FLAT):
		return
	if c is BaseButton and (c as BaseButton).disabled:
		return
	c.pivot_offset = c.size * 0.5  # re-centre (size may have been 0 at attach time)
	_kill(c)
	if reduced():
		c.scale = Vector2(s, s)
		return
	var tw := c.create_tween()
	tw.tween_property(c, "scale", Vector2(s, s), dur).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	c.set_meta(META_TWEEN, tw)


static func _punch(c: Control) -> void:
	if not is_instance_valid(c) or not c.is_inside_tree() or c.has_meta(META_FLAT):
		return
	c.pivot_offset = c.size * 0.5
	_kill(c)
	if reduced():
		c.scale = Vector2.ONE
		return
	var tw := c.create_tween()
	tw.tween_property(c, "scale", Vector2(T.SCALE_PUNCH, T.SCALE_PUNCH), T.DUR_PRESS) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(c, "scale", Vector2.ONE, T.DUR_HOVER) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	c.set_meta(META_TWEEN, tw)


static func _kill(c: Control) -> void:
	if c.has_meta(META_TWEEN):
		var tw: Variant = c.get_meta(META_TWEEN)
		if tw is Tween and (tw as Tween).is_valid():
			(tw as Tween).kill()
