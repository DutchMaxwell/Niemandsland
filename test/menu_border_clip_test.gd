extends GdUnitTestSuite
## No control's drawn border is clipped in the main menu scene (#5086): every page reachable without a network -
## the menu and its routes, Settings with every page, the lesson page, Play online, Load, the table setup with its
## opponent / army list and layout steps, Credits, Quit and a notice card - in every window and at every UI scale of
## the audit, for
## every state a control draws (test/support/menu_border_clip.gd). An offender fails unless it is on the known list
## (test/fixtures/menu_border_clip_known.txt, a list that may only shrink); a listed offender that is gone fails too,
## so a fix takes its line off. test_the_audit_names_a_clipped_focus_ring proves the audit can fail.

const Clip := preload("res://test/support/menu_border_clip.gd")
const KNOWN := "res://test/fixtures/menu_border_clip_known.txt"
const AREA := "menu"
## The load page lists the test's own saves, as many as the autosave keeps: the player's save folder never decides
## what the audit measures.
const SAVES := "user://menu_border_clip_saves"
## The saves' shown date, the same on every machine and day (a row's width follows its date's digits): 15 Jun 2026,
## 12:00 plus one minute per slot, as the save list shows it (its clock is the system's offset of today).
const SHOWN_AT := 1781524800

class MenuTransitionProbe extends "res://scripts/startup_menu.gd":
	func _transition_to_game() -> void:
		pass

var _kept := {}


func before_test() -> void:
	_kept = Clip.pin(get_tree())
	GameSystem.remember_pick("gf")


func after_test() -> void:
	Clip.unpin(get_tree(), _kept)


## The UI scale as the Settings slider sets it, without saving it to the profile.
func _set_scale(scale: float) -> void:
	get_tree().root.content_scale_factor = scale
	GraphicsSettings.ui_scale = scale


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
	await get_tree().process_frame


## Offenders keyed "window | path | state | scale" (a control seen on several pages counts once, on the first page).
func _audit(page: String, root: Node, found: Dictionary) -> void:
	for line: String in Clip.audit(page, root, get_tree().root.content_scale_factor):
		var parts := line.split(" | ")
		var key := " | ".join([parts[1], parts[2], parts[3], parts[4]])
		if not found.has(key):
			found[key] = line


func _menu_pages(scale: float, found: Dictionary) -> void:
	_set_scale(scale)
	var menu: Control = load("res://scenes/startup_menu.tscn").instantiate()
	menu.set_script(MenuTransitionProbe)
	add_child(menu)
	menu.setup_lists = false
	menu.online_hub_lists = false
	await _wait(1.0)
	_audit("main", menu, found)
	for key: String in menu.view.routes:
		menu.view.show_route(key)
		await _wait(0.4)
		_audit("route %s" % key, menu, found)
		menu.view.close_route()
		await _wait(0.4)
	menu._on_settings_pressed()
	await _wait(0.3)
	for page: String in menu._settings.PAGES:
		menu._settings.show_page(page)
		await _wait(0.1)
		_audit("settings %s" % page, menu, found)
	menu._settings.hide()
	for opener: Callable in [menu._open_learn_page.bind(false), menu._open_online_hub]:
		opener.call()
		await _wait(0.4)
		_audit("page %s" % menu.view.page_open.get_class(), menu, found)
		menu.view.close_page()
		await _wait(0.2)
	DirAccess.make_dir_recursive_absolute(SAVES)
	for slot in AutosaveController.SLOTS:
		# The facts a real save shows (system, round, biome, size): a row's height depends on them.
		var save := {"game_state": {"game_system": "gf", "current_round": slot + 1},
				"table": {"biome": TableSizeDialog.BIOMES.keys()[0], "size_feet": [6, 4]}}
		var path := SAVES.path_join("autosave_%d.nml" % (slot + 1))
		FileAccess.open(path, FileAccess.WRITE).store_string(JSON.stringify(save))
		_stamp(path, SHOWN_AT + slot * 60)
	menu._on_load_battle_pressed(SAVES)
	await _wait(0.4)
	_audit("load", menu, found)
	menu._save_browser.close()
	for file in DirAccess.get_files_at(SAVES):
		DirAccess.remove_absolute(SAVES.path_join(file))
	DirAccess.remove_absolute(SAVES)
	menu.start_battle_btn.pressed.emit()
	await _wait(0.6)
	_audit("setup", menu, found)
	for state: String in ["who", "layout"]:
		menu._table_setup._show_state(state)
		await _wait(0.3)
		_audit("setup %s" % state, menu, found)
	menu._table_setup._on_close()
	await _wait(0.4)
	menu._on_credits_pressed()
	menu._on_exit_pressed()
	await _wait(0.4)
	_audit("credits and quit", menu, found)
	menu.free()
	await _wait(0.1)


