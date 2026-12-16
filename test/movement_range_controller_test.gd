extends GdUnitTestSuite
## Movement reach indicator: OPR Advance/Rush bands (incl. Fast/Slow), base-anchored radii,
## colour, and per-model toggle state. Pure logic — instantiates nodes, needs no rendering.

const MovementScript := preload("res://scripts/movement_range_controller.gd")


func _controller() -> MovementRangeController:
	var c: MovementRangeController = auto_free(MovementScript.new())
	add_child(c)
	return c


func _model() -> Node3D:
	var n: Node3D = auto_free(Node3D.new())
	add_child(n)
	return n


# === move bands (OPR Advance 6" / Rush+Charge 12", Fast +2/+4, Slow -2/-4) ===

func test_move_bands_normal() -> void:
	var b := _controller().move_bands_for_props({})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(12)


func test_move_bands_fast() -> void:
	var b := _controller().move_bands_for_props({"special_rules": ["Fast", "Tough(3)"]})
	assert_int(b["advance"]).is_equal(8)   # 6 + 2
	assert_int(b["rush"]).is_equal(16)      # 12 + 4


func test_move_bands_slow() -> void:
	var b := _controller().move_bands_for_props({"special_rules": ["Slow"]})
	assert_int(b["advance"]).is_equal(4)   # 6 - 2
	assert_int(b["rush"]).is_equal(8)       # 12 - 4


func test_printed_bands_keep_signed_deltas_and_one_widening_name_without_a_book() -> void:
	var controller := _controller()
	for row in [
		[[], 6, 12, []],
		[["Slow", "Slow(2)"], 4, 8, []],
		[["Fast", "Fast(2)", "Slow"], 6, 12, ["Fast"]],
		[["Slow", "Fast(2)", "Swift", "Fast"], 8, 16, ["Fast"]],
		[["Swift(2)", "Slow"], 6, 12, []],
		[["Fastest", "Slower"], 6, 12, []],
	]:
		var applied := []
		var bands := controller.move_bands_for_props({"special_rules": row[0]}, applied)
		assert_dict(bands).is_equal({"advance": row[1], "rush": row[2], "charge": row[2]})
		assert_array(applied).is_equal(row[3])


func test_printed_mix_keeps_the_first_names_and_rapid_rush_out_of_charge() -> void:
	for rules in [
		["Rapid Rush", "Slow", "Quick", "Rapid Advance", "Swift", "Quick(2)", "Rapid Rush"],
		["Rapid Rush", "Swift", "Quick", "Rapid Advance", "Slow", "Rapid Advance"],
	]:
		var applied := []
		var bands := _controller().move_bands_for_props({"special_rules": rules}, applied)
		assert_dict(bands).is_equal({"advance": 12, "rush": 20, "charge": 14})
		assert_array(applied).is_equal(["Rapid Rush", "Quick", "Rapid Advance"])
	var rush := _controller().move_bands_for_props({"special_rules": ["Rapid Rush", "Rapid Rush"]})
	assert_dict(rush).is_equal({"advance": 6, "rush": 18, "charge": 12})


func test_the_printed_pass_returns_consumed_names_before_the_registry_pass() -> void:
	var core := CoreActivation.rules_core()
	if not core.has_method("printed_movement"):
		fail("missing printed movement pass")
		return
	var names := PackedStringArray(["Rapid Advance", "Fast Aura", "Slow", "Swift", "Quick", "Quick"])
	var answer: Dictionary = core.printed_movement("gf", names)
	assert_vector(answer.delta).is_equal(Vector3i(6, 2, 0))
	assert_array(Array(answer.consumed)).is_equal(["Rapid Advance", "Slow", "Quick"])
	assert_array(Array(answer.applied)).is_equal(["Rapid Advance", "Quick"])


func test_printed_movement_uses_the_core_even_without_a_board() -> void:
	var core := CoreActivation.rules_core()
	if not core.has_method("printed_move_delta") or not core.has_method("base_move_bands"):
		fail("printed movement queries missing from the core")
		return
	assert_vector(core.base_move_bands()).is_equal(Vector2i(6, 12))
	assert_vector(core.printed_move_delta("gf", "Slow", false)).is_equal(Vector2i(-2, -4))
	assert_vector(core.printed_move_delta("gf", "Slow", true)).is_equal(Vector2i.ZERO)
	assert_that(core.printed_move_delta("gf", "Fast Aura", false)).is_null()


func test_move_bands_unrelated_rule_is_normal() -> void:
	var b := _controller().move_bands_for_props({"special_rules": ["Fearless", "Caster(2)"]})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(12)


# === NML-006: spell movement stamps ("spell_move_mod", set by the solo layer) join the band math ===

func test_move_bands_spell_stamp_buff_and_debuff() -> void:
	var buff := _controller().move_bands_for_props({"spell_move_mod": {"advance": 2, "rush": 4}})
	assert_int(buff["advance"]).is_equal(8)
	assert_int(buff["rush"]).is_equal(16)
	# Debuff stapelt mit Slow und clampt bei 0 (nie negative Bänder).
	var slowed := _controller().move_bands_for_props({
		"special_rules": ["Slow"], "spell_move_mod": {"advance": -2, "rush": -4}})
	assert_int(slowed["advance"]).is_equal(2)   # 6 - 2 (Slow) - 2 (spell)
	assert_int(slowed["rush"]).is_equal(4)      # 12 - 4 (Slow) - 4 (spell)
	var floored := _controller().move_bands_for_props({"spell_move_mod": {"advance": -9, "rush": -20}})
	assert_int(floored["advance"]).is_equal(0)
	assert_int(floored["rush"]).is_equal(0)


