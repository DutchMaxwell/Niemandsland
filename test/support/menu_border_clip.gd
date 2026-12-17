extends RefCounted
## The menus' border clip audit (test support). For every visible Control under a page root and every state it can
## draw (normal, hover, focus, pressed), the DRAWN rect of that state's stylebox must lie inside the rect of every
## clipping ancestor of the control and inside its window. Otherwise the border, focus ring or rim is cut off at
## that edge (#5086: a hovered dropdown in Settings lost its right edge).
##
## The drawn rect is the control's rect as it stands in that state (UiMotion lifts a hovered or focused control by
## 1.02 around its centre: #5086's dropdown sat flush with its row's clipping edge and lifted 3 px past it), grown by
## the stylebox's expand margins: Godot draws a StyleBoxFlat's border
## INSIDE its rect, so a border width alone never reaches past the rect; a focus ring reaches out by its expand
## margins. A StyleBoxLine reaches out by its grow ends. Shadows are not counted (soft, outside the audit).
##
## Clipping: a Control with clip_contents clips its subtree to its rect. A ScrollContainer clips its content to its
## rect on an axis it does not scroll; on an axis it scrolls, the content can be scrolled into view, so only the
## content's own extent counts there. The chain stops at a top_level control or where the canvas items end (a
## CanvasLayer, a Window): above that nothing clips.

## The UI scales the audit runs at (GraphicsSettings.ui_scale, the root's content_scale_factor).
const SCALES: Array[float] = [0.8, 1.0, 1.5, 2.0]
## The windows the audit measures in, in px: the project's reference size and the smallest one the menus are drawn
## for. The project stretches canvas items, so a 16:9 window shows the same UI units in both; what differs is what
## a page reads from the real window: the compact forms below 800 px of height, the table setup's own size. A suite
## before may leave another size, so the audit pins it.
const WINDOWS: Array[Vector2i] = [Vector2i(1920, 1080), Vector2i(1280, 720)]
## The profile files a page may save while the audit runs (the UI scale among them), put back afterwards.
const PROFILE_FILES: Array[String] = ["user://graphics_settings.cfg", "user://menu.cfg"]
## State -> the stylebox names that draw it, first existing one wins (a panel draws its "panel" as its normal).
const STATES := {
	"normal": [&"normal", &"panel"],
	"hover": [&"hover"],
	"focus": [&"focus"],
	"pressed": [&"pressed"],
}
## A drawn rect may reach this far past its bound (screen pixels): anti-aliased edges feather half a pixel out.
const TOLERANCE_PX := 0.5


## Every offender under `root` as "page | window | path | state | scale | side +px" (the window as "1280x720", px in
## screen pixels at `scale`). A state is
## put on the control the way the player puts it there - the pointer enters, it takes focus, the button goes down -
## by its own signals, with Reduce Motion on so the hover lift (UiMotion: 1.02) lands at once; then it is taken off.
static func audit(page: String, root: Node, scale: float) -> Array[String]:
	var out: Array[String] = []
	var window := window_name((Engine.get_main_loop() as SceneTree).root.size)
	var settings: Node = (Engine.get_main_loop() as SceneTree).root.get_node_or_null("GraphicsSettings")
	var calm_before: bool = settings.reduce_motion if settings != null else false
	if settings != null:
		settings.reduce_motion = true
	var nodes: Array[Node] = [root]
	nodes.append_array(root.find_children("*", "Control", true, false))
	for node: Node in nodes:
		var c := node as Control
		if c == null or not c.is_visible_in_tree() or c.size.x <= 0.0 or c.size.y <= 0.0:
			continue
		for state: String in STATES:
			if not _can_draw(c, state):
				continue
			var box := _box(c, state)
			if box == null:
				continue
			_enter(c, state, true)
			var over := overflow(c, box, scale)
			_enter(c, state, false)
			if not over.is_empty():
				out.append("%s | %s | %s | %s | %.1f | %s" % [page, window, stable_path(root, c), state, scale,
						_sides(over)])
	if settings != null:
		settings.reduce_motion = calm_before
	return out


