extends GdUnitTestSuite
## Core door & caller proof for MovementRangeController.move_bands_for_props -> NmlCore.permanent_move_band_key
## (`unit::permanent_move_band_key`): system/faction lookup, exact accepted primitives, Aura suffix & duplicates,
## uses_per_game exclusion (Speed Feat), alias before/after printed rules, and key consumption only at the original point.

const Movement := preload("res://scripts/movement_range_controller.gd")
const FACTION := "permanent_band_door_fixture"


class EligibilityProbe extends RefCounted:
	var calls: Array = []
	var real := CoreActivation.rules_core()

	func base_move_bands() -> Vector2i:
		return real.base_move_bands()

	func movement_rule_names(rules: PackedStringArray) -> PackedStringArray:
		return real.movement_rule_names(rules)

	func printed_movement(system: String, names: PackedStringArray) -> Dictionary:
		return real.printed_movement(system, names)

	func fold_move_bands_with_rules(a, r, c, sa, sr, printed, registry, widened, prior) -> Dictionary:
		return real.fold_move_bands_with_rules(a, r, c, sa, sr, printed, registry, widened, prior)

	func printed_move_delta(system: String, rule: String, swift: bool) -> Variant:
		return real.printed_move_delta(system, rule, swift)

	func permanent_move_band_key(base_name: String, entry: Dictionary, applied_keys: PackedStringArray) -> Variant:
		calls.append({"base": base_name, "prim": entry.get("primitive"), "applied": Array(applied_keys)})
		return real.permanent_move_band_key(base_name, entry, applied_keys)

	func ethereal_band_gate(rule_name: String, teleport_act: int, act_serial: int, adv_mod: int, rush_mod: int,
			rules_epoch: int) -> Dictionary:
		return real.ethereal_band_gate(rule_name, teleport_act, act_serial, adv_mod, rush_mod, rules_epoch)

	func fold_move_bands(advance: int, rush: int, charge_extra: int, spell_advance: int, spell_rush: int) -> PackedInt64Array:
		return real.fold_move_bands(advance, rush, charge_extra, spell_advance, spell_rush)


var _saved_epoch: int
var _saved_serial: int


func before_test() -> void:
	_saved_epoch = AiActRecorder.rules_epoch
	_saved_serial = AiActRecorder.activation_serial
	var factions: Dictionary = RulesRegistry.map_for("aof")["factions"]
	factions[FACTION] = {
		"Fast Aura": {"primitive": "Fast", "params": {"advance_mod": 2, "rush_mod": 4}},
		"Slow Aura": {"primitive": "Slow", "params": {"advance_mod": -2, "rush_mod": -4}},
		"Quick Aura": {"primitive": "Quick", "params": {"advance_mod": 2, "rush_mod": 2}},
		"Rapid Advance Aura": {"primitive": "Rapid Advance", "params": {"advance_mod": 4, "rush_mod": 0}},
		"Rapid Rush Aura": {"primitive": "Rapid Rush", "params": {"advance_mod": 0, "rush_mod": 6, "charge_mod": 0}},
		"Alias": {"primitive": "Quick", "params": {"advance_mod": 1, "rush_mod": 3}},
		"Alias Aura": {"primitive": "Quick", "params": {"advance_mod": 5, "rush_mod": 5}},
		"Ethereal": {"primitive": "Teleport", "params": {"advance_mod": -6, "rush_mod": -6}},
		"Ethereal Aura": {"primitive": "Teleport", "params": {"advance_mod": -2, "rush_mod": -2}},
		"FeatOnly": {"primitive": "Quick", "params": {"advance_mod": 3, "rush_mod": 3, "uses_per_game": 1}},
		"ZeroUses": {"primitive": "Quick", "params": {"advance_mod": 1, "rush_mod": 1, "uses_per_game": 0}},
		"Unautomated": {"primitive": null, "params": {"advance_mod": 9, "rush_mod": 9}},
		"BadPrim": {"primitive": "Bounding", "params": {"advance_mod": 9, "rush_mod": 9}},
	}


func after_test() -> void:
	RulesRegistry.map_for("aof")["factions"].erase(FACTION)
	AiActRecorder.rules_epoch = _saved_epoch
	AiActRecorder.activation_serial = _saved_serial