func test_move_bands_spell_stamp_missing_zero_opposite_and_charge_floor() -> void:
	# A missing and an explicit-zero stamp leave the printed 6"/12" bands and Charge = Rush.
	var missing := _controller().move_bands_for_props({})
	assert_int(missing["advance"]).is_equal(6)
	assert_int(missing["rush"]).is_equal(12)
	assert_int(missing["charge"]).is_equal(12)
	var zero := _controller().move_bands_for_props({"spell_move_mod": {"advance": 0, "rush": 0}})
	assert_int(zero["advance"]).is_equal(6)
	assert_int(zero["rush"]).is_equal(12)
	assert_int(zero["charge"]).is_equal(12)
	# Opposite signs land on their own band; the Rush offset also feeds Charge.
	var opposite := _controller().move_bands_for_props({"spell_move_mod": {"advance": 2, "rush": -4}})
	assert_int(opposite["advance"]).is_equal(8)
	assert_int(opposite["rush"]).is_equal(8)
	assert_int(opposite["charge"]).is_equal(8)
	var rush_buff := _controller().move_bands_for_props({"spell_move_mod": {"rush": 4}})
	assert_int(rush_buff["rush"]).is_equal(16)
	assert_int(rush_buff["charge"]).is_equal(16)
	# A negative raw Rush (12 - 20 = -8) with a positive charge-only extra (Rapid Charge, +4) floors the Charge
	# band independently: Charge 0, never the extra alone (a clamp before the charge would wrongly give 4).
	var charge_floor := _controller().move_bands_for_props({
		"game_system": "gf", "faction_folder": "alien_hives",
		"special_rules": ["Rapid Charge"], "spell_move_mod": {"rush": -20}})
	assert_int(charge_floor["rush"]).is_equal(0)
	assert_int(charge_floor["charge"]).is_equal(0)


func test_move_bands_granted_rule_string_counts() -> void:
	# NML-006 Grant-Overlay: eine zaubergewährte Regel liegt suffix-markiert in special_rules —
	# der Basisnamen-Scan (Klammer-Split) MUSS sie wie die gedruckte Regel zählen.
	var b := _controller().move_bands_for_props({"special_rules": ["Rapid Rush (spell)"]})
	assert_int(b["advance"]).is_equal(6)
	assert_bool(b["rush"] > 12).is_true()
func test_move_bands_once_per_game_feat_stays_out_of_bands() -> void:
	# The bands-level half of NML-982: with the feat's description present, the permanent bands
	# stay the plain 6/12 — the +2/+4 belongs to the activation that spends it, nowhere else.
	var b := _controller().move_bands_for_props({
		"special_rules": ["Speed Feat"],
		"rule_descriptions": {"Speed Feat": "Once per game, when this unit moves and all its " \
			+ "models have this rule, you may use this rule so that they move +2\" when using " \
			+ "Advance actions and +4\" when using Rush and Charge actions."}})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(12)
func test_move_bands_melee_shrouding_leaves_its_carrier_at_full_reach() -> void:
	# The bands-level half of NML-1106: the aura's carrier keeps the plain 6/12.
	var b := _controller().move_bands_for_props({
		"special_rules": ["Melee Shrouding", "Fearless"],
		"rule_descriptions": {"Melee Shrouding": "Enemies get -3\" movement to a min. of 6\" when " \
			+ "trying to charge units where all models have this rule."}})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]) \
		.override_failure_message("Melee Shrouding braked its own carrier's rush band (NML-1106)") \
		.is_equal(12)
## NML-1122 (TABLE BUG, NML-1106 family): wood_elves "Speed Debuff" (the hero Yrana, 3 AoF lists)
## picks an ENEMY unit and grants it Slow — but the book phrases that as a RELATIVE CLAUSE, which
## the #441 phrase list cannot see, so the description pass scraped -2\"/-4\" onto the CASTER (on
## top of Wild Veil). The registry entry already says Utility Buff / params.target "enemy".
func test_move_bands_registry_enemy_target_never_brakes_the_carrier() -> void:
	var b := _controller().move_bands_for_props({
		"game_system": "aof", "faction_folder": "wood_elves",
		"special_rules": ["Speed Debuff", "Strider"],
		"rule_descriptions": {"Speed Debuff": "Once per activation, this model may pick one enemy " \
			+ "unit within 18\" and in line of sight, which gets -2\" when using Advance and -4\" " \
			+ "when using Rush/Charge actions."}})
	assert_int(b["advance"]) \
		.override_failure_message("a registry target:\"enemy\" rule moved the CARRIER's advance band (NML-1122)") \
		.is_equal(6)
	assert_int(b["rush"]) \
		.override_failure_message("Speed Debuff braked its own caster's rush band (NML-1122)") \
		.is_equal(12)


func test_move_bands_self_slow_still_applies_beside_the_registry_guard() -> void:
	# The counter-case: on the very same (system, faction) a SELF move rule keeps its modifier —
	# the NML-1122 guard may only eat entries whose registry target is the enemy.
	var b := _controller().move_bands_for_props({
		"game_system": "aof", "faction_folder": "wood_elves",
		"special_rules": ["Slow"],
		"rule_descriptions": {"Slow": "Moves -2\" when using Advance, and -4\" when using Rush/Charge."}})
	assert_int(b["advance"]) \
		.override_failure_message("the NML-1122 guard ate a legitimate SELF advance modifier") \
		.is_equal(4)
	assert_int(b["rush"]) \
		.override_failure_message("the NML-1122 guard ate a legitimate SELF rush modifier") \
		.is_equal(8)