## The stylebox `c` draws in `state`: the state's own, else its normal one (a hovered panel keeps its panel); null for
## a control that draws no box.
static func _box(c: Control, state: String) -> StyleBox:
	for box_name: StringName in STATES[state] + STATES["normal"]:
		if c.has_theme_stylebox(box_name):
			return c.get_theme_stylebox(box_name)
	return null


## Put `state` on `c` (on = true) or take it off, through the signals the engine sends for it.
static func _enter(c: Control, state: String, on: bool) -> void:
	match state:
		"hover":
			(c.mouse_entered if on else c.mouse_exited).emit()
		"focus":
			(c.focus_entered if on else c.focus_exited).emit()
		"pressed":
			((c as BaseButton).button_down if on else (c as BaseButton).button_up).emit()


## Whether `c` ever draws `state`: hover where the pointer reaches it, pressed on an enabled button, focus on a control
## that takes focus.
static func _can_draw(c: Control, state: String) -> bool:
	var enabled := not (c is BaseButton and (c as BaseButton).disabled)
	match state:
		"focus":
			return c.focus_mode != Control.FOCUS_NONE and enabled
		"hover":
			return c.mouse_filter != Control.MOUSE_FILTER_IGNORE and enabled
		"pressed":
			return c is BaseButton and enabled and c.mouse_filter != Control.MOUSE_FILTER_IGNORE
	return true


## Left, top, right, bottom: how far `box` draws past the control's rect (logical pixels).
static func reach(box: StyleBox) -> Array[float]:
	if box is StyleBoxFlat:
		var f := box as StyleBoxFlat
		return [f.expand_margin_left, f.expand_margin_top, f.expand_margin_right, f.expand_margin_bottom]
	if box is StyleBoxTexture:
		var t := box as StyleBoxTexture
		return [t.expand_margin_left, t.expand_margin_top, t.expand_margin_right, t.expand_margin_bottom]
	if box is StyleBoxLine:
		var l := box as StyleBoxLine
		return [0.0, l.grow_begin, 0.0, l.grow_end] if l.vertical else [l.grow_begin, 0.0, l.grow_end, 0.0]
	return [0.0, 0.0, 0.0, 0.0]


## The control's drawn rect for `box`, in its viewport's canvas coordinates: its rect as scaled now (a hover lift
## included), grown by the box's reach at that scale.
static func drawn_rect(c: Control, box: StyleBox) -> Rect2:
	var r := reach(box)
	var k := c.get_global_transform().get_scale()
	return c.get_global_rect().grow_individual(r[0] * k.x, r[1] * k.y, r[2] * k.x, r[3] * k.y)


## How far the drawn rect passes each edge of its bounds, in screen pixels at `scale`: {"left": px, ...}; a side
## within TOLERANCE_PX is left out, so an empty result means the whole drawing is inside.
static func overflow(c: Control, box: StyleBox, scale: float) -> Dictionary:
	var drawn := drawn_rect(c, box)
	var bounds := clip_bounds(c)
	var over := {}
	for b: Rect2 in bounds:
		for side: String in ["left", "top", "right", "bottom"]:
			var px := 0.0
			match side:
				"left": px = b.position.x - drawn.position.x
				"top": px = b.position.y - drawn.position.y
				"right": px = drawn.end.x - b.end.x
				"bottom": px = drawn.end.y - b.end.y
			over[side] = maxf(float(over.get(side, 0.0)), px * scale)
	for side: String in over.keys():
		if float(over[side]) <= TOLERANCE_PX:
			over.erase(side)
	return over


static func _sides(over: Dictionary) -> String:
	var parts: Array[String] = []
	for side: String in ["left", "top", "right", "bottom"]:
		if over.has(side):
			parts.append("%s +%.1f" % [side, float(over[side])])
	return ", ".join(parts)


