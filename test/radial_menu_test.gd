extends GdUnitTestSuite
## Pure tests for RadialMenu's context-menu construction — the per-object-type item
## sets that radial_menu_controller dispatches on. The builders are static and pure;
## the interactive draw/hover/select wheel needs a rendered Control and stays manual.

# RadialMenuItem is an inner class of RadialMenu.


func _ids(items: Array) -> Array:
	var out: Array = []
	for it in items:
		out.append(it.id)
	return out


# ===== terrain menu =====

func test_terrain_menu_is_just_delete() -> void:
	var items := RadialMenu.create_terrain_menu()
	assert_int(items.size()).is_equal(1)
	assert_str(items[0].id).is_equal("delete_terrain")
	assert_str(items[0].label).is_equal("Delete")


# ===== unit menu =====

func test_unit_menu_core_items() -> void:
	var unit := GameUnit.new()
	var ids := _ids(RadialMenu.create_unit_menu(unit))
	assert_bool(ids.has("toggle_activate")).is_true()
	assert_bool(ids.has("toggle_fatigued")).is_true()
	assert_bool(ids.has("toggle_shaken")).is_true()
	assert_bool(ids.has("add_marker")).is_true()
	assert_bool(ids.has("delete_unit")).is_true()
	# A plain (non-caster) unit shows no caster-points entry.
	assert_bool(ids.has("casts")).is_false()


# ===== model menu =====

func test_model_menu_tough_model_shows_wounds() -> void:
	var m := ModelInstance.new()
	m.wounds_max = 3
	m.wounds_current = 2
	# No owning GameUnit -> no unit-wide activate/fatigue/shaken entries.
	var ids := _ids(RadialMenu.create_model_menu(m))
	assert_bool(ids.has("wounds")).is_true()
	assert_bool(ids.has("add_marker")).is_true()
	assert_bool(ids.has("select_unit")).is_true()
	assert_bool(ids.has("delete_model")).is_true()
	assert_bool(ids.has("toggle_activate")).is_false()


func test_model_menu_single_wound_hides_wounds() -> void:
	var m := ModelInstance.new()
	m.wounds_max = 1
	m.wounds_current = 1
	var ids := _ids(RadialMenu.create_model_menu(m))
	assert_bool(ids.has("wounds")).is_false()
	assert_bool(ids.has("delete_model")).is_true()


# ===== RadialMenuItem =====

func test_menu_item_tooltip_defaults_to_label() -> void:
	var item := RadialMenu.RadialMenuItem.new("x", "My Label")
	assert_str(item.tooltip).is_equal("My Label")
	assert_bool(item.enabled).is_true()

# ===== Spotter UX (maintainer 31.07.) — Precision Spotter is a radial action =====

func test_spot_entry_appears_only_for_spotter_units() -> void:
	var plain := GameUnit.new()
	var plain_ids: Array = []
	for it in RadialMenu.solo_combat_items(plain):
		plain_ids.append(it.id)
	assert_bool(plain_ids.has("solo_spot")).is_false()
	var spotter := GameUnit.new()
	spotter.unit_properties = {"special_rules": ["Precision Spotter"]}
	var m := ModelInstance.new()
	m.is_alive = true
	m.unit = spotter
	spotter.models.append(m)
	var ids: Array = []
	for it in RadialMenu.solo_combat_items(spotter):
		ids.append(it.id)
	assert_bool(ids.has("solo_spot")) \
		.override_failure_message("a Precision Spotter unit must offer the Spot radial action") \
		.is_true()


# ===== Automodus (A1, NML-202) — Charge / Advance & Shoot / Rush =====

func test_auto_verbs_hidden_by_default() -> void:
	var ids := _ids(RadialMenu.solo_combat_items(GameUnit.new()))
	assert_bool(ids.has("solo_auto_charge")).is_false()
	assert_bool(ids.has("solo_auto_advance")).is_false()
	assert_bool(ids.has("solo_auto_rush")).is_false()


func test_auto_verbs_appear_when_auto_ok() -> void:
	var ids := _ids(RadialMenu.solo_combat_items(GameUnit.new(), true))
	assert_bool(ids.has("solo_auto_charge")).is_true()
	assert_bool(ids.has("solo_auto_advance")).is_true()
	assert_bool(ids.has("solo_auto_rush")).is_true()


func test_auto_move_tooltips_explain_the_point_before_any_shot() -> void:
	var tips := {}
	for item in RadialMenu.solo_combat_items(GameUnit.new(), true):
		tips[item.id] = item.tooltip
	for id in ["solo_auto_advance", "solo_auto_rush"]:
		assert_str(tips.get(id, "")).contains("Pick a point on the table")
		assert_str(tips.get(id, "")).not_contains("pick the enemy")
	assert_str(tips.get("solo_auto_advance", "")).contains("lit enemy")
	assert_str(tips.get("solo_auto_rush", "")).contains("Quick Shot")


func test_auto_charge_tooltip_explains_hover_preview_and_click() -> void:
	var tips := {}
	for item in RadialMenu.solo_combat_items(GameUnit.new(), true):
		tips[item.id] = item.tooltip
	var charge_tip: String = tips.get("solo_auto_charge", "")
	assert_str(charge_tip).contains("lit enemy")
	assert_str(charge_tip).contains("preview")
	assert_str(charge_tip).contains("Click that enemy to charge")
	assert_str(charge_tip).contains("Esc cancels")
	assert_str(charge_tip).not_contains("the engine moves")
	assert_str(charge_tip).not_contains("pick the enemy")