## NML-1115: rule TEXT no longer reaches the bands. A modifier that exists only in an imported
## description is INERT — the bands read rule names and the mechanics registry. That loss is the
## point (the text pass out-ranked the registry, fired on rules the unit did not carry, and the
## trainer never had it at all); `tools/prose_gate.gd` is what keeps it from going silent.
func test_move_bands_prose_only_modifier_is_inert() -> void:
	var b := _controller().move_bands_for_props({
		"special_rules": ["Swift"],
		"rule_descriptions": {"Swift": "Moves +1\" when using Advance, and +2\" when using Rush/Charge."},
	})
	assert_int(b["advance"]) \
		.override_failure_message("an imported rule DESCRIPTION moved the advance band (NML-1115)") \
		.is_equal(6)
	assert_int(b["rush"]) \
		.override_failure_message("an imported rule DESCRIPTION moved the rush band (NML-1115)") \
		.is_equal(12)


func test_move_bands_rule_rating_is_stripped() -> void:
	# A rated rule "Fast(2)" still resolves to its "Fast" name modifier.
	var b := _controller().move_bands_for_props({"special_rules": ["Fast(2)"]})
	assert_int(b["advance"]).is_equal(8)
	assert_int(b["rush"]).is_equal(16)


func test_move_bands_description_overrides_constant() -> void:
	# When Fast carries a description, the parsed value is used (not double-applied with the constant).
	var b := _controller().move_bands_for_props({
		"special_rules": ["Fast"],
		"rule_descriptions": {"Fast": "Moves +2\" when using Advance, and +4\" when using Rush/Charge."},
	})
	assert_int(b["advance"]).is_equal(8)
	assert_int(b["rush"]).is_equal(16)


func test_move_bands_scurry_adds_one_and_two() -> void:
	# Ratmen Clans "Scurry" (rules 3.6): +1" Advance AND +2" Rush/Charge (a direct additive rule —
	# unlike Fast's +2/+4). REGISTRY data (primitive "Quick", advance_mod 1, rush_mod 2), so it works
	# on a list with no description texts at all.
	var b := _controller().move_bands_for_props({
		"game_system": "gf", "faction_folder": "ratmen_clans", "special_rules": ["Scurry"]})
	assert_int(b["advance"]).is_equal(7)   # 6 + 1
	assert_int(b["rush"]).is_equal(14)      # 12 + 2


func test_move_bands_swift_negates_slow() -> void:
	# Dwarf Guilds case: the unit is Slow but gains Swift ("may ignore the Slow rule"), so Slow is
	# cancelled -> normal 6"/12" instead of the slowed 4"/8" (issue #79).
	var b := _controller().move_bands_for_props({
		"special_rules": ["Slow", "Swift"],
		"rule_descriptions": {
			"Slow": "Moves -2\" when using Advance, and -4\" when using Rush/Charge.",
			"Swift": "This model may ignore the Slow rule.",
		},
	})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(12)


func test_move_bands_negation_is_targeted() -> void:
	# Swift cancels Slow, but an unrelated Fast bonus still applies.
	var b := _controller().move_bands_for_props({
		"special_rules": ["Slow", "Swift", "Fast"],
		"rule_descriptions": {
			"Slow": "Moves -2\" when using Advance, and -4\" when using Rush/Charge.",
			"Swift": "This model may ignore the Slow rule.",
			"Fast": "Moves +2\" when using Advance, and +4\" when using Rush/Charge.",
		},
	})
	assert_int(b["advance"]).is_equal(8)   # Slow negated, Fast applies: 6 + 2
	assert_int(b["rush"]).is_equal(16)      # 12 + 4


# === aura rules from combined-unit members (#79 aura) ===

func test_has_aura_rule() -> void:
	assert_bool(MovementRangeController._has_aura_rule(["Hero", "Swift Aura"])).is_true()
	assert_bool(MovementRangeController._has_aura_rule(["Hero", "Fast"])).is_false()


func test_merge_aura_pulls_in_aura_member_rules() -> void:
	var own := {"Slow": "Moves -2\" when using Advance, and -4\" when using Rush/Charge."}
	var members := [{
		"rules": ["Hero", "Swift Aura"],
		"descriptions": {"Swift Aura": "This model and its unit get Swift.", "Swift": "may ignore the Slow rule."},
	}]
	var merged := MovementRangeController.merge_aura_descriptions(own, members)
	assert_bool(merged.has("Swift")).is_true()   # granted by the aura member
	assert_bool(merged.has("Slow")).is_true()    # own kept


func test_merge_aura_ignores_non_aura_member() -> void:
	# A hero's PERSONAL Fast (no aura) must not leak to the unit.
	var members := [{"rules": ["Hero", "Fast"], "descriptions": {"Fast": "Moves +2\"..."}}]
	var merged := MovementRangeController.merge_aura_descriptions({}, members)
	assert_bool(merged.has("Fast")).is_false()


