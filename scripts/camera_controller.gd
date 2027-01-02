extends Node3D
## Camera controller with orbit, pan, and zoom functionality
## Optimized for tabletop gaming view
## Supports WASD movement and Q/E rotation

@export var rotation_speed: float = 0.005
@export var pan_speed: float = 0.005  # Pan speed for mouse camera movement
@export var keyboard_pan_speed: float = 0.75  # Pan speed for WASD movement
@export var keyboard_rotation_speed: float = 90.0  # Rotation speed for Q/E (degrees per second)
@export var zoom_speed: float = 0.12  # Zoom step as a fraction of current distance
@export var min_zoom: float = 0.06  # Minimum zoom distance (close-up on a single model)
@export var max_zoom: float = 25.0  # Maximum zoom for larger tables
@export var min_pitch: float = -80.0  # degrees
@export var max_pitch: float = -10.0  # degrees

var _camera: Camera3D
var _current_zoom: float = 10.0  # Default zoom distance
var _pitch: float = -45.0  # degrees
var _yaw: float = 0.0  # degrees
var _target_position: Vector3 = Vector3.ZERO
## The start view's distance as a share of the table diagonal (adjust_for_table_size). A generated board sets its own while it is on the table (BoardgenGreybox,
## texture plan step 10 / D-TEX3), so every reset of the view keeps it.
const TABLE_VIEW_FACTOR := 0.95
var table_view_factor := TABLE_VIEW_FACTOR
## Degrees the start view tilts down about the camera's own position, so a board's near rim and its tallest piece frame the picture evenly (set by the board).
## The pivot then sits on the table's centre axis below the top - the framing holds at every yaw - and is lifted onto the table along the view ray at the first move.
var table_view_tilt := 0.0
var _tilt_pending := false
var _is_rotating: bool = false
var _is_panning: bool = false
var _last_mouse_pos: Vector2 = Vector2.ZERO
var _photo := false

## Cinematic depth of field ("tilt-shift"): production counterpart of the reference
## scene's zoom-driven DOF. On every preset the whole table is sharp while zoomed out;
## the blur only fades in as the camera zooms in close. Controlled by GraphicsSettings.tilt_shift.
const TILT_SHIFT_MAX_AMOUNT := 0.045        # Low/Performance peak (unchanged)
const TILT_SHIFT_MAX_AMOUNT_FOCUS := 0.035  # Medium+ peak: same fade rule, deliberately weaker (maintainer 11.10.)
const TILT_SHIFT_FADE_NEAR := 0.35  # full blur at/below this camera distance (m)
const TILT_SHIFT_FADE_FAR := 0.95   # no blur at/above this camera distance (m)

var _tilt_shift_enabled: bool = false
var _camera_attributes: CameraAttributesPractical

# WASD movement state
var _move_direction: Vector2 = Vector2.ZERO
var _rotation_direction: float = 0.0

# Performance: Dirty flag to avoid unnecessary camera updates
var _transform_dirty: bool = true
## While a venue stands round the table (it sets this box), the camera stays inside its room: the pivot is held in this box's footprint and the
## camera pulled in along its view ray to the box (world space). An empty box = no limit beyond the zoom and pitch limits.
var camera_box := AABB()


func _ready() -> void:
	_camera = $Camera3D
	# Small near plane so close-up zoom doesn't clip into miniatures (they are only
	# a few cm tall, far below the default 0.05 m near plane).
	if _camera:
		_camera.near = 0.01
	_camera_attributes = CameraAttributesPractical.new()
	_camera_attributes.dof_blur_far_enabled = true
	_camera_attributes.dof_blur_far_distance = 0.55
	_camera_attributes.dof_blur_far_transition = 0.55
	_camera_attributes.dof_blur_near_enabled = true
	_camera_attributes.dof_blur_near_distance = 0.10
	_camera_attributes.dof_blur_near_transition = 0.12
	_camera_attributes.dof_blur_amount = 0.0
	var graphics := get_node_or_null("/root/GraphicsSettings")
	if graphics != null:
		_tilt_shift_enabled = graphics.tilt_shift
		graphics.settings_applied.connect(func(_preset: String) -> void: _update_tilt_shift())
		# Calm mode forces tilt-shift off; follow it live so the DOF drops at once.
		graphics.calm_mode_changed.connect(func() -> void: set_tilt_shift_enabled(graphics.tilt_shift))
	set_tilt_shift_enabled(_tilt_shift_enabled)
	_mark_dirty()


