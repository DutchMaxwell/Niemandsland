extends GdUnitTestSuite
## Pacing grill 2026-07-31 — the combat stage widget: collects rule lines, closes them into
## phase cards at the boundaries, HOLDS there (skippable, pausable), browses the running
## activation. Headless is inert unless forced (force_for_tests) — batch always inert.

const Boot := preload("res://test/e2e/e2e_boot.gd")

func _stage(hold: float = 0.05) -> CombatStage:
	var st: CombatStage = auto_free(CombatStage.new())
	st.force_for_tests = true
	st.hold_s = hold
	add_child(st)
	return st


func test_inert_when_disabled_batch_or_plain_headless() -> void:
	var st: CombatStage = auto_free(CombatStage.new())
	add_child(st)
	assert_bool(st.active()) \
		.override_failure_message("plain headless must be inert — e2e volleys elsewhere would stall") \
		.is_false()
	st.force_for_tests = true
	assert_bool(st.active()).is_true()
	# Batch (selfplay) is inert — force is a TEST-only override and may beat it.
	st.force_for_tests = false
	st.batch = true
	assert_bool(st.active()).is_false()
	st.batch = false
	st.enabled = false
	st.force_for_tests = true
	assert_bool(st.active()) \
		.override_failure_message("the settings toggle must win even over a test force") \
		.is_false()
	# Inert stage: begin/collect/phase are no-ops that return immediately.
	st.activation_begin("X fires at Y")
	st.collect("a line")
	await st.phase("Declaration")
	assert_array(st._phases).is_empty()


func test_phase_groups_collected_lines_into_a_card() -> void:
	var st := _stage()
	st.activation_begin("Tank fires at Grunts")
	st.collect("Tank: 3/3 models with line of sight + range")
	st.collect("Artillery: +1 to hit (target over 9\" away)")
	await st.phase("Declaration")
	assert_int(st._phases.size()).is_equal(1)
	var ph := st._phases[0] as Dictionary
	assert_str(str(ph["title"])).is_equal("Declaration")
	assert_int((ph["lines"] as Array).size()).is_equal(2)
	# The card renders headline + phase + lines.
	assert_str(st._head_label.text).is_equal("Tank fires at Grunts")
	assert_str(st._lines_label.text).contains("Artillery: +1 to hit")


func test_empty_phase_is_no_beat() -> void:
	var st := _stage(100.0)
	st.activation_begin("X fires at Y")
	await st.phase("Nothing happened")   # would hang for 100 s if it held on an empty card
	assert_array(st._phases).is_empty()


func test_skip_advances_a_holding_phase_immediately() -> void:
	var st := _stage(100.0)
	st.activation_begin("X fires at Y")
	st.collect("one line")
	st.phase("To hit")   # fire-and-forget: runs to its first await and holds
	await get_tree().process_frame
	await get_tree().process_frame
	assert_bool(int(st._holding) != 0) \
		.override_failure_message("the phase must HOLD — pacing is the whole point") \
		.is_true()
	st.skip()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_bool(int(st._holding) != 0).is_false()


func test_pause_keeps_holding_beyond_the_beat() -> void:
	var st := _stage(0.01)
	st.activation_begin("X fires at Y")
	st.collect("one line")
	st.toggle_pause()
	st.phase("To hit")
	for i in range(5):
		await get_tree().process_frame
	assert_bool(int(st._holding) != 0) \
		.override_failure_message("SPACE-pause must hold the card past the beat") \
		.is_true()
	st.toggle_pause()
	for i in range(5):
		await get_tree().process_frame
	assert_bool(int(st._holding) != 0).is_false()


func test_browse_walks_the_running_activation() -> void:
	var st := _stage(0.0)
	st.activation_begin("X fires at Y")
	st.collect("decl")
	await st.phase("Declaration")
	st.collect("hits")
	await st.phase("Rifle")
	st.browse(-1)
	assert_int(st._view).is_equal(0)
	assert_str(st._phase_label.text).contains("Declaration")
	st.browse(1)   # back at the newest = live again
	assert_int(st._view).is_equal(-1)


func test_faded_result_releases_the_continue_click_and_next_phase_reopens() -> void:
	var st := _stage(0.0)
	var button: Button = auto_free(Button.new())
	button.text = "Continue"
	add_child(button)
	var clicks: Array[int] = []
	button.pressed.connect(func() -> void: clicks.append(1))
	st.activation_begin("X fires at Y")
	st.collect("One hit")
	await st.phase("To hit")
	await Boot.settle(get_tree())
	assert_float(st._panel.position.y).is_equal(CombatStage.DEFAULT_TOP)
	# Put Continue under the middle of the result card.
	var point := st._panel.get_global_rect().get_center()
	button.position = point - button.size * 0.5
	var vp := get_viewport()
	Boot.motion_canvas(vp, point)
	var hovered := vp.gui_get_hovered_control()
	assert_bool(hovered == st._panel or st._panel.is_ancestor_of(hovered)).is_true()

	st.activation_end()
	await st._fade.finished
	Boot.motion_canvas(vp, point)
	Boot.click_canvas(vp, point, true)
	Boot.click_canvas(vp, point, false)
	assert_int(clicks.size()).override_failure_message("Continue missed the click").is_equal(1)

	st.activation_begin("Y fires at X")
	st.collect("Two hits")
	await st.phase("To hit")
	assert_bool(st._panel.is_visible_in_tree()).is_true()
	assert_float(st._panel.modulate.a).is_equal(1.0)


