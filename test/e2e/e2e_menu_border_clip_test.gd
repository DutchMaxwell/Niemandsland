extends GdUnitTestSuite
## E2E - no control's drawn border is clipped in the table's menus (#5086): the game menu column, Settings at the
## table with every page and a confirm card (Clear Table), on the real main.tscn in every window and at every UI scale
## of the audit, for
## every state a control draws (test/support/menu_border_clip.gd). Same known list and rules as
## test/menu_border_clip_test.gd (area "table"): a new offender fails, a fixed one still listed fails.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Clip := preload("res://test/support/menu_border_clip.gd")
const MenuClip := preload("res://test/menu_border_clip_test.gd")
const AREA := "table"

var _kept := {}


func before_test() -> void:
	_kept = Clip.pin(get_tree())
	E2EBoot.arm_harness_mode()


func after_test() -> void:
	Clip.unpin(get_tree(), _kept)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
	await get_tree().process_frame


func _audit(page: String, root: Node, found: Dictionary) -> void:
	for line: String in Clip.audit(page, root, get_tree().root.content_scale_factor):
		var parts := line.split(" | ")
		var key := " | ".join([parts[1], parts[2], parts[3], parts[4]])
		if not found.has(key):
			found[key] = line


func _table_pages(scale: float, found: Dictionary) -> void:
	get_tree().root.content_scale_factor = scale   # as the Settings slider sets it, not saved to the profile
	GraphicsSettings.ui_scale = scale
	var root_before := E2EBoot.root_children(get_tree())
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	var main: Node = runner.scene()
	await runner.simulate_frames(4)
	main._on_hamburger_pressed()
	await _wait(0.5)
	_audit("game menu", main.left_panel_scroll, found)
	main._on_hamburger_pressed()
	await _wait(0.5)
	main._toggle_settings_panel()
	await _wait(0.3)
	for page: String in main.lighting_panel.PAGES:
		main.lighting_panel.show_page(page)
		await _wait(0.1)
		_audit("settings %s" % page, main.lighting_panel, found)
	main._toggle_settings_panel()
	main._on_clear_all()
	await _wait(0.4)
	var card: Variant = main._action_confirm_card
	if card is Node and is_instance_valid(card):
		_audit("confirm Clear Table", card, found)
		(card as Node).queue_free()
	else:
		fail("Clear Table opened no confirm card")
	E2EBoot.free_stray_root_nodes(get_tree(), root_before)
	await _wait(0.1)


func test_the_table_menus_keep_every_border_inside(timeout := 900000) -> void:
	var found := {}
	for window: Vector2i in Clip.WINDOWS:
		get_tree().root.size = window
		for scale: float in Clip.SCALES:
			await _table_pages(scale, found)
	var known := MenuClip.known_offenders(AREA)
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
			"fixed, take these lines off %s:\n%s" % [MenuClip.KNOWN, "\n".join(gone)]).is_empty()