func _process(delta: float) -> void:
	# Handle WASD keyboard movement (only when Shift is NOT pressed to avoid conflicts)
	_move_direction = Vector2.ZERO
	_rotation_direction = 0.0

	# Movement is POLLED via Input.is_key_pressed, which bypasses GUI focus — so a
	# focused text field (e.g. the chat input) would otherwise still pan the camera.
	# Freeze movement while any LineEdit has focus.
	if get_viewport().gui_get_focus_owner() is LineEdit:
		return

	# Skip WASD if Shift is held (used for other shortcuts like Shift+A, Shift+R)
	if not Input.is_key_pressed(KEY_SHIFT):
		if Input.is_key_pressed(KEY_W):
			_move_direction.y += 1.0
		if Input.is_key_pressed(KEY_S):
			_move_direction.y -= 1.0
		if Input.is_key_pressed(KEY_A):
			_move_direction.x -= 1.0
		if Input.is_key_pressed(KEY_D):
			_move_direction.x += 1.0

	# Q/E for rotation
	if Input.is_key_pressed(KEY_Q):
		_rotation_direction = 1.0
	if Input.is_key_pressed(KEY_E):
		_rotation_direction = -1.0

	# Apply movement if any direction is pressed
	if _move_direction != Vector2.ZERO:
		_keyboard_pan(_move_direction.normalized(), delta)

	# Apply rotation if Q or E is pressed
	if _rotation_direction != 0.0:
		_yaw += _rotation_direction * keyboard_rotation_speed * delta
		_mark_dirty()

	# Performance: Only update transform when dirty (something changed)
	if _transform_dirty:
		_apply_camera_transform()
		_transform_dirty = false
	# A selected miniature can move while the camera stays still.
	_update_tilt_shift()


## Mark transform as needing update (call instead of direct _update_camera_transform)
func _mark_dirty() -> void:
	if _tilt_pending and _target_position.y < 0.0:   # the first move after a tilted start view: the camera stays put, the pivot moves up its view ray onto the table
		var to_camera := Vector3(0.0, -sin(deg_to_rad(_pitch)), cos(deg_to_rad(_pitch))).rotated(Vector3.UP, deg_to_rad(_yaw))
		var t := -_target_position.y / to_camera.y
		_target_position += to_camera * t
		_current_zoom -= t
	_tilt_pending = false
	_transform_dirty = true


## Centre the orbit pivot on a world position (e.g. a unit centroid from the unit-card dock).
func focus_on(world_pos: Vector3) -> void:
	_target_position = world_pos
	_mark_dirty()


## Watch the acting unit, then return to the previous centre unless the player panned.
## Use the target because a focus request can still be waiting for its first frame.
func focus_for_reply(world_pos: Vector3) -> Callable:
	var previous := _target_position
	focus_on(world_pos)
	return func() -> void:
		if _target_position.is_equal_approx(world_pos):
			# The next activation can start before the next camera process tick.
			frame_view(previous, get_zoom())


## NACHTMAHR's turn (acceptance 0.3.16, maintainer 18.12.): the player's centre before the turn and the last centre
## the AI looked at. When the turn ends, the view goes back to the player's centre unless the player moved it away from
## the AI's last centre in the meantime. null outside an AI turn / before its first focus.
var _away_home: Variant = null
var _away_last: Variant = null


## The AI's turn begins: remember the player's centre (a nested begin keeps the first).
func begin_away() -> void:
	if _away_home == null:
		_away_home = _target_position
		_away_last = null