func test_aura_swift_cancels_unit_slow_end_to_end() -> void:
	# The Dwarf case: a Slow unit with no Swift of its own gains it from the hero's Swift Aura, so
	# the whole unit ignores Slow -> normal 6"/12" (#79 aura). NML-1115: the aura reaches the bands
	# through the STRUCTURED path — OPRArmyManager.expand_auras_of stamps the granted rule NAME
	# ("Swift Aura" -> "Swift") into special_rules at spawn — not through the hero's rule TEXT.
	var slowed := {"special_rules": ["Slow"]}
	assert_int(_controller().move_bands_for_props(slowed)["advance"]).is_equal(4)
	var hero := GameUnit.new()
	hero.unit_properties = {"special_rules": ["Hero", "Swift Aura"], "player_id": 1, "name": "H"}
	var view := {
		"game_system": RulesRegistry.system_of_unit(hero),
		"faction_folder": RulesRegistry.faction_of_unit(hero),
		"special_rules": hero.get_special_rules(),
		"attached_hero_rules": [],
	}
	var granted: Array = []
	for b in AiEv.core.ev_aura_grants(view, AiActRecorder.rules_epoch):
		granted.append(str(b))
	assert_bool(granted.has("Swift")).is_true()
	var b := _controller().move_bands_for_props({"special_rules": ["Slow"] + granted})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(12)


func test_move_bands_free_text_rule_grant_no_longer_moves_the_bands() -> void:
	# NML-1115: the transitive TEXT grant is gone with the description pass — an ability whose
	# prose says it "has the Swift special rule" no longer smuggles Swift's inches onto the unit.
	# A rule the unit really carries arrives as a NAME (item grants, OPRArmyManager.expand_auras_of),
	# which the name + registry passes read.
	var b := _controller().move_bands_for_props({
		"special_rules": ["Fleetfoot"],
		"rule_descriptions": {
			"Fleetfoot": "This model has the Swift special rule.",
			"Swift": "Moves +1\" when using Advance, and +2\" when using Rush/Charge.",
		},
	})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(12)


# === NML-1123: a band aura and the bare rule it grants are ONE rule, counted once ===
# AoF/GF Advanced Rules v3.5.1 p.13, "Rules Priority & Stacking Effects": "Effects from multiple
# instances of the same special rule or spell don't stack, unless it is a rule with (X) in its
# name, or unless it is specified otherwise." Fast / Rapid Charge carry no (X). The aura expansion
# (OPRArmyManager.expand_auras_of) stamps the bare base onto the unit, so the unit holds both names.

func test_fast_plus_fast_aura_counts_fast_once() -> void:
	# Captain Blackfang (vampiric_undead) carries Fast AND Fast Aura -> 8"/16", not 10"/20".
	for rules in [["Fast", "Fast Aura"], ["Fast Aura", "Fast"]]:
		var b := _controller().move_bands_for_props({
			"game_system": "aof", "faction_folder": "vampiric_undead", "special_rules": rules})
		assert_int(b["advance"]).is_equal(8)    # 6 + 2, once
		assert_int(b["rush"]).is_equal(16)       # 12 + 4, once


func test_fast_aura_with_its_expanded_bare_fast_counts_fast_once() -> void:
	# The plain aura carrier: expansion adds the bare "Fast" next to "Fast Aura".
	var b := _controller().move_bands_for_props({
		"game_system": "aof", "faction_folder": "vampiric_undead", "special_rules": ["Fast Aura", "Fast"]})
	assert_int(b["advance"]).is_equal(8)
	assert_int(b["rush"]).is_equal(16)


func test_fast_aura_alone_still_moves_the_bands_once() -> void:
	# No expansion (headless caller): the registry alias of the aura alone must still bite, once.
	var b := _controller().move_bands_for_props({
		"game_system": "aof", "faction_folder": "vampiric_undead", "special_rules": ["Fast Aura"]})
	assert_int(b["advance"]).is_equal(8)
	assert_int(b["rush"]).is_equal(16)


func test_rapid_advance_plus_its_aura_adds_the_advance_band_once() -> void:
	# Same family (Wood Elves, AoF Skirmish): the expansion turns "Rapid Advance Aura" into a bare
	# "Rapid Advance" next to it -> Advance 6 + 4 = 10", not 14". Rush is untouched.
	var b := _controller().move_bands_for_props({
		"game_system": "aofs", "faction_folder": "wood_elves", "special_rules": ["Rapid Advance Aura", "Rapid Advance"]})
	assert_int(b["advance"]).is_equal(10)
	assert_int(b["rush"]).is_equal(12)


func test_move_bands_clamps_at_zero() -> void:
	# A heavy Slow plus a debuff spell token can't drive the bands negative.
	var b := _controller().move_bands_for_props({
		"special_rules": ["Slow"],
		"spell_move_mod": {"advance": -9, "rush": -99},
	})
	assert_int(b["advance"]).is_equal(0)
	assert_int(b["rush"]).is_equal(0)


# === NML-1121: ghostly_undead/shadow_stalkers "Ethereal" — registry primitive "Teleport" now
# carries advance_mod/rush_mod -6/-6 (Army Forge v3.5.3 text: "Once per activation, before
# attacking, place this model anywhere fully within 6\" of its position. This model moves -6\"
# when using Advance, and -6\" when using Rush/Charge."), and "Teleport" joined the registry
# pass's primitive allowlist (movement_range_controller.gd:179) so it can be read at all. ===

