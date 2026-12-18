class_name UiScaleCapture
extends RefCounted
## The capture behind the UI Scale ghost (#5085): a picture of the UI laid out at another content scale, without the
## board. It is the real new layout, not a scaled still (a still scaled about a corner puts corner-anchored panels in
## the wrong place): for two drawn frames the root's content scale is the proposed one (the second frame holds the
## refits windows queue for the frame after a resize), a transparent SubViewport with the UI's canvases attached draws
## the second frame, and the scale goes back right after that draw. A cover (a still of the frame before) hides both
## frames, so the new scale never flickers on screen, and it swallows mouse motion in between, so a slider drag never
## reads the new layout. Scales are content scale factors (1.0 = 100 %).

## Above every table and menu layer for the two frames a capture draws.
const COVER_LAYER := 128
## Canvas visibility layer for transient controls that disappear when the proposed scale takes effect.
const LIVE_ONLY := 1 << 19
## Frames a capture may take before it ends anyway (a window that stops drawing, e.g. minimised).
const MAX_FRAMES := 4


## The cover: a still of the last drawn frame on the top layer; mouse motion stops here while it shows.
class Cover extends CanvasLayer:
	func _input(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			get_viewport().set_input_as_handled()


## Draw the UI of `root` at content scale `value` without the board and hand the picture to `done` (null when the
## renderer draws nothing, as headless). `skip` = canvas layers left out. The live scale is back when `done` runs;
## it goes back to GraphicsSettings.ui_scale, so an Apply during the capture keeps the applied scale.
## The optional clear area is in live window pixels, so controls under it stay unobscured.
static func make(root: Window, value: float, skip: Array, done: Callable, clear_area := Rect2i()) -> void:
	var draws := DisplayServer.get_name() != "headless"   # headless never draws and has no images to read
	var cover := _cover(root) if draws else null
	var sv := SubViewport.new()
	sv.transparent_bg = true
	sv.canvas_cull_mask = root.canvas_cull_mask & ~LIVE_ONLY
	sv.disable_3d = true
	sv.size = root.size
	sv.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(sv)
	root.content_scale_factor = value
	var rid := sv.get_viewport_rid()
	var world_canvas := root.get_world_2d().canvas
	RenderingServer.viewport_attach_canvas(rid, world_canvas)
	RenderingServer.viewport_set_canvas_transform(rid, world_canvas, root.canvas_transform)
	var order := 0
	for node: Node in root.find_children("*", "CanvasLayer", true, false):
		var cl := node as CanvasLayer
		if cl == cover or skip.has(cl) or not cl.visible or cl.get_viewport() != root:
			continue
		RenderingServer.viewport_attach_canvas(rid, cl.get_canvas())
		RenderingServer.viewport_set_canvas_stacking(rid, cl.get_canvas(), cl.layer, order)
		RenderingServer.viewport_set_canvas_transform(rid, cl.get_canvas(), cl.get_final_transform())
		order += 1
	RenderingServer.viewport_set_global_canvas_transform(rid, root.get_final_transform())
	var count := [0, 0]   # [draws, frames]; lambdas capture by value, the arrays by reference
	var hooks := [Callable(), Callable()]   # [after draw, per frame]
	var finish := func() -> void:
		if not is_instance_valid(sv) or sv.is_queued_for_deletion():
			return
		if draws:
			RenderingServer.frame_post_draw.disconnect(hooks[0])
			root.get_tree().process_frame.disconnect(hooks[1])
		root.content_scale_factor = GraphicsSettings.ui_scale
		var image := sv.get_texture().get_image() if draws else null
		sv.queue_free()
		if cover:
			cover.queue_free()
		if done.is_valid():
			if image == null or image.is_empty():
				done.call(null)
				return
			if clear_area.has_area():
				image.fill_rect(clear_area, Color.TRANSPARENT)
			done.call(ImageTexture.create_from_image(image))
	if not draws:
		finish.call_deferred()   # nothing is ever drawn: undo within this process step
		return
	hooks[0] = func() -> void:
		count[0] += 1
		if count[0] == 1:
			sv.render_target_update_mode = SubViewport.UPDATE_ONCE   # the second draw holds the queued refits
		else:
			finish.call()
	hooks[1] = func() -> void:
		count[1] += 1
		if count[1] >= MAX_FRAMES:
			finish.call()
	RenderingServer.frame_post_draw.connect(hooks[0])
	root.get_tree().process_frame.connect(hooks[1])


## A window-filling picture under `parent` that lets input pass through.
static func full_screen(parent: Node, texture: Texture2D) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = texture
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(rect)
	return rect


## A still of the last drawn frame on the top layer, or null when there is none.
static func _cover(root: Window) -> CanvasLayer:
	var still := root.get_texture().get_image()
	if still == null or still.is_empty():
		return null
	var cover := Cover.new()
	cover.layer = COVER_LAYER
	full_screen(cover, ImageTexture.create_from_image(still))
	root.add_child(cover)
	return cover
