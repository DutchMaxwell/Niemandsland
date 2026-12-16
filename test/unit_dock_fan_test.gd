extends GdUnitTestSuite
## Regression (maintainer screenshot 2026-07-20): rebuild() queue_freed the old strip cards but
## laid the fan out in the SAME frame — the still-attached corpses doubled the counted card set,
## so the panel came out double-wide with the real cards bunched in its right half. rebuild()
## must detach before freeing, and _layout_fan must only count live CardVisuals: the layout has
## to be IDEMPOTENT across repeated same-frame rebuilds.


func _unit(unit_name: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = unit_name
	u.unit_properties = {"name": unit_name, "cost": 100, "quality": 4, "defense": 4}
	var m := ModelInstance.new()
	m.is_alive = true
	u.models = [m]
	return u


func _dock_with_units(names: Array) -> UnitDock:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	for n in names:
		var u := _unit(str(n))
		army.game_units[u.unit_id] = u
	var dock: UnitDock = auto_free(UnitDock.new())
	add_child(dock)
	dock.setup(army, null, null, null, null)
	return dock


func _live_cards(dock: UnitDock) -> Array:
	var live: Array = []
	for child in dock._strip.get_children():
		if child is CardVisual and not child.is_queued_for_deletion():
			live.append(child)
	return live


func test_repeated_rebuild_keeps_card_count_and_panel_width() -> void:
	var dock := _dock_with_units(["Alpha", "Bravo", "Charlie"])
	var w_first: float = dock._strip_panel.size.x
	assert_int(_live_cards(dock).size()).is_equal(3)
	# Second + third rebuild in the SAME frame (the bug's trigger): layout must not count the
	# just-freed corpses — width and live-card count stay exactly those of the first build.
	dock.rebuild()
	dock.rebuild()
	assert_int(_live_cards(dock).size()).is_equal(3)
	assert_float(dock._strip_panel.size.x).is_equal_approx(w_first, 0.5)


func test_fan_slots_start_at_the_left_margin_after_rebuild() -> void:
	var dock := _dock_with_units(["Alpha", "Bravo"])
	dock.rebuild()
	# The first LIVE card's spring target must sit at the strip's left margin — a consumed
	# corpse slot would leave a hole there (the screenshot's empty left half).
	var first: CardVisual = _live_cards(dock)[0]
	assert_float(first._target_pos.x).is_equal_approx(float(UnitDock.STRIP_SIDE_MARGIN), 0.5)


## Regression #2 (same screenshot): the rules rows are HFlowContainers — measured synchronously
## they claim ONE row, so a rule-heavy unit's card was sized too short and the wrapped rows
## painted past the card's bottom edge. After the deferred refit the card must be at least as
## tall as its content's true (laid-out) minimum height, up to the strip cap.
func test_card_grows_to_wrapped_rules_after_layout() -> void:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var u := _unit("Rulesy")
	u.unit_properties["special_rules"] = ["Ambush", "Tough(3)", "Battleborn", "Fearless",
		"Combat Shield", "Relentless", "Versatile Attack", "Shield Wall", "Counter", "Slow"]
	army.game_units[u.unit_id] = u
	var dock: UnitDock = auto_free(UnitDock.new())
	add_child(dock)
	dock.setup(army, null, null, null, null)
	# Let layout + the deferred refit run (two frames in the refit + one for the fan).
	for _i in range(4):
		await get_tree().process_frame
	var cv: CardVisual = _live_cards(dock)[0]
	var needed: float = minf(cv.content_min_height(), 240.0)
	assert_float(cv.size.y).is_greater_equal(needed - 0.5)
	# And the content really wraps (the test would be vacuous if one row fit): the needed
	# height must exceed the static minimum the old synchronous measure settled at.
	assert_float(needed).is_greater(float(UnitDock.STRIP_CARD_H))


func _opr_unit_with_weapons(unit_name: String, rules: Array, weapons: Array) -> GameUnit:
	var u := _unit(unit_name)
	u.unit_properties["special_rules"] = rules
	u.source_type = "opr"
	var opr := OPRApiClient.OPRUnit.new()
	for wd in weapons:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = wd[0]
		w.range_value = wd[1]
		w.attacks = 1
		w.count = 1
		w.special_rules.assign(wd[2])
		opr.weapons.append(w)
	u.source_data = opr
	return u


## Regression #3 (same day, third finding): a REAL full-face card (weapons + weapon-rule rows +
## wrapped unit rules) needs 270+ px — the hard 240 cap CUT the last rule row (the clip made it
## invisible instead of spilling). Cards may now grow to a viewport-relative cap and the strip
## band hugs the tallest card.
func test_tall_card_grows_past_240_and_strip_follows() -> void:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var master := _opr_unit_with_weapons("Master Brothers",
		["Hero", "Tough(3)", "Battleborn", "Fearless"],
		[["Flamer Pistol", 6, ["Blast(3)", "Reliable"]], ["CCW", 0, []]])
	army.game_units[master.unit_id] = master
	var dock: UnitDock = auto_free(UnitDock.new())
	add_child(dock)
	dock.setup(army, null, null, null, null)
	for _i in range(4):
		await get_tree().process_frame
	var cv: CardVisual = _live_cards(dock)[0]
	# The card reaches its true laid-out content height (no cap cut at 240)...
	assert_float(cv.content_min_height()).is_greater(240.0)   # fixture really is the tall case
	assert_float(cv.size.y).is_greater_equal(cv.content_min_height() - 0.5)
	# ...and the strip band grew to contain it.
	assert_float(dock._strip_panel.size.y).is_greater_equal(cv.size.y + 6.0)


## Regression #4: strip-card rule links were never wired — hovering popped an EMPTY tooltip.
func test_strip_rule_links_carry_descriptions() -> void:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.rule_descriptions = {"Fearless": "This unit only fails morale tests on a roll of 1."}
	var u := _unit("Fearless Unit")
	u.unit_properties["special_rules"] = ["Fearless"]
	army.game_units[u.unit_id] = u
	var dock: UnitDock = auto_free(UnitDock.new())
	add_child(dock)
	dock.setup(army, null, null, null, null)
	var cv: CardVisual = _live_cards(dock)[0]
	var wired := 0
	for node in cv.find_children("*", "Button", true, false):   # RuleLink is a wrapping Button (uicard)
		var lb := node as Button
		if lb != null and lb.has_meta("rule_meta") and str(lb.get_meta("rule_meta")) == "Fearless":
			assert_str(lb.tooltip_text).contains("only fails morale")
			wired += 1
	assert_int(wired).is_greater_equal(1)


func test_rule_link_empty_text_pops_no_tooltip_panel() -> void:
	var lb: RuleLink = auto_free(RuleLink.new())
	assert_object(lb._make_custom_tooltip("")).is_null()
	var panel: Object = lb._make_custom_tooltip("Fearless — description")
	assert_object(panel).is_not_null()
	(panel as Node).free()


## Regression #5: a rebuild BEFORE the first real layout (startup/tutorial army auto-load) centred
## the panel against a tiny viewport and parked it hard left — the refit must re-seat the panel
## against the real viewport even when no card height changed.
func test_refit_recenters_panel_after_early_mislayout() -> void:
	var dock := _dock_with_units(["Alpha", "Bravo"])
	# Simulate the early mis-centre: park the panel hard left after the build.
	dock._strip_panel.position.x = -500.0
	for _i in range(4):
		await get_tree().process_frame
	var vp_x: float = dock.get_viewport_rect().size.x
	var expected: float = (vp_x - dock._strip_panel.size.x) * 0.5
	assert_float(dock._strip_panel.position.x).is_equal_approx(expected, 1.0)


func test_presented_card_leaves_the_middle_and_dice_clear_at_both_sizes() -> void:
	for resolution: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		var view: SubViewport = auto_free(SubViewport.new())
		view.size = resolution
		add_child(view)
		var dice := Control.new()
		dice.name = "DiceRollerPanel"
		view.add_child(dice)
		var scale_factor := resolution.y / 1080.0
		dice.size = Vector2(405, 640) * scale_factor
		dice.position = Vector2(1415, 60) * scale_factor
		var army: OPRArmyManager = auto_free(OPRArmyManager.new())
		var caster := _opr_unit_with_weapons("Seer", ["Caster(3)", "Hero", "Fearless", "Tough(3)"],
			[["Staff", 0, ["Reliable"]], ["Pistol", 12, ["Blast(3)"]], ["Sword", 0, []]])
		army.game_units[caster.unit_id] = caster
		var dock := UnitDock.new()
		view.add_child(dock)
		dock.setup(army, null, null, null, null)
		dock.present_unit(caster)
		await get_tree().create_timer(0.7).timeout
		var card := dock.presented_rect()
		var middle := Rect2(resolution.x / 3.0, 0, resolution.x / 3.0, resolution.y)
		assert_bool(card.has_area()).is_true()
		assert_bool(card.intersects(middle)).is_false()
		assert_bool(card.intersects(dice.get_global_rect())).is_false()
		assert_float(card.position.y).is_greater_equal(dice.get_global_rect().end.y + HouseStyle.GAP_SECTION - 0.5)
		assert_float(card.end.x).is_equal_approx(dice.get_global_rect().end.x, 0.5)
		assert_float(dock.tab_rect().get_center().x).is_equal_approx(resolution.x * 0.5, 0.5)
		var scroll := dock._presented.find_child("PresentedScroll", true, false) as ScrollContainer
		assert_object(scroll).is_not_null()
		if scroll != null:
			scroll.scroll_vertical = 10000
			await get_tree().process_frame
			assert_int(scroll.scroll_vertical).is_greater(0)
			assert_float((scroll.get_child(0) as Control).get_global_rect().end.y).is_less_equal(card.end.y + 1.0)
		dice.hide()
		await get_tree().process_frame
		await get_tree().process_frame
		assert_float(dock.presented_rect().size.y).is_greater(card.size.y)
		assert_float(dock.presented_rect().end.x).is_equal_approx(card.end.x, 0.5)
		dice.show()
		await get_tree().process_frame
		await get_tree().process_frame
		assert_bool(dock.presented_rect().intersects(dice.get_global_rect())).is_false()