func test_move_bands_ethereal_registry_only() -> void:
	# No description text (a stripped/bundled AI list, e.g., the Godot-free trainer loader) — the
	# REGISTRY pass alone must still apply the -6/-6. Rules 3.6 (MOR-19b): the penalty rides only
	# in the placement activation, so the stamp is set to the live serial here.
	var b := _controller().move_bands_for_props({
		"game_system": "aof", "faction_folder": "ghostly_undead", "special_rules": ["Ethereal"],
		"teleport_activation": AiActRecorder.activation_serial,
	})
	assert_int(b["advance"]).is_equal(0)   # 6 - 6
	assert_int(b["rush"]).is_equal(6)      # 12 - 6


func test_move_bands_ethereal_description_and_registry_do_not_double_apply() -> void:
	# With the imported rule TEXT present (the table's real import path), the description pass
	# marks Ethereal "counted" for both bands (:108-115) before the registry pass runs, and the
	# registry pass skips any band already counted (:174-176) — so the -6/-6 applies exactly ONCE.
	# A double-apply would clamp advance to 0 either way (masking the bug there), but rush tells:
	# 12 - 6 - 6 = 0 (double) vs the correct 12 - 6 = 6 (single). Rules 3.6 (MOR-19b): the stamp
	# matches the live serial, so the activation's -6/-6 is live.
	var desc := {"Ethereal": "Once per activation, before attacking, place this model anywhere " \
		+ "fully within 6\" of its position. This model moves -6\" when using Advance, and -6\" " \
		+ "when using Rush/Charge."}
	var b := _controller().move_bands_for_props({
		"game_system": "aof", "faction_folder": "ghostly_undead", "special_rules": ["Ethereal"],
		"rule_descriptions": desc, "teleport_activation": AiActRecorder.activation_serial,
	})
	assert_int(b["advance"]).is_equal(0)   # 6 - 6, once (clamp would mask a double-apply here)
	assert_int(b["rush"]) \
		.override_failure_message("Ethereal's -6\" rush mod applied twice (description AND registry pass) — expected 6") \
		.is_equal(6)                        # 12 - 6, once


# === radii / colour (base-anchored, reused from the range-ring approximation) ===

func test_base_radius_round() -> void:
	assert_float(_controller().base_radius_for_props({"base_size_round": 40})).is_equal_approx(0.02, 0.0001)


func test_band_radius_adds_distance() -> void:
	# 32 mm base (0.016) + 12" (0.3048) = 0.3208 m
	assert_float(_controller().band_radius_for_props({}, 12)).is_equal_approx(0.016 + 12 * 0.0254, 0.0001)


func test_color_by_player_id() -> void:
	assert_bool(_controller().color_for_props({"player_id": 2}) == OPRArmyManager.PLAYER_COLORS[2]).is_true()


func test_color_neutral_without_player() -> void:
	assert_bool(_controller().color_for_props({}) == MovementRangeController.NEUTRAL_COLOR).is_true()


# === per-model toggle ===

func test_toggle_shows_then_hides() -> void:
	var c := _controller()
	var m := _model()
	c.toggle([m])
	assert_bool(c.is_active(m)).is_true()
	assert_int(c.active_count()).is_equal(1)
	# World-anchored: the indicator is a child of the CONTROLLER, not of the model.
	assert_bool(c.get_node_or_null(MovementRangeController.ROOT_NODE_NAME) != null).is_true()
	assert_bool(m.get_node_or_null(MovementRangeController.ROOT_NODE_NAME) == null).is_true()
	c.toggle([m])
	assert_bool(c.is_active(m)).is_false()
	assert_int(c.active_count()).is_equal(0)
	await get_tree().process_frame  # clear() uses queue_free (deferred) — let the node be removed
	assert_bool(c.get_node_or_null(MovementRangeController.ROOT_NODE_NAME) == null).is_true()


func test_refresh_keeps_one_exit_handler_and_still_removes_the_ring() -> void:
	var c := _controller()
	var m := _model()
	var before := m.tree_exiting.get_connections().size()
	c.toggle([m])
	# A Speed Feat redraws the ring while the model is still on the table.
	c.clear(m)
	await assert_error(func() -> void: c.toggle([m])).is_success()
	assert_int(m.tree_exiting.get_connections().size()).is_equal(before + 1)
	c.clear_all()
	await assert_error(func() -> void: c.toggle([m])).is_success()
	assert_int(m.tree_exiting.get_connections().size()).is_equal(before + 1)
	assert_int(c.active_count()).is_equal(1)
	remove_child(m)
	assert_int(c.active_count()).is_equal(0)
	await get_tree().process_frame
	assert_int(c.get_child_count()).is_equal(0)


func test_indicator_stays_put_when_model_moves() -> void:
	# The indicator anchors at the model's spot and must NOT follow it, so the player can drag
	# the mini toward a band edge to judge reach.
	var c := _controller()
	var m := _model()
	m.global_position = Vector3(0.5, 0.0, 0.3)
	c.toggle([m])
	var ring := c.get_node_or_null(MovementRangeController.ROOT_NODE_NAME) as Node3D
	assert_bool(ring != null).is_true()
	assert_float(ring.global_position.x).is_equal_approx(0.5, 0.001)
	assert_float(ring.global_position.z).is_equal_approx(0.3, 0.001)
	# Move the mini — the world-anchored indicator stays put.
	m.global_position = Vector3(1.0, 0.0, 0.8)
	assert_float(ring.global_position.x).is_equal_approx(0.5, 0.001)
	assert_float(ring.global_position.z).is_equal_approx(0.3, 0.001)


func test_clear_all_removes_every_indicator() -> void:
	var c := _controller()
	var a := _model()
	var b := _model()
	c.toggle([a, b])
	assert_int(c.active_count()).is_equal(2)
	c.clear_all()
	assert_int(c.active_count()).is_equal(0)


