extends GdUnitTestSuite
## Core door & caller proof for MovementRangeController.move_bands_for_props -> NmlCore.registry_move_bands
## (`unit::permanent_move_band_key`): system/faction lookup, exact accepted primitives, Aura suffix & duplicates,
## uses_per_game exclusion (Speed Feat), alias before/after printed rules, and key consumption only at the original point.

const Movement := preload("res://scripts/movement_range_controller.gd")
const FACTION := "permanent_band_door_fixture"


class EligibilityProbe extends RefCounted:
	var calls: Array = []
	var fault := ""
	var real := CoreActivation.rules_core()

	func registry_move_bands(names, printed, entries, stamp, serial, epoch, sa, sr, terrain, prior) -> Dictionary:
		calls.append([Array(names), Array(printed.consumed), entries.size(), stamp, serial, epoch])
		# Corrupt the input at the binding so the real door returns its empty failure result.
		if fault == "entries":
			entries.pop_back()
		elif fault == "printed":
			printed.erase("delta")
		return real.registry_move_bands(names, printed, entries, stamp, serial, epoch, sa, sr, terrain, prior)

	func movement_rule_names(rules: PackedStringArray) -> PackedStringArray:
		return real.movement_rule_names(rules)

	func printed_movement(system: String, names: PackedStringArray) -> Dictionary:
		return real.printed_movement(system, names)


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
	var rules := ["Fast", "Ethereal", "Ethereal Aura", "Alias", "Alias Aura", "FeatOnly"]
	var bands := Movement.move_bands_for_props({
		"game_system": "aof", "faction_folder": FACTION, "teleport_activation": -1, "special_rules": rules,
	}, applied)
	AiEv.core = probe.real
	assert_array(probe.calls).is_equal([[rules, ["Fast"], 6, -1, 42, AiActRecorder.EPOCH_73_V36]])
	# Fast (+2/+4) + Ethereal Aura (-2/-2) + Alias (+1/+3) = 7/17/17 (Alias Aura +5/+5 and FeatOnly +3/+3 skipped).
	assert_dict(bands).is_equal({"advance": 7, "rush": 17, "charge": 17})
	assert_array(applied).contains_exactly(["Fast", "Alias"])


func test_bad_registry_inputs_report_the_failed_door_without_returning_printed_bands() -> void:
	for fault in ["entries", "printed"]:
		var probe := EligibilityProbe.new()
		probe.fault = fault
		var results := []
		var prior := ["Prior"]
		await assert_error(func() -> void:
			AiEv.core = probe
			results.append(Movement.move_bands_for_props({"name": "Runner", "special_rules": ["Fast"]}, prior))
			AiEv.core = probe.real
		).is_push_error("MovementRangeController.move_bands_for_props: NmlCore.registry_move_bands rejected movement input for Runner")
		assert_array(results).is_equal([{}])
		assert_array(prior).is_equal(["Prior"])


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