func test_caller_queries_core_door_and_consumes_keys_only_at_original_point() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	AiActRecorder.activation_serial = 42
	var probe := EligibilityProbe.new()
	AiEv.core = probe
	var applied := []
	# Ethereal is NOT placed (teleport_activation != 42) so ethereal_band_gate skips it BEFORE line 187:
	# "Ethereal" must NOT enter applied_keys when Ethereal Aura is queried next!
	# Alias IS consumed at line 187, so "Alias" MUST be in applied_keys when Alias Aura is queried next.
	var bands := Movement.move_bands_for_props({
		"game_system": "aof",
		"faction_folder": FACTION,
		"teleport_activation": -1,
		"special_rules": ["Fast", "Ethereal", "Ethereal Aura", "Alias", "Alias Aura", "FeatOnly"],
	}, applied)
	AiEv.core = probe.real

	assert_int(probe.calls.size()).is_equal(6)
	if probe.calls.size() < 6:
		return
	# First registry call already sees printed "Fast" in applied_keys.
	assert_array(probe.calls[0]["applied"]).contains_exactly(["Fast"])
	# After unplaced Ethereal was rejected by ethereal_band_gate, "Ethereal" is STILL not consumed.
	assert_str(str(probe.calls[2]["base"])).is_equal("Ethereal Aura")
	assert_bool((probe.calls[2]["applied"] as Array).has("Ethereal")).is_false()
	# After Ethereal Aura applied, "Ethereal" IS consumed for subsequent entries.
	assert_bool((probe.calls[3]["applied"] as Array).has("Ethereal")).is_true()
	# After Alias applied, "Alias" IS consumed before Alias Aura runs.
	assert_str(str(probe.calls[4]["base"])).is_equal("Alias Aura")
	assert_bool((probe.calls[4]["applied"] as Array).has("Alias")).is_true()
	# Fast (+2/+4) + Ethereal Aura (-2/-2) + Alias (+1/+3) = 7/17/17 (Alias Aura +5/+5 and FeatOnly +3/+3 skipped).
	assert_dict(bands).is_equal({"advance": 7, "rush": 17, "charge": 17})
	assert_array(applied).contains_exactly(["Fast", "Alias"])


func test_the_last_gate_keeps_its_trace_even_when_it_adds_no_name() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	AiActRecorder.activation_serial = 17
	var faction: Dictionary = RulesRegistry.map_for("aof")["factions"][FACTION]
	faction["Trail"] = {"primitive": "Quick", "params": {"terrain_within_in": 1, "rush_mod": 3}}
	for first in ["Trail", "Ethereal"]:
		var board := {"positions": [Vector3.ZERO], "terrain_at": func(_p: Vector3) -> int: return TerrainRules.TerrainType.NONE}
		var last := "Ethereal" if first == "Trail" else "Trail"
		var props := {"game_system": "aof", "faction_folder": FACTION, "activation_board": board,
			"special_rules": [first, "Alias", last, "Quick", "Alias Aura"]}
		assert_array(Movement.move_band_rule_names_for_props(props)).is_equal(["Quick", "Alias"])
		assert_str(str(board.get("band_trace", ""))).is_equal("Trail: in the open -> no bonus" if last == "Trail"
			else "Ethereal: not placed — no movement penalty this activation")


func test_speed_feat_never_leaks_into_permanent_movement_across_systems() -> void:
	for tc in [
		["gf", "orc_marauders", ["Speed Feat"]],
		["aof", "orcs", ["Speed Feat"]],
		["aofr", "orcs", ["Speed Feat"]],
		["gff", "orc_marauders", ["Speed Feat", "Speed Feat Aura"]],
		["gff", "berserker_clans", ["Speed Feat", "Speed Feat Aura"]],
		["aofs", "orcs", ["Speed Feat", "Speed Feat Aura"]],
		["aofs", "furious_tribes", ["Speed Feat", "Speed Feat Aura"]],
	]:
		var applied := []
		var bands := Movement.move_bands_for_props({
			"game_system": tc[0],
			"faction_folder": tc[1],
			"special_rules": tc[2],
		}, applied)
		assert_dict(bands).is_equal({"advance": 6, "rush": 12, "charge": 12})
		assert_array(applied).is_empty()

	# Synthetic uses_per_game: 1 rejected, 0 allowed; unautomated (primitive: null) and non-movement primitive rejected.
	var b_feat := Movement.move_bands_for_props({
		"game_system": "aof", "faction_folder": FACTION, "special_rules": ["FeatOnly", "Unautomated", "BadPrim"],
	})
	assert_dict(b_feat).is_equal({"advance": 6, "rush": 12, "charge": 12})
	var b_zero := Movement.move_bands_for_props({
		"game_system": "aof", "faction_folder": FACTION, "special_rules": ["ZeroUses"],
	})
	assert_dict(b_zero).is_equal({"advance": 7, "rush": 13, "charge": 13})