## Rapid Rush (army-book rule, quick-win batch): "This model moves +6" when using Rush actions." —
## the Rush/Charge band gains 6", Advance stays untouched. Parsed from the official description text.
func test_move_bands_rapid_rush_from_description() -> void:
	var desc := {"Rapid Rush": "This model moves +6\" when using Rush actions."}
	var b := _controller().move_bands_for_props({"special_rules": ["Rapid Rush"], "rule_descriptions": desc})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(18)       # 12 + 6


func test_move_bands_rapid_rush_name_fallback() -> void:
	# Without (parseable) description text the constant fallback still applies — same seam as Fast/Slow.
	var b := _controller().move_bands_for_props({"special_rules": ["Rapid Rush"]})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(18)


func test_move_bands_rapid_rush_is_rush_only() -> void:
	var b := _controller().move_bands_for_props({"special_rules": ["Rapid Rush"],
		"game_system": "gf", "faction_folder": "battle_brothers"})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(18)
	assert_int(b["charge"]).is_equal(12)


## Autonomous wave 2026-07-19: Quick (+2/+2), Rapid Advance (+4 Advance only), Swift name-fallback.
func test_move_bands_quick_and_rapid_advance_fallbacks() -> void:
	var q := _controller().move_bands_for_props({"special_rules": ["Quick"]})
	assert_int(q["advance"]).is_equal(8)
	assert_int(q["rush"]).is_equal(14)
	var ra := _controller().move_bands_for_props({"special_rules": ["Rapid Advance"]})
	assert_int(ra["advance"]).is_equal(10)
	assert_int(ra["rush"]).is_equal(12)


func test_move_bands_swift_name_fallback_cancels_slow() -> void:
	# Without any descriptions the bare NAME pair must still cancel (the description-negation
	# path is covered by test_move_bands_swift_negates_slow).
	var b := _controller().move_bands_for_props({"special_rules": ["Slow", "Swift"]})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(12)


func test_move_bands_royal_legion_charge_bonus_only() -> void:
	var b := _controller().move_bands_for_props({
		"game_system": "aof", "faction_folder": "mummified_undead",
		"special_rules": ["Royal Legion"]})
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(12)
	assert_int(b["charge"]).is_equal(14)


## Rapid Charge (GF/AoF army books v3.5.3): "This model moves +4" when using Charge actions." — its
## registry entry is `Fast | rush_mod=4, charge_only=true`. Charge only: the Rush band stays the
## plain 12", only the Charge band grows. Same for the aura.
func test_move_bands_rapid_charge_is_charge_only() -> void:
	for system_faction in [["gf", "daemons_of_war"], ["aof", "dark_elves"]]:
		for rule_name in ["Rapid Charge", "Rapid Charge Aura"]:
			var b := _controller().move_bands_for_props({
				"game_system": system_faction[0], "faction_folder": system_faction[1],
				"special_rules": [rule_name]})
			var where := "%s %s/%s" % [rule_name, system_faction[0], system_faction[1]]
			assert_int(b["advance"]).override_failure_message("%s moved the Advance band" % where).is_equal(6)
			assert_int(b["rush"]).override_failure_message("%s moved the Rush band (charge only)" % where).is_equal(12)
			assert_int(b["charge"]).override_failure_message("%s: Charge must be 12 + 4" % where).is_equal(16)


# === Grounded Speed (aof volcanic_dwarves; registry `Fast | advance_mod=2, rush_mod=4,
# terrain_within_in=1`): the CONDITIONAL band. The core answers it per activation — the
# majority of the unit's models within the entry's own 1" of terrain, over the twin query
# (core terrain::base_in_terrain <-> TerrainRules.base_in_terrain, sim.rs
# grounded_speed_bonus_in). The table's band pass must answer the SAME verdict, from the
# activation context riding in props ("activation_board" — the spell_move_mod precedent:
# the pure pass needs no new plumbing). In the open: the printed bands only. ===

func _grounded_props() -> Dictionary:
	return {"game_system": "aof", "faction_folder": "volcanic_dwarves",
		"special_rules": ["Grounded Speed"]}

func _board(positions: Array, sample: Callable) -> Dictionary:
	return {"positions": positions, "terrain_at": sample}

func test_move_bands_grounded_speed_in_the_open_stays_printed() -> void:
	# A ruin zone beyond the base ring's reach (widened base + 1" proximity tops out at
	# x = 0.016 + 0.0254 = 0.0414 m): the open — no bonus.
	var open_sampler := func(p: Vector3) -> int: return TerrainRules.TerrainType.RUINS if p.x > 1.0 else TerrainRules.TerrainType.NONE
	var props := _grounded_props()
	props["activation_board"] = _board([Vector3(0.0, 0.0, 0.0)], open_sampler)
	var b := _controller().move_bands_for_props(props)
	assert_int(b["advance"]) \
		.override_failure_message("Grounded Speed moved the advance band in the open (the flat registry pass)") \
		.is_equal(6)
	assert_int(b["rush"]) \
		.override_failure_message("Grounded Speed moved the rush band in the open (the flat registry pass)") \
		.is_equal(12)
	assert_int(b["charge"]).is_equal(12)