## The AI looks at `world_pos` during its turn (outside a turn this is a plain focus_on).
func focus_away(world_pos: Vector3) -> void:
	if _away_home != null:
		_away_last = world_pos
	focus_on(world_pos)


## The AI's turn ends: back to the player's centre at the current zoom, unless the player panned or nothing was focused.
func end_away() -> void:
	var home: Variant = _away_home
	var last: Variant = _away_last
	_away_home = null
	_away_last = null
	if home != null and last != null and _target_position.is_equal_approx(last):
		frame_view(home, get_zoom())


## Check if mouse is over a scrollable UI element (to prevent zoom when scrolling menus).
##
## SURVIVES the move to _unhandled_input, unlike every other hand-rolled UI guard in this project.
## Control.mouse_force_pass_scroll_events defaults to TRUE, so MOUSE_FILTER_STOP does NOT stop wheel
## events: they walk the whole chain and are consumed only if a control calls accept_event().
## Measured on 4.6.2 — wheel over a STOP PanelContainer/Button: nothing consumed; over a
## ScrollContainer whose content FITS: nothing consumed; over one that can actually scroll: only the
## PRESS half is consumed, the release still arrives here. Since the branches below zoom on both
## halves, dropping this guard would zoom the camera half a notch per tick while scrolling a menu.
func _is_mouse_over_scrollable_ui() -> bool:
	if _photo: return false
	var mouse_pos = get_viewport().get_mouse_position()

	# Find the UI layer and check for visible scroll containers
	var ui_layer = get_tree().root.find_child("UI", true, false)
	if not ui_layer:
		return false

	# Check LeftPanelScroll (hamburger menu)
	var left_panel = ui_layer.find_child("LeftPanelScroll", true, false)
	if left_panel and left_panel is Control and left_panel.visible:
		if left_panel.get_global_rect().has_point(mouse_pos):
			return true

	# Check any other visible ScrollContainers
	for child in ui_layer.get_children():
		if _check_scroll_container_recursive(child, mouse_pos):
			return true

	return false


## Recursively check if mouse is over any visible ScrollContainer
func _check_scroll_container_recursive(node: Node, mouse_pos: Vector2) -> bool:
	if node is ScrollContainer and node.visible:
		if node.get_global_rect().has_point(mouse_pos):
			return true

	for child in node.get_children():
		if _check_scroll_container_recursive(child, mouse_pos):
			return true

	return false


## Camera control lives in _unhandled_input, NEVER in _input. Godot dispatches
##     _input group  →  GUI (Control._gui_input)  →  _unhandled_input group
## and aborts as soon as the event is handled, so by the time we run, any Control that owns this
## click has already consumed it. In _input the RMB/MMB branches below had no UI check at all:
## right-clicking any HUD button jerked the camera into an orbit, and middle-clicking one panned it.
## The engine now answers "is the pointer over UI?" per event, freshly and correctly.
## The wheel is the one exception — see _is_mouse_over_scrollable_ui.
func _unhandled_input(event: InputEvent) -> void:
	# Handle mouse button events
	if event is InputEventMouseButton:
		var mouse_event = event as InputEventMouseButton

		# Right click for rotation
		if mouse_event.button_index == MOUSE_BUTTON_RIGHT:
			_is_rotating = mouse_event.pressed
			if mouse_event.pressed:
				_last_mouse_pos = mouse_event.position

		# Middle click for panning
		elif mouse_event.button_index == MOUSE_BUTTON_MIDDLE:
			_is_panning = mouse_event.pressed
			if mouse_event.pressed:
				_last_mouse_pos = mouse_event.position

		# Scroll wheel for zoom - but NOT when mouse is over UI
		elif mouse_event.button_index == MOUSE_BUTTON_WHEEL_UP:
			if not _is_mouse_over_scrollable_ui():
				_zoom(-zoom_speed)
		elif mouse_event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if not _is_mouse_over_scrollable_ui():
				_zoom(zoom_speed)

	# NOTE: mouse MOTION is deliberately not handled here — see _input below.


