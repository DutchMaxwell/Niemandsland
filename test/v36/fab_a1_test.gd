extends GdUnitTestSuite
## FAB-C20/C-F20 (rules 3.6, EPOCH_73_V36): the on-6 save label and the AP number that travels with it, read
## through the REAL `_solo_resolve_saves` (a weapon path with its own call sites; only the save batch is
## recorded). The spell half of this suite (Purge / Reap / Scourge on the live spell save) drove the table's
## deleted `_solo_resolve_spell_damage` and went with it (one-core-cast D4/D5); the core prices those facets in
## `core/nml-core/src/sim.rs` (`spell_applied_facets`) and `core/nml-core/src/dice.rs`.


var _epoch_before := 0


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	RulesRegistry.reset_cache()


func _unit(pid: int, unit_name: String, models: int) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "faba1_%d_%s" % [pid, unit_name]
	u.unit_properties = {"player_id": pid, "name": unit_name, "quality": 4, "defense": 4,
		"special_rules": [], "game_system": "gf", "faction_folder": "dwarf_guilds"}
	for i in models:
		var m := ModelInstance.new()
		m.is_alive = true
		m.wounds_current = 1
		m.wounds_max = 1
		u.models.append(m)
	return u


## FAB-C20: a probe that keeps the real `_solo_resolve_saves` and records the save batches instead of
## rolling them, so the on-6 label and the AP number it travels with can be asserted together.
class ProbeLabel extends "res://scripts/main.gd":
	var batches: Array = []

	func _solo_save_batch(_striker: GameUnit, _defender: GameUnit, weapon_name: String, count: int,
			_base_defense: int, ap: int, _profile: Dictionary, _human_defends: bool, _bane: bool,
			_apply_deadly: bool = true, _over9: bool = false, _solo: Dictionary = {},
			_dist_in: float = -1.0, _charge_from_in: float = 0.0, _bane_from: int = 6, _shooting: bool = false) -> int:
		batches.append({"name": weapon_name, "count": count, "ap": ap})
		return 0


func _log_text(main) -> String:
	var lines: Array = []
	for e in main.battle_log.entries():
		lines.append(str(e["text"]))
	return "\n".join(lines)


## One real on-6 save resolution: a plain gun with 3 hits, two of them unmodified 6s.
func _on6_run(epoch: int, rules: Array, faction: String, rending: bool = false,
		destructive: bool = false) -> Dictionary:
	AiActRecorder.rules_epoch = epoch
	var main: ProbeLabel = auto_free(ProbeLabel.new())
	main.battle_log = auto_free(BattleLog.new())
	main.solo_ai_slots = {2: true}
	var striker := _unit(1, "Striker", 3)
	striker.unit_properties["faction_folder"] = faction
	var defender := _unit(2, "Guard", 3)
	var profile := {"name": "Gun", "attacks": 3, "ap": 0, "deadly": 0, "range": 12, "rules": rules}
	if rending:
		profile["rending"] = true
	if destructive:
		profile["destructive"] = true
	await main._solo_resolve_saves(striker, defender, "Gun", [6, 6, 1], 3, 4, profile, false, false)
	return {"log": _log_text(main), "batches": main.batches}


## FAB-C20/C-F20: a Fracture carrier's unmodified 6s are labelled Fracture, at the same AP(+2).
func test_fracture_names_itself_on_the_on6_batch() -> void:
	var run := await _on6_run(AiActRecorder.EPOCH_73_V36, ["Fracture"], "dwarf_guilds")
	assert_str(run["log"]).override_failure_message(
		"the on-6 line must name Fracture, not Crack (log: %s)" % run["log"]).contains(
			"Fracture: 2 hits on a 6 → AP(+2)")
	assert_int(run["batches"][0]["ap"]).is_equal(2)
	assert_int(run["batches"][0]["count"]).is_equal(2)


## FAB-C20/C-F20: a Shatter carrier's unmodified 6s are labelled Shatter, at the same AP(+3).
func test_shatter_names_itself_on_the_on6_batch() -> void:
	var run := await _on6_run(AiActRecorder.EPOCH_73_V36, ["Shatter"], "jackals")
	assert_str(run["log"]).override_failure_message(
		"the on-6 line must name Shatter, not Crack (log: %s)" % run["log"]).contains(
			"Shatter: 2 hits on a 6 → AP(+3)")
	assert_int(run["batches"][0]["ap"]).is_equal(3)
	assert_int(run["batches"][0]["count"]).is_equal(2)


## FAB-C20: the literal Crack entry keeps its name and its number.
func test_plain_crack_still_says_crack() -> void:
	var run := await _on6_run(AiActRecorder.EPOCH_73_V36, ["Crack"], "human_defense_force")
	assert_str(run["log"]).contains("Crack: 2 hits on a 6 → AP(+2)")
	assert_int(run["batches"][0]["ap"]).is_equal(2)


## FAB-C20: Rending and Destructive keep their fixed AP(+4) and their own labels.
func test_rending_and_destructive_labels_and_numbers_are_unchanged() -> void:
	var rending := await _on6_run(AiActRecorder.EPOCH_73_V36, [], "dwarf_guilds", true)
	assert_str(rending["log"]).contains("Rending: 2 hits on a 6 → AP(+4)")
	assert_int(rending["batches"][0]["ap"]).is_equal(4)
	var destructive := await _on6_run(AiActRecorder.EPOCH_73_V36, [], "dwarf_guilds", false, true)
	assert_str(destructive["log"]).contains("Destructive: 2 hits on a 6 → AP(+4)")
	assert_int(destructive["batches"][0]["ap"]).is_equal(4)