## The rects `c`'s drawing must stay in: every clipping ancestor's (each one clips what the one inside it lets
## through) and its window's visible rect. Past a ScrollContainer that scrolls an axis, that axis is bounded by the
## scrolled content's extent only: whatever lies in it can be scrolled into the view, and the view itself is audited
## as a control of its own.
static func clip_bounds(c: Control) -> Array[Rect2]:
	var bounds: Array[Rect2] = []
	var free_x := false   # an axis a ScrollContainer below already scrolls
	var free_y := false
	var top_reached := c.top_level
	var p := c.get_parent()
	while p is Control and not top_reached:
		var pc := p as Control
		if pc is ScrollContainer:
			var scroll := pc as ScrollContainer
			bounds.append(_widen(_scroll_bound(scroll, c), free_x, free_y))
			free_x = free_x or scroll.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
			free_y = free_y or scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
		elif pc.clip_contents:
			bounds.append(_widen(pc.get_global_rect(), free_x, free_y))
		top_reached = pc.top_level
		p = p.get_parent()
	bounds.append(_widen(c.get_viewport().get_visible_rect(), free_x, free_y))
	return bounds


## `r` with no limit on the axes `free_x` / `free_y`.
static func _widen(r: Rect2, free_x: bool, free_y: bool) -> Rect2:
	const FAR := 1.0e7
	if free_x:
		r = Rect2(-FAR, r.position.y, 2.0 * FAR, r.size.y)
	if free_y:
		r = Rect2(r.position.x, -FAR, r.size.x, 2.0 * FAR)
	return r


static func _scroll_bound(scroll: ScrollContainer, c: Control) -> Rect2:
	var view := scroll.get_global_rect()
	var content: Control = null
	for child in scroll.get_children():
		if child is Control and not child is ScrollBar and (child == c or (child as Control).is_ancestor_of(c)):
			content = child as Control
	if content == null:
		return view
	# Scrolled to an end, the content stops at the panel's content margin, so that margin is visible room past it.
	var room := scroll.get_theme_stylebox(&"panel")
	var k := content.get_global_transform().get_scale()
	var extent := content.get_global_rect()
	if room != null:
		extent = extent.grow_individual(room.get_margin(SIDE_LEFT) * k.x, room.get_margin(SIDE_TOP) * k.y,
				room.get_margin(SIDE_RIGHT) * k.x, room.get_margin(SIDE_BOTTOM) * k.y)
	var x0 := view.position.x
	var x1 := view.end.x
	var y0 := view.position.y
	var y1 := view.end.y
	if scroll.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
		x0 = minf(x0, extent.position.x)
		x1 = maxf(x1, extent.end.x)
	if scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
		y0 = minf(y0, extent.position.y)
		y1 = maxf(y1, extent.end.y)
	return Rect2(x0, y0, x1 - x0, y1 - y0)


## A path from `root` to `c` that is the same on every run: an engine-made name ("@HBoxContainer@123") becomes the
## class and the index among its siblings.
static func stable_path(root: Node, c: Node) -> String:
	var parts: Array[String] = []
	var n := c
	while n != null and n != root:
		var name := str(n.name)
		parts.push_front("%s#%d" % [n.get_class(), n.get_index()] if name.begins_with("@") else name)
		n = n.get_parent()
	return "/".join(parts) if not parts.is_empty() else str(root.name)


## The window as a finding and a known-offender line name it: "1280x720".
static func window_name(size: Vector2i) -> String:
	return "%dx%d" % [size.x, size.y]


## Pins the window to the first of WINDOWS and keeps what the audit changes (window, UI scale, profile files) for `unpin`.
static func pin(tree: SceneTree) -> Dictionary:
	var files := {}
	for path: String in PROFILE_FILES:
		files[path] = FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else null
	var kept := {"size": tree.root.size, "scale": tree.root.content_scale_factor, "ui_scale": GraphicsSettings.ui_scale,
			"files": files}
	tree.root.size = WINDOWS[0]
	return kept


## Puts back what `pin` kept.
static func unpin(tree: SceneTree, kept: Dictionary) -> void:
	tree.root.size = kept["size"]
	tree.root.content_scale_factor = kept["scale"]
	GraphicsSettings.ui_scale = kept["ui_scale"]
	var files: Dictionary = kept["files"]
	for path: String in files:
		if files[path] == null:
			DirAccess.remove_absolute(path)
		else:
			FileAccess.open(path, FileAccess.WRITE).store_string(files[path])