## Mouse MOTION cannot ride along in _unhandled_input, and this is the one place the measured design
## was wrong. Godot routes motion to gui_find_control(pos) whenever gui.mouse_focus is NULL — which is
## exactly the state during a drag that STARTED on the table — and a MOUSE_FILTER_STOP ancestor then
## consumes it. Measured on 4.6.2: a right-drag orbit sweeping from the table across the dice panel
## loses half its motion events at stage 3, so the camera silently stops turning mid-sweep over the
## bottom-right quadrant. A gesture that is ALREADY live therefore claims motion here in stage 1; the
## button that starts it still faces the UI in _unhandled_input, so right-clicking a HUD button still
## does not begin an orbit.
func _input(event: InputEvent) -> void:
	if not (_is_rotating or _is_panning):
		return
	var motion_event := event as InputEventMouseMotion
	if motion_event == null:
		return
	if _is_rotating:
		_rotate_camera(motion_event.relative)
	else:
		_pan_camera(motion_event.relative)


func is_held() -> bool:
	return _is_rotating or _is_panning or _move_direction != Vector2.ZERO


func release_held_buttons() -> void:
	_is_rotating = false
	_is_panning = false


func _rotate_camera(delta: Vector2) -> void:
	_yaw -= delta.x * rotation_speed * 100
	_pitch -= delta.y * rotation_speed * 100
	_pitch = clamp(_pitch, min_pitch, max_pitch)
	_mark_dirty()


func _pan_camera(delta: Vector2) -> void:
	# Calculate pan direction based on camera orientation (mouse pan)
	var right = _camera.global_transform.basis.x
	var forward = -_camera.global_transform.basis.z
	forward.y = 0
	forward = forward.normalized()

	var pan_delta = (-right * delta.x + forward * delta.y) * pan_speed
	_target_position += pan_delta
	_mark_dirty()


func _keyboard_pan(direction: Vector2, delta: float) -> void:
	# Calculate pan direction based on camera view direction (not world coordinates)
	# Use the pivot's rotation (yaw) to determine forward/right in world space
	var camera_basis = global_transform.basis
	var right = camera_basis.x  # Local X is right
	var forward = -camera_basis.z  # Local -Z is forward

	# Flatten to horizontal plane
	right.y = 0
	forward.y = 0
	right = right.normalized()
	forward = forward.normalized()

	var pan_delta = (right * direction.x + forward * direction.y) * keyboard_pan_speed * delta
	_target_position += pan_delta
	_mark_dirty()


func _zoom(amount: float) -> void:
	# Proportional zoom: each scroll changes distance by a fraction of the current
	# distance, so it stays smooth from table overview down to a single model.
	_current_zoom = clamp(_current_zoom * (1.0 + amount), min_zoom, max_zoom)
	_mark_dirty()


## Actually apply the camera transform (called only when dirty)
func _apply_camera_transform() -> void:
	if camera_box.has_volume():
		_target_position.x = clampf(_target_position.x, camera_box.position.x, camera_box.end.x)
		_target_position.z = clampf(_target_position.z, camera_box.position.z, camera_box.end.z)
		var out := Vector3(0.0, -sin(deg_to_rad(_pitch)), cos(deg_to_rad(_pitch))).rotated(Vector3.UP, deg_to_rad(_yaw))
		_current_zoom = clampf(_current_zoom, min_zoom, maxf(box_reach(_target_position, out, camera_box), min_zoom))
	# Update pivot position
	global_position = _target_position

	# Update pivot rotation (yaw only)
	rotation_degrees.y = _yaw

	# Update camera position and rotation (pitch and distance)
	if _camera:
		var pitch_rad = deg_to_rad(_pitch)
		var offset = Vector3(0, -sin(pitch_rad), cos(pitch_rad)) * _current_zoom
		_camera.position = offset
		_camera.look_at(_target_position, Vector3.UP)
		_update_tilt_shift()


