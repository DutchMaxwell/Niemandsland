class_name CombatStage
extends CanvasLayer
## Pacing grill 2026-07-31 (maintainer): the central combat STAGE — one draggable card
## (top-centre, under the turn banner) that shows each combat phase with ALL its rule lines
## and makes the SOLO resolution WAIT there. Auto-beat (GraphicsSettings.combat_stage_hold_s,
## default 2.5 s), click on the card = next phase now, SPACE = pause to read, ◂/▸ browse the
## RUNNING activation (older history lives in the battle log's expandable lines). Solo-only
## by design — the grill ruled MP out: the stage paces the solo AI, and an online table has no AI seat to pace. Floats stay in
## parallel: they anchor AT the model, the stage explains centrally, same event stream.
## Headless is inert unless a test forces it; batch sweeps (selfplay) are always inert.

var enabled: bool = true
var hold_s: float = 2.5
var batch: bool = false             # selfplay/batch sweeps: always inert
var force_for_tests: bool = false   # e2e: headless is inert by default

var _headline := ""
var _phases: Array = []      # [{title, lines}] of the RUNNING activation (◂/▸ browse)
var _pending: Array = []     # rule lines collected since the last phase boundary
var _collecting := false
var _view := -1              # browse index; -1 = live
var _paused := false
var _run := 0                # the activation on the stage: every begin gets its own, abort raises it too
var _no := 0                 # every held phase takes the next number
var _done := 0               # the highest phase number that was let go (click, skip, abort)
var _holding := 0            # the phase whose wait is held now (0 = none)

var _panel: PanelContainer = null
var _head_label: Label = null
var _phase_label: Label = null
var _lines_label: Label = null
var _pause_btn: Button = null
var _fade: Tween = null
var _placed := false
var _moved := false
var _battle_log: BattleLogPanel
var _lesson_layout := false
var _drag_start := Vector2.INF
var _drag_offset := Vector2.ZERO
var _dragging := false


func active() -> bool:
	if not enabled:
		return false
	if force_for_tests:
		return true   # tests opt in explicitly — selfplay sweeps never set this
	return not batch and DisplayServer.get_name() != "headless"


## Opens the collection window for one activation and resets the browse history.
func activation_begin(headline: String) -> int:
	_run += 1
	if not active():
		return _run
	_headline = headline
	_phases = []
	_pending = []
	_view = -1
	_collecting = true
	return _run


## One rule line (main taps the battle log's COMBAT stream into this).
func collect(line: String) -> void:
	if _collecting and active():
		_pending.append(line)


## The pacing gate: closes the pending lines into a phase card and HOLDS — the beat elapses,
## the player clicks ahead, or the stage is inert. A phase with no lines is no beat at all.
func phase(title: String) -> void:
	if not active():
		_pending = []
		return
	if _pending.is_empty():
		return
	_no += 1
	var no := _no
	_phases.append({"title": title, "lines": _pending})
	_pending = []
	_view = -1
	_render()
	_holding = no
	var waited := 0.0
	while no > _done and (_paused or _view != -1 or waited < maxf(hold_s, 0.0)) and is_inside_tree():
		await PromptCard.next_frame(self)
		if not _paused and _view == -1:
			waited += get_process_delta_time()
	if _holding == no: _holding = 0


## Closes the collection window; the card lingers one beat, then fades (non-blocking).
## The history stays browsable until the next activation resets it.
func activation_end(run := -1) -> void:
	if run >= 0 and run != _run: return
	_collecting = false
	if _panel == null or not is_instance_valid(_panel):
		return
	_stop_fade()
	_fade = create_tween()
	_fade.tween_interval(maxf(hold_s, 1.0))
	_fade.tween_property(_panel, "modulate:a", 0.0, 0.5)
	_fade.tween_callback(_panel.hide)   # A transparent Control still intercepts pointer input.


## Stops the running fade, so a second one never runs beside the first.
func _stop_fade() -> void:
	if _fade != null and _fade.is_valid():
		_fade.kill()


## The table was replaced while a phase was held: the wait ends now (paused or not) and the card goes.
func abort() -> void:
	_done = _no
	_holding = 0
	_run += 1
	_paused = false
	_view = -1
	_collecting = false
	_pending = []
	_stop_fade()
	if _panel != null and is_instance_valid(_panel):
		_panel.hide()


## Click semantics: browsing → back to live; live hold → advance now.
func skip() -> void:
	if _view != -1:
		_view = -1
		_render()
		return
	_done = maxi(_done, _holding)


func toggle_pause() -> void:
	_paused = not _paused
	if _pause_btn != null and is_instance_valid(_pause_btn):
		_pause_btn.text = HouseStyle.GLYPH_PLAY if _paused else HouseStyle.GLYPH_PAUSE


## ◂/▸ through the running activation's phases; reaching the newest returns to live.
func browse(delta: int) -> void:
	if _phases.is_empty():
		return
	var live := _phases.size() - 1
	var cur := live if _view == -1 else _view
	var nxt := clampi(cur + delta, 0, live)
	_view = -1 if nxt == live else nxt
	_render()


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.keycode != KEY_SPACE:
		return
	if _holding != 0 and _panel != null and is_instance_valid(_panel) and _panel.visible:
		toggle_pause()
		get_viewport().set_input_as_handled()