func test_the_menu_pages_keep_every_border_inside(timeout := 900000) -> void:
	var found := {}
	for window: Vector2i in Clip.WINDOWS:
		get_tree().root.size = window
		for scale: float in Clip.SCALES:
			await _menu_pages(scale, found)
	var known := known_offenders(AREA)
	var new_lines: Array[String] = []
	for key: String in found:
		if not known.has(key):
			new_lines.append(found[key])
	var gone: Array[String] = []
	for key: String in known:
		if not found.has(key):
			gone.append(key)
	new_lines.sort()
	assert_array(new_lines).override_failure_message(
			"clipped borders (page | window | node | state | UI scale | screen px over):\n" + "\n".join(new_lines)).is_empty()
	assert_array(gone).override_failure_message(
			"fixed, take these lines off %s:\n%s" % [KNOWN, "\n".join(gone)]).is_empty()


## The audit must see a focus ring that reaches past a clipping parent, and stay quiet once the parent leaves room.
func test_the_audit_names_a_clipped_focus_ring() -> void:
	var holder := Control.new()
	holder.clip_contents = true
	holder.size = Vector2(200, 60)
	add_child(holder)
	var button := Button.new()
	button.size = Vector2(200, 40)
	button.position = Vector2(0, 10)
	var ring := StyleBoxFlat.new()
	ring.set_expand_margin_all(3)
	button.add_theme_stylebox_override(&"focus", ring)
	button.set_meta(UiMotion.META_FLAT, true)   # no hover lift (every button gets one): only the ring is measured
	holder.add_child(button)
	await get_tree().process_frame
	var lines := Clip.audit("probe", holder, 1.0)
	assert_int(lines.size()).is_equal(1)
	assert_str(lines[0] if not lines.is_empty() else "").contains("focus").contains("left +3.0").contains("right +3.0")
	button.size.x = 194
	button.position.x = 3
	await get_tree().process_frame
	assert_array(Clip.audit("probe", holder, 1.0)).is_empty()
	holder.free()


## A finding names its window: a button past the right edge of a 1280 x 720 window is named with that window, and
## not once it is back inside. (The project stretches canvas items: a 16:9 window shows 1920 x 1080 UI units at UI
## scale 1.0 whatever its pixels, so the edge is the visible rect's.)
func test_the_audit_names_the_window_of_a_finding() -> void:
	get_tree().root.size = Vector2i(1280, 720)
	get_tree().root.content_scale_factor = 1.0
	var holder := Control.new()
	add_child(holder)
	await get_tree().process_frame
	var edge := get_viewport().get_visible_rect().end.x
	var button := Button.new()
	button.size = Vector2(200, 40)
	button.position = Vector2(edge - 80.0, 10)
	button.focus_mode = Control.FOCUS_NONE
	button.set_meta(UiMotion.META_FLAT, true)   # no hover lift: only the button's own rect is measured
	holder.add_child(button)
	await get_tree().process_frame
	var lines := Clip.audit("probe", holder, 1.0)
	assert_int(lines.size()).is_greater(0)
	assert_str(lines[0] if not lines.is_empty() else "").starts_with("probe | 1280x720 | ").contains("right +120.0")
	button.position.x = edge - 200.0
	await get_tree().process_frame
	assert_array(Clip.audit("probe", holder, 1.0)).is_empty()
	holder.free()


## The hover lift is part of the drawing: a button that sits flush with its clipping parent and lifts by 1.02 on hover
## (UiMotion) reaches past it, and the audit names it; at rest it is inside.
func test_the_audit_names_a_hover_lift_past_the_edge() -> void:
	var holder := Control.new()
	holder.clip_contents = true
	holder.size = Vector2(300, 60)
	add_child(holder)
	var button := Button.new()
	button.size = Vector2(300, 40)
	button.position = Vector2(0, 10)
	button.focus_mode = Control.FOCUS_NONE
	holder.add_child(button)
	UiMotion.attach_button(button)
	await get_tree().process_frame
	var lines := Clip.audit("probe", holder, 1.0)
	assert_int(lines.size()).is_equal(1)
	assert_str(lines[0] if not lines.is_empty() else "").contains("| hover |").contains("right +3.0")
	assert_vector(button.scale).is_equal(Vector2.ONE)   # the audit takes the state off again
	holder.free()


## The known offenders of `area`: "window | path | state | scale" keys (lines "area | window | path | state | scale",
## # comments).
static func known_offenders(area: String) -> Dictionary:
	var out := {}
	var text := FileAccess.get_file_as_string(KNOWN)
	for raw: String in text.split("\n"):
		var line := raw.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var parts := line.split(" | ")
		if parts.size() == 5 and parts[0] == area:
			out[" | ".join([parts[1], parts[2], parts[3], parts[4]])] = true
	return out


## Sets the file's modified time so the save list shows shown_unix as its date: POSIX touch, its stamp in UTC.
func _stamp(path: String, shown_unix: int) -> void:
	var unix := shown_unix - int(Time.get_time_zone_from_system().bias) * 60
	var at := Time.get_datetime_dict_from_unix_time(unix)
	var stamp := "%04d%02d%02d%02d%02d.%02d" % [at.year, at.month, at.day, at.hour, at.minute, at.second]
	var code := OS.execute("env", ["TZ=UTC", "touch", "-m", "-t", stamp, ProjectSettings.globalize_path(path)])
	assert_int(code).override_failure_message("could not date %s (touch exit %d)" % [path, code]).is_equal(0)
	assert_int(FileAccess.get_modified_time(path)).is_equal(unix)