func test_move_bands_grounded_speed_within_1in_of_terrain_gets_bonus() -> void:
	# The base EDGE plus the rule's own 1" proximity reaches the ruin cell (ring x = 0.0414
	# >= 0.04) while the bare base (0.016) would not — the widened ring is what triggers.
	var ruin_sampler := func(p: Vector3) -> int: return TerrainRules.TerrainType.RUINS if p.x >= 0.04 else TerrainRules.TerrainType.NONE
	var props := _grounded_props()
	props["activation_board"] = _board([Vector3(0.0, 0.0, 0.0)], ruin_sampler)
	var b := _controller().move_bands_for_props(props)
	assert_int(b["advance"]) \
		.override_failure_message("Grounded Speed within 1\" of terrain must add +2\"") \
		.is_equal(8)
	assert_int(b["rush"]).is_equal(16)
	assert_int(b["charge"]).is_equal(16)


func test_move_bands_grounded_speed_majority_of_models_decides() -> void:
	# Core parity: the MAJORITY of the unit's models within terrain flips the band — 1 of 2
	# does not (sim.rs: near * 2 <= models -> no bonus).
	var ruin_sampler := func(p: Vector3) -> int: return TerrainRules.TerrainType.RUINS if p.x >= 0.08 else TerrainRules.TerrainType.NONE
	var props := _grounded_props()
	props["activation_board"] = _board(
		[Vector3(0.0, 0.0, 0.0), Vector3(0.12, 0.0, 0.0)], ruin_sampler)
	var b := _controller().move_bands_for_props(props)
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(12)


func test_move_bands_grounded_speed_absent_board_reads_false() -> void:
	# No board context (headless callers, the recorder): the condition honestly fails —
	# printed bands, exactly the core's absent-board semantics.
	var b := _controller().move_bands_for_props(_grounded_props())
	assert_int(b["advance"]).is_equal(6)
	assert_int(b["rush"]).is_equal(12)


func test_move_bands_grounded_speed_band_trace_names_rule_and_verdict() -> void:
	# Rules-must-log: the band trace names the rule and the terrain verdict — the pass
	# writes it into the activation_board (dicts are by-reference), so any caller can log it.
	var ruin_sampler := func(p: Vector3) -> int: return TerrainRules.TerrainType.RUINS if p.x >= 0.04 else TerrainRules.TerrainType.NONE
	var near := _grounded_props()
	near["activation_board"] = _board([Vector3(0.0, 0.0, 0.0)], ruin_sampler)
	_controller().move_bands_for_props(near)
	assert_str(near["activation_board"].get("band_trace", "")) \
		.override_failure_message("the band trace must name the rule and the terrain verdict") \
		.is_equal("Grounded Speed: within 1\" of terrain -> +2\"/+4\"")
	var open_sampler := func(p: Vector3) -> int: return TerrainRules.TerrainType.RUINS if p.x > 1.0 else TerrainRules.TerrainType.NONE
	var open_props := _grounded_props()
	open_props["activation_board"] = _board([Vector3(0.0, 0.0, 0.0)], open_sampler)
	_controller().move_bands_for_props(open_props)
	assert_str(open_props["activation_board"].get("band_trace", "")) \
		.override_failure_message("the open's no-bonus verdict must be traced too") \
		.is_equal("Grounded Speed: in the open -> no bonus")


# === B10 (test game 2): movement-mod audit — partial parses must not eat a band ===
func test_move_bands_fast_partial_description_fills_missing_band() -> void:
	# A Fast description whose rush half is unparseable used to mark the WHOLE rule counted and
	# suppress the name fallback — the +4" rush/charge bonus vanished (the maintainer's cap read
	# 12" on a Fast vehicle). The fallback now fills exactly the missing band.
	var b := _controller().move_bands_for_props({
		"special_rules": ["Fast"],
		"rule_descriptions": {"Fast": "Moves +2\" when Advancing. It is very fast."},
	})
	assert_int(b["advance"]).is_equal(8)    # 6 + 2 from the description
	assert_int(b["rush"]).is_equal(16)       # 12 + 4 from the per-band name fallback
	# Mirror case: only the rush half parses — advance comes from the fallback.
	var b2 := _controller().move_bands_for_props({
		"special_rules": ["Fast"],
		"rule_descriptions": {"Fast": "Moves +4\" when using Rush or Charge actions."},
	})
	assert_int(b2["advance"]).is_equal(8)
	assert_int(b2["rush"]).is_equal(16)


func test_move_bands_slow_partial_description_fills_missing_band() -> void:
	var b := _controller().move_bands_for_props({
		"special_rules": ["Slow"],
		"rule_descriptions": {"Slow": "Moves -2\" when Advancing."},
	})
	assert_int(b["advance"]).is_equal(4)    # 6 - 2 from the description
	assert_int(b["rush"]).is_equal(8)        # 12 - 4 from the per-band fallback


func test_bands_for_model_resolves_unit_via_parent_meta() -> void:
	# B10: a nested pickable child (mount part / proxy mesh) resolves its unit through the PARENT's
	# game_unit meta instead of silently reading bare 6"/12" bands.
	var c := _controller()
	var gu := GameUnit.new()
	gu.unit_properties = {"special_rules": ["Fast"], "player_id": 1, "name": "F", "quality": 4, "defense": 4}
	var parent: Node3D = auto_free(Node3D.new())
	add_child(parent)
	parent.set_meta("game_unit", gu)
	var child := Node3D.new()
	parent.add_child(child)
	var b := c.bands_for_model(child)
	assert_int(b["advance"]).is_equal(8)
	assert_int(b["rush"]).is_equal(16)