func _render() -> void:
	_ensure_panel()
	_stop_fade()
	_panel.modulate.a = 1.0
	_panel.visible = true
	var idx := (_phases.size() - 1) if _view == -1 else _view
	if idx < 0 or idx >= _phases.size():
		return
	var ph := _phases[idx] as Dictionary
	_head_label.text = _headline
	_phase_label.text = "%s  (%d/%d)%s" % [str(ph["title"]), idx + 1, _phases.size(),
		("" if _view == -1 else "  — browsing")]
	var body := ""
	for l in (ph["lines"] as Array):
		body += "· %s\n" % str(l)
	_lines_label.text = body.strip_edges()
	if not _placed:
		_placed = true
		# The left column has 750 px at the minimum canvas width, including panel padding.
		_lines_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if _lesson_layout else TextServer.AUTOWRAP_OFF
		_lines_label.custom_minimum_size.x = 600 if _lesson_layout else 0
		call_deferred("_place_default")
	elif not _lesson_layout and not _moved:
		# A wider phase grows right over the dice tray unless we centre it again.
		# With the log open it may need the other side of the log.
		call_deferred("_place_default")


## Default spot: top-centre BELOW the three status lanes (banner 92 / toast 116 / peer 140 in main.gd,
## each ~26 px tall), so NACHTMAHR's turn banner stays readable; a drag wins from then on.
const DEFAULT_TOP := 172.0


## The instructions and Continue occupy the centre in Game School. Start beside them
## and keep the player's drag position until leaving the lesson.
func set_lesson_layout(on: bool) -> void:
	if _lesson_layout == on:
		return
	_lesson_layout = on
	_placed = false
	_moved = false


func bind_battle_log(panel: BattleLogPanel) -> void:
	_battle_log = panel
	panel.visibility_changed.connect(_place_default, CONNECT_DEFERRED)
	panel.resized.connect(_place_default, CONNECT_DEFERRED)


func _place_default() -> void:
	if _moved or not is_instance_valid(_panel):
		return
	_panel.reset_size()
	if _lesson_layout:
		_panel.position = Vector2(14, 72)
		return
	var vp := _panel.get_viewport_rect().size
	var pos := Vector2((vp.x - _panel.size.x) * 0.5, DEFAULT_TOP)
	if is_instance_valid(_battle_log) and _battle_log.is_visible_in_tree():
		var log_rect := _battle_log.get_global_rect()
		var left := log_rect.position.x - HouseStyle.GAP_SECTION - _panel.size.x
		var right := log_rect.end.x + HouseStyle.GAP_SECTION
		if left >= 0:
			pos.x = left
		elif right + _panel.size.x <= vp.x:
			pos.x = right
		else:
			pos.y = maxf(pos.y, log_rect.end.y + HouseStyle.GAP_SECTION)
	_panel.position = pos


func _ensure_panel() -> void:
	if _panel != null and is_instance_valid(_panel):
		return
	layer = 80
	_panel = PanelContainer.new()
	_panel.name = "CombatStageCard"
	HouseStyle.apply(_panel)   # the house window (maintainer D98 = a)
	_panel.gui_input.connect(_card_input)
	add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", HouseStyle.GAP_CONTROL)
	_panel.add_child(box)
	# The activation as the card's title, the phase as its gold key line, the rule lines as body text.
	_head_label = HouseStyle.label("", HouseStyle.EYEBROW)
	_head_label.uppercase = true
	box.add_child(_head_label)
	_phase_label = HouseStyle.label("", HouseStyle.NOTE)
	box.add_child(_phase_label)
	_lines_label = HouseStyle.label("", HouseStyle.BODY)
	box.add_child(_lines_label)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HouseStyle.GAP_CONTROL)
	box.add_child(row)
	# House glyphs: the UI font has no ◂ ⏸ ▸. House buttons take no focus, so a clicked ‖ never keeps
	# SPACE from the stage.
	row.add_child(_icon(HouseStyle.GLYPH_BACK, "Previous phase of this activation", browse.bind(-1)))
	_pause_btn = _icon(HouseStyle.GLYPH_PAUSE, "Pause the beat to read (SPACE)", toggle_pause)
	row.add_child(_pause_btn)
	row.add_child(_icon(HouseStyle.GLYPH_GO, "Next phase / back to live", browse.bind(1)))
	row.add_child(HouseStyle.label("click = next · SPACE = pause · drag to move", HouseStyle.CAPTION))


func _icon(glyph: String, tip: String, on_press: Callable) -> Button:
	var b := HouseStyle.button(glyph, HouseStyle.ICON, HouseStyle.ICON_BUTTON)
	b.custom_minimum_size.x = HouseStyle.ICON_BUTTON
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.tooltip_text = tip
	b.pressed.connect(on_press)
	return b


## LMB on the card: a short click advances, a moved press drags the card (deploy-box pattern).
func _card_input(ev: InputEvent) -> void:
	var mb := ev as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_drag_start = _panel.get_global_mouse_position()
			_drag_offset = _panel.position
			_dragging = false
		else:
			if not _dragging:
				skip()
			_drag_start = Vector2.INF
		return
	var mm := ev as InputEventMouseMotion
	if mm != null and _drag_start != Vector2.INF:
		var d := _panel.get_global_mouse_position() - _drag_start
		if _dragging or d.length() > 6.0:
			_dragging = true
			_moved = true
			_panel.position = _drag_offset + d