## How far from `from` along the unit direction `dir` the box still holds (from inside or under it: the pivot lies on the board, below the box).
static func box_reach(from: Vector3, dir: Vector3, box: AABB) -> float:
	var reach := INF
	for axis in 3:
		if dir[axis] > 0.0001:
			reach = minf(reach, (box.end[axis] - from[axis]) / dir[axis])
		elif dir[axis] < -0.0001:
			reach = minf(reach, (box.position[axis] - from[axis]) / dir[axis])
	return maxf(reach, 0.0)


## Enable/disable the cinematic depth of field at runtime (Settings toggle).
func set_tilt_shift_enabled(enabled: bool) -> void:
	_tilt_shift_enabled = enabled
	if _camera == null:
		return
	if enabled:
		_camera.attributes = _camera_attributes
		_update_tilt_shift()
	else:
		_camera.attributes = null


## Zoom-fade depth of field on every preset: sharp at the normal/overview distance (the
## table stays readable), the blur fading in only as the camera moves in close. Medium+
## peaks weaker than Low, and never holds a band at the normal play distance any more.
func _update_tilt_shift() -> void:
	if not _tilt_shift_enabled or _camera_attributes == null:
		return
	_camera_attributes.dof_blur_near_distance = 0.10
	_camera_attributes.dof_blur_near_transition = 0.12
	_camera_attributes.dof_blur_far_distance = 0.55
	_camera_attributes.dof_blur_far_transition = 0.55
	var peak := TILT_SHIFT_MAX_AMOUNT
	var graphics := get_node_or_null("/root/GraphicsSettings")
	if graphics != null and int(graphics.current_preset) >= GraphicsSettings.QualityPreset.MEDIUM:
		peak = TILT_SHIFT_MAX_AMOUNT_FOCUS
	var fade := 1.0 - smoothstep(TILT_SHIFT_FADE_NEAR, TILT_SHIFT_FADE_FAR, _current_zoom)
	_camera_attributes.dof_blur_amount = peak * fade


## Reset camera to default view
func reset_view() -> void:
	_target_position = Vector3.ZERO
	_pitch = -45.0
	_yaw = 0.0
	_current_zoom = 10.0  # Default zoom distance
	_mark_dirty()


## Set zoom level with automatic clamping
## @param zoom: New zoom distance in meters
func set_zoom(zoom: float) -> void:
	_current_zoom = clamp(zoom, min_zoom, max_zoom)
	_mark_dirty()


## Set the orbit centre and distance in metres before a caller records the opening view.
func frame_view(centre: Vector3, distance_m: float) -> void:
	focus_on(centre)
	set_zoom(distance_m)
	_apply_camera_transform()
	_transform_dirty = false


## Get current zoom level
## @return: Current zoom distance in meters
func get_zoom() -> float:
	return _current_zoom


## Adjust camera for table size
## @param table_size_feet: Table dimensions in feet
## @param factor: the start distance as a share of the table diagonal; <= 0 = `table_view_factor` (0.95, or a generated board's while it is on the table)
func adjust_for_table_size(table_size_feet: Vector2, factor := -1.0) -> void:
	var table_diagonal_feet = table_size_feet.length()
	var table_diagonal_meters = table_diagonal_feet * 0.3048
	var target_zoom = table_diagonal_meters * (factor if factor > 0.0 else table_view_factor)
	set_zoom(target_zoom)
	if table_view_tilt != 0.0:   # the same camera position, aimed lower: a steeper pitch, the pivot on the centre axis below the table, the zoom out to it
		var p := deg_to_rad(-_pitch)
		var tilted := p + deg_to_rad(table_view_tilt)
		_target_position.y -= _current_zoom * (cos(p) * tan(tilted) - sin(p))
		_current_zoom = _current_zoom * cos(p) / cos(tilted)
		_pitch = -rad_to_deg(tilted)
		_tilt_pending = true