func _bands_of_unit_with(rules: Array) -> Dictionary:
	var gu := GameUnit.new()
	gu.unit_properties = {"special_rules": rules, "player_id": 1, "name": "M", "quality": 4, "defense": 4}
	var node: Node3D = auto_free(Node3D.new())
	add_child(node)
	node.set_meta("game_unit", gu)
	return _controller().ui_bands_for_model(node)


func test_musician_unit_human_bands_get_plus_one_inch() -> void:
	# army data 3.6 (_common.json): Musician = +1" on move actions; rings and the strict cap read these.
	var b := _bands_of_unit_with(["Musician"])
	assert_int(b["advance"]).is_equal(7)
	assert_int(b["rush"]).is_equal(13)
	assert_int(b["charge"]).is_equal(13)
	# control: no Musician stays 6/12; Fast stacks with Musician (8+1 / 16+1)
	var plain := _bands_of_unit_with([])
	assert_int(plain["advance"]).is_equal(6)
	assert_int(plain["rush"]).is_equal(12)
	var fm := _bands_of_unit_with(["Fast", "Musician"])
	assert_int(fm["advance"]).is_equal(9)
	assert_int(fm["rush"]).is_equal(17)


## A unit of a real book: its faction section decides which Bounding-family names resolve.
func _ui_bands_of_book_unit(faction: String, rules: Array) -> Dictionary:
	var gu := GameUnit.new()
	gu.unit_properties = {"special_rules": rules, "player_id": 1, "name": "W", "quality": 4, "defense": 4,
		"game_system": "gf", "faction_folder": faction}
	var node: Node3D = auto_free(Node3D.new())
	add_child(node)
	node.set_meta("game_unit", gu)
	return _controller().ui_bands_for_model(node)


func test_wolfborn_unit_human_bands_include_the_best_d3_roll() -> void:
	# army data 3.6 (wolf_brothers): on activation the unit may move up to D3". The player rolls it by
	# hand, so the human's rings and strict cap show the best roll (+3") on every band.
	var b := _ui_bands_of_book_unit("wolf_brothers", ["Wolfborn"])
	assert_int(b["advance"]).is_equal(9)
	assert_int(b["rush"]).is_equal(15)
	assert_int(b["charge"]).is_equal(15)
	# Enhanced Wolfborn moves 2D3" instead: best roll +6" (the larger family member wins, no stacking)
	var e := _ui_bands_of_book_unit("wolf_brothers", ["Wolfborn", "Enhanced Wolfborn"])
	assert_int(e["advance"]).is_equal(12)
	assert_int(e["rush"]).is_equal(18)
	# stacks with Fast (8+3 / 16+3)
	var f := _ui_bands_of_book_unit("wolf_brothers", ["Fast", "Wolfborn"])
	assert_int(f["advance"]).is_equal(11)
	assert_int(f["rush"]).is_equal(19)


func test_wolfborn_widening_stays_out_of_the_ai_bands_and_the_wrong_book() -> void:
	# controls: the AI adds its own seeded roll on top of bands_for_model, so that call must stay plain;
	# the same rule name in a book that does not field it does nothing; no rule stays 6/12.
	var gu := GameUnit.new()
	gu.unit_properties = {"special_rules": ["Wolfborn"], "player_id": 1, "name": "W", "quality": 4,
		"defense": 4, "game_system": "gf", "faction_folder": "wolf_brothers"}
	var node: Node3D = auto_free(Node3D.new())
	add_child(node)
	node.set_meta("game_unit", gu)
	var plain := _controller().bands_for_model(node)
	assert_int(plain["advance"]).is_equal(6)
	assert_int(plain["rush"]).is_equal(12)
	var wrong := _ui_bands_of_book_unit("eternal_dynasty", ["Wolfborn"])
	assert_int(wrong["advance"]).is_equal(6)
	assert_int(wrong["rush"]).is_equal(12)
	assert_int(_ui_bands_of_book_unit("wolf_brothers", [])["advance"]).is_equal(6)


func test_human_bounding_reach_is_the_ai_worst_case_for_the_same_unit() -> void:
	# the core's Bounding pick (NmlCore.bounding_place): never a second reading
	var gu := GameUnit.new()
	gu.unit_properties = {"special_rules": ["Wolfborn"], "player_id": 1, "name": "W", "quality": 4,
		"defense": 4, "game_system": "gf", "faction_folder": "wolf_brothers"}
	assert_float(CoreActivation.bounding_worst_reach_in(gu)).is_equal(3.0)
	assert_array(SoloController.bounding_rule_names(gu)).is_equal(["Wolfborn"])


func test_reach_hunt_keeps_rush_and_charge_bands_distinct() -> void:
	var covered := 0
	for system in RulesRegistry.SYSTEMS:
		var factions: Dictionary = RulesRegistry.map_for(system).get("factions", {})
		for faction in factions:
			if not factions[faction].has("Reach Hunt"):
				continue
			covered += 1
			var props := {"game_system": system, "faction_folder": faction, "special_rules": ["Reach Hunt"]}
			var bands := MovementRangeController.move_bands_for_props(props)
			assert_int(bands["advance"]).is_equal(6)
			assert_int(bands["rush"]).is_equal(12)
			assert_int(bands.get("charge", -1)).is_equal(14)
			props["special_rules"] = ["Fast", "Reach Hunt"]
			bands = MovementRangeController.move_bands_for_props(props)
			assert_int(bands["rush"]).is_equal(16)
			assert_int(bands.get("charge", -1)).is_equal(18)
	assert_int(covered).is_greater_equal(7)