func test_alias_before_and_after_printed_rule_and_system_faction_lookup() -> void:
	# Real system/faction Aura aliases before AND after printed rules never double-stack.
	for tc in [
		["gf", "blessed_sisters", ["Fast Aura", "Fast"], {"advance": 8, "rush": 16, "charge": 16}, ["Fast"]],
		["gf", "blessed_sisters", ["Fast", "Fast Aura"], {"advance": 8, "rush": 16, "charge": 16}, ["Fast"]],
		["aofs", "brute_clans", ["Fast Aura", "Fast"], {"advance": 8, "rush": 16, "charge": 16}, ["Fast"]],
		["aofs", "brute_clans", ["Fast", "Fast Aura"], {"advance": 8, "rush": 16, "charge": 16}, ["Fast"]],
		["gff", "battle_brothers", ["Rapid Rush Aura", "Rapid Rush"], {"advance": 6, "rush": 18, "charge": 12}, ["Rapid Rush"]],
		["gff", "battle_brothers", ["Rapid Rush", "Rapid Rush Aura"], {"advance": 6, "rush": 18, "charge": 12}, ["Rapid Rush"]],
		["aof", FACTION, ["Quick Aura", "Quick"], {"advance": 8, "rush": 14, "charge": 14}, ["Quick"]],
		["aof", FACTION, ["Quick", "Quick Aura"], {"advance": 8, "rush": 14, "charge": 14}, ["Quick"]],
		["aof", FACTION, ["Rapid Advance Aura", "Rapid Advance"], {"advance": 10, "rush": 12, "charge": 12}, ["Rapid Advance"]],
		["aof", FACTION, ["Rapid Advance", "Rapid Advance Aura"], {"advance": 10, "rush": 12, "charge": 12}, ["Rapid Advance"]],
		["aof", FACTION, ["Slow Aura", "Slow"], {"advance": 4, "rush": 8, "charge": 8}, []],
		["aof", FACTION, ["Slow", "Slow Aura"], {"advance": 4, "rush": 8, "charge": 8}, []],
	]:
		var applied := []
		var bands := Movement.move_bands_for_props({
			"game_system": tc[0], "faction_folder": tc[1], "special_rules": tc[2],
		}, applied)
		assert_dict(bands).is_equal(tc[3])
		assert_array(applied).contains_exactly(tc[4])

	# Distinct faction alias before and after printed rule applies once in both orders (Scurry +1"/+2" + Fast +2"/+4"); wrong faction ignores it.
	for rules in [["Scurry", "Fast"], ["Fast", "Scurry"], ["Scurry", "Scurry", "Fast"]]:
		var b_rat := Movement.move_bands_for_props({
			"game_system": "aof", "faction_folder": "ratmen", "special_rules": rules,
		})
		assert_dict(b_rat).is_equal({"advance": 9, "rush": 18, "charge": 18})
	var b_wrong := Movement.move_bands_for_props({
		"game_system": "gf", "faction_folder": "battle_brothers", "special_rules": ["Scurry"],
	})
	assert_dict(b_wrong).is_equal({"advance": 6, "rush": 12, "charge": 12})

	# Duplicate Aura-only entry applies exactly once.
	var b_dup := Movement.move_bands_for_props({
		"game_system": "gf", "faction_folder": "blessed_sisters", "special_rules": ["Fast Aura", "Fast Aura"],
	})
	assert_dict(b_dup).is_equal({"advance": 8, "rush": 16, "charge": 16})


func test_direct_core_door_accepted_and_rejected_primitives() -> void:
	var core := CoreActivation.rules_core()
	for prim in ["Fast", "Slow", "Quick", "Rapid Advance", "Rapid Rush", "Royal Legion", "Teleport"]:
		assert_str(str(core.permanent_move_band_key("Rule Aura", {"primitive": prim, "params": {}}, PackedStringArray()))) \
			.is_equal("Rule")
	for rejected in [null, "", 42, "Bounding", "Musician", "Fearless", "Flying", "Scout", "Strider"]:
		assert_object(core.permanent_move_band_key("Rule", {"primitive": rejected, "params": {}}, PackedStringArray())) \
			.is_null()
	assert_object(core.permanent_move_band_key(
		"Rule Aura", {"primitive": "Quick", "params": {}}, PackedStringArray(["Rule"]))).is_null()
	assert_object(core.permanent_move_band_key(
		"Speed Feat", {"primitive": "Quick", "params": {"uses_per_game": 1}}, PackedStringArray())).is_null()