func test_lesson_results_keep_a_moved_position_until_return_to_regular_play() -> void:
	var stage := _stage(0.0)
	stage.set_lesson_layout(true)
	stage.activation_begin("Volley")
	stage.collect("Two hits")
	await stage.phase("To hit")
	await Boot.settle(get_tree())
	var moved := Vector2(32, 132)
	stage._panel.position = moved
	stage.collect("One block")
	await stage.phase("Defence")
	await Boot.settle(get_tree())
	assert_vector(stage._panel.position).is_equal(moved)
	stage.set_lesson_layout(false)
	stage.activation_begin("Next volley")
	stage.collect("One hit")
	await stage.phase("To hit")
	await Boot.settle(get_tree())
	assert_float(stage._panel.position.y).is_equal(CombatStage.DEFAULT_TOP)
	assert_float(stage._panel.get_global_rect().get_center().x).is_equal_approx(
		get_viewport().get_visible_rect().get_center().x, 1.0)


## An end with an older activation's number does nothing: the activation on the stage now stays
## open and collecting.
func test_an_end_of_an_older_activation_leaves_the_new_one_open() -> void:
	var st := _stage(0.0)
	var run_a := st.activation_begin("A fires at B")
	st.collect("A line")
	await st.phase("To hit")
	var run_b := st.activation_begin("B fires at A")
	assert_int(run_b).is_greater(run_a)
	st.activation_end(run_a)
	(
		assert_bool(st._collecting)
		.override_failure_message("an old activation's end closed the new one")
		.is_true()
	)
	st.collect("B line")
	await st.phase("To hit")
	assert_int(st._phases.size()).is_equal(1)
	st.activation_end(run_b)
	assert_bool(st._collecting).is_false()


## abort() ends a held phase now (paused too), raises the run so an old end does nothing, and a
## newer activation still holds on its own number.
func test_abort_ends_a_paused_hold_and_a_newer_activation_still_holds() -> void:
	var st := _stage(60.0)
	var run_a := st.activation_begin("A fires at B")
	st.collect("A line")
	st.toggle_pause()
	st.phase("To hit")   # fire-and-forget: holds, paused
	await get_tree().process_frame
	await get_tree().process_frame
	assert_bool(st._holding != 0).is_true()
	st.abort()
	await get_tree().process_frame
	await get_tree().process_frame
	(
		assert_bool(st._holding != 0)
		.override_failure_message("abort() left the paused phase waiting")
		.is_false()
	)
	assert_bool(st._collecting).is_false()
	assert_bool(st._panel.visible).is_false()
	st.activation_begin("B fires at A")
	st.activation_end(run_a)   # a late end of the aborted run
	(
		assert_bool(st._collecting)
		.override_failure_message("the aborted run's late end closed the new one")
		.is_true()
	)
	st.collect("B line")
	st.phase("To hit")   # fire-and-forget: holds on its own number
	await get_tree().process_frame
	await get_tree().process_frame
	(
		assert_bool(st._holding != 0)
		.override_failure_message("a newer activation did not hold after an abort")
		.is_true()
	)
	st.skip()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_bool(st._holding != 0).is_false()


## A second fade must stop the first. A fades, B ends while the stage is
## switched off, C begins and is paused: C's card stays (visible, opaque) where A's old fade would
## hide it. Without the cure activation_end starts a second tween without killing the first and
## _render kills only the tracked one, so A's old fade hides C's paused card.
func test_a_second_fade_stops_the_first_and_a_paused_card_stays() -> void:
	var st := _stage(0.0)   # fade: 1.0 s beat, then 0.5 s out
	st.activation_begin("A fires at B")
	st.collect("A line")
	await st.phase("To hit")
	await Boot.settle(get_tree())
	st.activation_end()   # A's fade is running
	var fade_a: Tween = st._fade
	assert_bool(fade_a != null and fade_a.is_valid()).is_true()
	st.enabled = false
	st.activation_begin("B fires at A")   # begins while the stage is switched off
	st.activation_end()                    # B's end while the setting is off: a second fade
	(
		assert_bool(fade_a.is_valid())
		.override_failure_message("B's end started a second fade without stopping A's")
		.is_false()
	)
	st.enabled = true
	st.activation_begin("C fires at B")
	st.collect("C line")
	st.toggle_pause()
	st.phase("To hit")   # fire-and-forget: holds, paused
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().create_timer(2.0).timeout
	(
		assert_bool(st._panel.visible and is_equal_approx(st._panel.modulate.a, 1.0))
		.override_failure_message("an old fade hid or dimmed C's paused card (visible=%s, alpha=%s)"
			% [str(st._panel.visible), str(st._panel.modulate.a)])
		.is_true()
	)
	st.toggle_pause()
	await get_tree().process_frame
	await get_tree().process_frame
