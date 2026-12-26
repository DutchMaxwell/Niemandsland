extends GdUnitTestSuite
## One core C-9 (shadow-run prelude): does the LIVE `CoreActivation.capture` hand the table's between-activation ledger to the
## core, and does the core's AFTER come back? The inventory (docs/one_core/STATE_DELTA_INVENTORY.md) says "the live capture never
## sends the ledger"; the capture has sent it since its first version (`AiActRecorder._stamp_gate_reads` writes `ledger` into every
## unit), so the real questions are which fields the core then READS and which of its changes the delta CARRIES.
##
## Method (no landing in the IN and chain cases, so the core's answer is the whole result): one table property is flipped between
## two fresh live captures of the same board, one core volley each (fixed faces: every throw 6, every save 1), and the throws the
## core asks for are compared. A chain runs a second volley on the state the first one left (what the core remembers) against a
## second volley on a fresh capture (what the table would send next: its own, unchanged, property). The landing cases run
## `land_delta` (the real path) on the real delta and read the table's property afterwards.
## Real: the main scene, NmlCore, `CoreActivation.capture` / `land_delta`. Constructed: OPR units (ParityTable), properties written
## by hand. Every case prints one `LEDGER_PROBE` line (the table of the 22 fields is in the PR body).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 10, "rules": []}
## The delta row of a unit, key for key (sorted): what the core hands back. A key added there is a field the landing must map.
const DELTA_KEYS := ["alive", "beat_buffs_left", "buffs_gained", "buffs_offered", "buffs_spent", "casts", "fatigued", "feats_used", "growth_markers", "lends", "limited_used", "marks_left", "moved",
	"piercing_tag_persistent", "piercing_tag_used", "pools", "positions", "precision_used", "removed", "shaken", "stamps",
	"storm_used", "surprise_attack_used", "teleport_used", "unit", "unknown", "versatile_pick_mode"]
## The round stamps the capture does NOT send (`_ledger_of` has no key for them), with the table property each is landed under.
const UNSENT_STAMPS := {"reckless_rolled_round": "reckless_rolled_round", "reckless_ap_round": "reckless_ap_round",
	"reckless_backfire_round": "reckless_backfire_round", "versatile_pick_round": "versatile_pick_round",
	"retreating_strike_round": "retreating_strike_round", "mind_control_moved_round": "mind_control_moved_round",
	"growth_strike_round": "regenerative_strength_round", "piercing_spot_round": "piercing_spot_round"}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_was: int


func before_test() -> void:
	_epoch_was = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.start(_main, [2])
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_was
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## "Att" (10 rifles, player 2) and "Def" (`foe_models` models 12" away, player 1); the overrides change the units' side dicts.
func _pair(att_over := {}, foe_over := {}, foe_models := 20) -> Array:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "models": 10, "x_in": 0.0}).merged(att_over, true), RIFLE)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "models": foe_models, "x_in": 12.0}).merged(foe_over, true), {})
	return [att, foe]


func _add_weapon(gu: GameUnit, wname: String, count: int, rules: Array) -> void:
	var w := OPRApiClient.OPRWeapon.new()
	w.name = wname
	w.range_value = 24
	w.attacks = 1
	w.count = count
	w.special_rules.assign(rules)
	(gu.source_data as OPRApiClient.OPRUnit).weapons.append(w)


## One core volley of `att` at `foe` on a fresh live capture (or on `handle`, a state an earlier volley left): the throws it asked
## ("kind xCount @target"), its log lines, its delta, and the state it left (`handle`, released by `_end`).
func _volley(att: GameUnit, foe: GameUnit, handle := 0) -> Dictionary:
	var core: Object = _main.solo_controller._core_node_ready()
	var h := handle if handle != 0 else CoreActivation.capture(_main)
	assert_int(h).override_failure_message("the live capture failed").is_not_equal(0)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}]
	var asks: Array = []
	var r: Dictionary = {}
	for _i in 64:
		r = core.step_activation(h, att.unit_id, t, false)
		if str(r["step"]) != "need_roll":
			break
		asks.append("%s x%d @%d" % [r["kind"], int(r["faces"]), int(r["target"])])
		var faces: Array = []
		for _k in int(r["faces"]):
			faces.append(1 if str(r["kind"]) == "defense" else 6)
		t.append({"t": "faces", "faces": faces})
	if handle == 0:
		core.release(h)
	var after: Dictionary = core.plain_of(int(r["handle"])).get("units", {}) if int(r.get("handle", 0)) != 0 else {}
	return {"step": str(r["step"]), "reason": str(r.get("reason", "")), "asks": asks, "delta": r.get("delta", []), "handle": int(r.get("handle", 0)),
		"activated": after.keys().filter(func(k: String) -> bool: return bool(after[k].get("activated", false)))}


func _end(volleys: Array) -> void:
	var core: Object = _main.solo_controller._core_node_ready()
	for v in volleys:
		if int((v as Dictionary)["handle"]) != 0:
			core.release(int((v as Dictionary)["handle"]))


func _row(v: Dictionary, gu: GameUnit) -> Dictionary:
	for e in v["delta"]:
		if str(e["unit"]) == gu.unit_id:
			return e
	return {}


## The reading of a volley a case compares, as text: a throw, the number of throws, whether a weapon / the storm was thrown, the
## unit's latched Versatile mode, or one marker pool in the unit's delta row.
func _read(v: Dictionary, what: String, gu: GameUnit = null) -> String:
	match what:
		"hit": return str(v["asks"][0])
		"save": return str(v["asks"][1])
		"thrown": return str(v["asks"].size())
		"pod": return str((v["asks"] as Array).has("attack x3 @4"))
		"storm": return str((v["asks"] as Array).has("attack x3 @2"))
		"mode": return str(_row(v, gu).get("versatile_pick_mode", "no row"))
		"activated": return str((v["activated"] as Array).has(gu.unit_id))
	return str(_row(v, gu).get("pools", {}).get(what, "no row"))


## A table property flipped between two fresh captures: `off` is the reading before, `on` the reading after `arm` ran.
func _flip(field: String, units: Array, arm: Callable, what: String, off: String, on: String, row_unit := 1) -> void:
	var first := await _volley(units[0], units[1])
	arm.call(units[0], units[1])
	var second := await _volley(units[0], units[1])
	_end([first, second])
	var was := _read(first, what, units[row_unit])
	var now := _read(second, what, units[row_unit])
	print("LEDGER_PROBE in %s: %s -> %s" % [field, was, now])
	assert_str(was).override_failure_message("%s: before the property is set" % field).is_equal(off)
	assert_str(now).override_failure_message("%s: after the property is set" % field).is_equal(on)


func test_in_the_spell_buff_ledger_is_sent() -> void:
	await _flip("buffs", _pair(), func(att: GameUnit, _f: GameUnit) -> void:
		_main._solo_record_spell_mod(att, "Fury", {"modifier": {"hit_mod": 1}, "scope": "shooting", "duration": "round"})
		_main._solo_mirror_spell_state(), "hit", "attack x10 @4", "attack x10 @3")


func test_in_a_spent_limited_weapon_is_sent() -> void:
	var u := _pair()
	_add_weapon(u[0], "Pod", 3, ["Limited"])
	await _flip("limited_used", u, func(att: GameUnit, _f: GameUnit) -> void: att.unit_properties["limited_used"] = ["Pod"],
		"thrown", "5", "3")


func test_in_a_spent_feat_is_sent() -> void:
	var aof := {"game_system": "aof", "faction_folder": "ghostly_undead"}
	await _flip("feats_used", _pair(aof.merged({"rules": ["Precision Feat"]}), aof), func(att: GameUnit, _f: GameUnit) -> void:
		att.unit_properties[SoloController.shot_feat_flag("Precision Feat")] = true, "hit", "attack x10 @3", "attack x10 @4")


func test_in_a_spent_precision_tag_is_sent() -> void:
	await _flip("precision_used", _pair({"faction_folder": "jackals", "rules": ["Precision Tag"]}), func(att: GameUnit, _f: GameUnit) -> void:
		att.unit_properties["precision_tag_used"] = true, "hit", "attack x10 @3", "attack x10 @4")


func test_in_a_spent_storm_attack_is_sent() -> void:
	await _flip("storm_used", _pair({"faction_folder": "daemons_of_change", "rules": ["Storm of Change"]}), func(att: GameUnit, _f: GameUnit) -> void:
		att.unit_properties["storm_used_storm_of_change"] = true, "storm", "true", "false")


## Each pool on the target is +1 to hit for its attackers (Piercing Tag markers are +AP: the save target moves instead).
func test_in_the_marker_pools_on_the_target_are_sent() -> void:
	for pool in ["spot_markers", "tag_markers", "vengeance_markers"]:
		var u := _pair()
		await _flip(pool, u, func(_a: GameUnit, foe: GameUnit) -> void: foe.unit_properties[pool] = 1, "hit", "attack x10 @4", "attack x10 @3")
	await _flip("piercing_tag_markers", _pair(), func(_a: GameUnit, foe: GameUnit) -> void:
		foe.unit_properties["piercing_tag_markers"] = 2
		foe.unit_properties["piercing_tag_source"] = "", "save", "defense x10 @4", "defense x10 @5")


## `piercing_tag_persistent` has no key of its own: the fold derives it from the NAME that placed the pool.
func test_in_the_piercing_target_name_makes_the_pool_stand() -> void:
	var u := _pair()
	u[1].unit_properties["piercing_tag_markers"] = 2
	await _flip("piercing_tag_persistent", u, func(_a: GameUnit, foe: GameUnit) -> void: foe.unit_properties["piercing_tag_source"] = "Piercing Target",
		"piercing_tag_markers", "1", "2")


func test_in_growth_markers_are_sent() -> void:
	await _flip("growth_markers", _pair({"faction_folder": "infected_colonies", "rules": ["Precision Growth"]}), func(att: GameUnit, _f: GameUnit) -> void:
		att.unit_properties["growth_precision_growth"] = 2, "hit", "attack x10 @4", "attack x10 @3")


func test_ignored_wounds_are_identified_in_the_growth_total_from_epoch_145() -> void:
	var att: GameUnit = _pair({"faction_folder": "dark_elf_raiders", "rules": ["Piercing Frenzy"]})[0]
	att.unit_properties["item_grants"] = {"item": ["Regenerative Strength"]}
	att.unit_properties["growth_regenerative_strength"] = 1
	att.unit_properties["growth_piercing_frenzy"] = 2
	AiActRecorder.rules_epoch = 144
	assert_dict(AiActRecorder._ledger_of(att)).is_equal({"growth": 3})
	AiActRecorder.rules_epoch = 145
	assert_dict(AiActRecorder._ledger_of(att)).is_equal({"growth": 3, "growth_regenerative_strength": 1})
	att.unit_properties.erase("item_grants")
	assert_dict(AiActRecorder._ledger_of(att)).is_equal({"growth": 2})


## C-10: the table's latched Versatile pick (its round and the int mode) is sent: the core keeps the table's +1 to hit (saves stay at 4+)
## instead of picking AP(+1) again (saves at 5+).
func test_in_the_versatile_pick_is_sent() -> void:
	await _flip("versatile_pick_mode", _pair({"faction_folder": "battle_brothers", "rules": ["Versatile Attack"]}), func(att: GameUnit, _f: GameUnit) -> void:
		att.unit_properties["versatile_pick_round"] = 1
		att.unit_properties["versatile_pick"] = {"hit_mod": 1, "ap": 0}, "save", "defense x10 @5", "defense x10 @4")


## C-12: `piercing_tag_used` rides the ledger (the second_wind_used shape). A Piercing Tag bearer whose table latch
## is closed places nothing: the core's save target stays the profile's own (it placed the tag again before the fix).
func test_in_the_piercing_tag_latch_is_sent() -> void:
	await _flip("piercing_tag_used", _pair({"faction_folder": "alien_hives", "rules": ["Piercing Tag(1)"]}), func(att: GameUnit, _f: GameUnit) -> void:
		att.unit_properties["piercing_tag_used"] = true, "save", "defense x10 @5", "defense x10 @4")


## C-10: Second Wind's army cap of the round is sent. The last unit of the round (the only carrier, the enemy already activated) is
## granted a second activation (not Activated any more) unless the table's cap for the round is spent.
func test_in_second_winds_round_cap_is_sent() -> void:
	var u := _pair({"faction_folder": "dark_elf_raiders", "rules": ["Martial Prowess"]})
	u[1].is_activated = true
	await _flip("second_wind_round/uses", u, func(_a: GameUnit, _f: GameUnit) -> void:
		_main.solo_controller._second_wind_round_uses[str(_main.opr_army_manager.current_round)] = 1, "activated", "false", "true", 0)


func test_second_wind_step_reads_the_acting_armys_cap_from_199(epoch: int, before: String, after: String, test_parameters := [
	[198, "true", "false"], [199, "false", "true"]
]) -> void:
	AiActRecorder.rules_epoch = epoch
	var u := _pair({"player": 1, "faction_folder": "dark_elf_raiders", "rules": ["Martial Prowess"]}, {"player": 2})
	u[1].is_activated = true
	var rules: Dictionary = _main.opr_army_manager.rule_state
	rules["second_wind_round_uses"] = {"1:2": 1}
	await _flip("second_wind_round/uses (human)", u, func(_a: GameUnit, _f: GameUnit) -> void:
		rules["second_wind_round_uses"] = {"1:1": 1}, "activated", before, after, 0)


func test_second_wind_record_carries_the_uses_of_each_army(epoch: int, uses: Dictionary, computer: int, human: int, test_parameters := [
	[198, {"1:1": 1}, 0, 0],
	[199, {"1:1": 1}, 0, 1],
	[198, {"1": 1}, 1, 1],
	[199, {"1": 1}, 1, 0]
]) -> void:
	AiActRecorder.rules_epoch = epoch
	var u := _pair()
	var army: OPRArmyManager = _main.opr_army_manager
	army.rule_state["second_wind_start"] = {"1": 3, "2": 3}
	army.rule_state["second_wind_round_uses"] = uses
	var state := BattleSim.capture(army, Callable(), Callable(), 1, 4, Callable(), Callable(), Callable(), 2)
	var plain := BattleSim.state_to_plain(state)
	AiActRecorder._stamp_gate_reads(state, plain)
	assert_int(plain.units[u[0].unit_id].ledger.second_wind_uses).is_equal(computer)
	assert_int(plain.units[u[1].unit_id].ledger.second_wind_uses).is_equal(human)


## Two volleys on ONE core state (the second on the handle the first left, at `second`: the same target unless a case needs a live one)
## against the same second volley on a fresh capture (what the table sends next). A field that is not carried back keeps the
## table's property: the fresh second volley differs from the core's. With `lands` the first volley's delta is landed on the table
## first (the real `land_delta`), so a carried field makes the two second volleys equal. The delta rows carry exactly `DELTA_KEYS`.
func _chain(field: String, units: Array, what: String, first_r: String, core_r: String, fresh_r: String, second: GameUnit = null, lands := false) -> void:
	var foe2: GameUnit = second if second != null else units[1]
	var first := await _volley(units[0], units[1])
	var core_second := await _volley(units[0], foe2, int(first["handle"]))
	if lands:
		await CoreActivation.land_delta(_main, first["delta"], [], {})
	var fresh_second := await _volley(units[0], foe2)
	_end([first, core_second, fresh_second])
	print("LEDGER_PROBE out %s: first %s, core second %s, fresh second %s" % [field, _read(first, what), _read(core_second, what), _read(fresh_second, what)])
	assert_str(_read(first, what)).override_failure_message("%s: first volley" % field).is_equal(first_r)
	assert_str(_read(core_second, what)).override_failure_message("%s: the core remembers its own change" % field).is_equal(core_r)
	assert_str(_read(fresh_second, what)).override_failure_message("%s: the table sends its unchanged property" % field).is_equal(fresh_r)
	assert_array(first["delta"]).is_not_empty()
	for row in first["delta"]:
		var keys: Array = (row as Dictionary).keys()
		keys.sort()
		assert_array(keys).override_failure_message("the delta row's keys: %s" % [keys]).is_equal(DELTA_KEYS)


func test_out_limited_comes_back() -> void:
	var u := _pair()
	_add_weapon(u[0], "Pod", 3, ["Limited"])
	await _chain("limited_used", u, "pod", "true", "false", "false", null, true)
	assert_array(u[0].unit_properties.get("limited_used", [])).is_equal(["Pod"])


func test_out_storm_comes_back() -> void:
	var u := _pair({"faction_folder": "daemons_of_change", "rules": ["Storm of Change"]})
	await _chain("storm_used", u, "storm", "true", "false", "false", null, true)
	assert_bool(u[0].unit_properties.get("storm_used_storm_of_change", false)).is_true()


func test_out_precision_used_comes_back() -> void:
	var u := _pair({"faction_folder": "jackals", "rules": ["Precision Tag"]})
	await _chain("precision_used", u, "hit", "attack x10 @3", "attack x10 @4", "attack x10 @4", null, true)
	assert_bool(u[0].unit_properties.get("precision_tag_used", false)).is_true()


## The core spends its own copy of a once buff; the delta names the record and `land_delta` spends the table's (its record, token, log
## line and wire message), so the next capture no longer sends it. The table's own spend after a volley is gone.
func test_out_a_once_buff_comes_back() -> void:
	var u := _pair()
	_main._solo_record_spell_mod(u[0], "Fury", {"modifier": {"hit_mod": 1}, "scope": "shooting", "duration": "once"})
	_main._solo_mirror_spell_state()
	await _chain("buffs", u, "hit", "attack x10 @3", "attack x10 @4", "attack x10 @4", null, true)
	assert_array(_main._solo_spell_mods.get(u[0].get_instance_id(), [])).override_failure_message("the table's record is spent").is_empty()


## Growth gained by a kill: the core's second volley reads the marker its own first volley gained; the delta carries the count and
## `land_delta` writes it onto the unit's rule, so the next capture sends it.
func test_out_growth_comes_back() -> void:
	var u := _pair({"faction_folder": "dwarf_guilds", "rules": ["Precision Frenzy"]}, {}, 5)   # the first target dies: that is the kill
	var next := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Def2", "models": 40, "x_in": 16.0}), {})
	await _chain("growth_markers", u, "hit", "attack x10 @4", "attack x10 @3", "attack x10 @3", next, true)
	assert_int(int(u[0].unit_properties.get("growth_precision_frenzy", 0))).is_equal(1)


## Carried by NAME and landed: a spent shot feat closes its table flag.
func test_out_a_spent_shot_feat_is_carried_and_landed() -> void:
	var aof := {"game_system": "aof", "faction_folder": "ghostly_undead"}
	var u := _pair(aof.merged({"rules": ["Precision Feat"]}), aof)
	var first := await _volley(u[0], u[1])
	_end([first])
	assert_array(_row(first, u[0]).get("feats_used", [])).override_failure_message("the delta names the spent feat").is_equal(["Precision Feat"])
	CoreActivation.land_delta(_main, first["delta"], [], {})
	assert_bool(u[0].unit_properties.has(SoloController.shot_feat_flag("Precision Feat"))).is_true()


## Carried and landed: a marker pool; the core's count lands. `split`: a pool the table also writes (its own spend did not run
## here) is reported as a split; a pool only the core writes (Spotter, Tag, Piercing Tag and Vengeance) lands without one.
func _lands(units: Array, setup: Callable, who: int, pool: String, table_was: int, core_says: int, split := true) -> void:
	setup.call(units[0], units[1])
	var v := await _volley(units[0], units[1])
	_end([v])
	print("LEDGER_PROBE out %s: table %d, core %d" % [pool, table_was, core_says])
	assert_int(int(_row(v, units[who]).get("pools", {}).get(pool, -1))).override_failure_message("the delta's %s" % pool).is_equal(core_says)
	if split:
		await assert_error(func() -> void: CoreActivation.land_delta(_main, v["delta"], [], {})).is_push_error(
			"CoreActivation.land_delta: %s.%s differs (table %d, core %d)" % [units[who].get_name(), pool, table_was, core_says])
	else:
		await assert_error(func() -> void: CoreActivation.land_delta(_main, v["delta"], [], {})).is_success()
	assert_int(int(units[who].unit_properties.get(pool, 0))).override_failure_message("%s landed" % pool).is_equal(core_says)


func test_out_the_marker_pools_land() -> void:
	await _lands(_pair({}, {}, 5), func(_a: GameUnit, foe: GameUnit) -> void: foe.unit_properties["spot_markers"] = 1, 1, "spot_markers", 1, 0, false)
	await _lands(_pair({}, {}, 5), func(_a: GameUnit, foe: GameUnit) -> void: foe.unit_properties["tag_markers"] = 1, 1, "tag_markers", 1, 0, false)
	await _lands(_pair({}, {}, 5), func(_a: GameUnit, foe: GameUnit) -> void:
		foe.unit_properties["piercing_tag_markers"] = 2
		foe.unit_properties["piercing_tag_source"] = "", 1, "piercing_tag_markers", 2, 1, false)
	# A Vengeance bearer the volley destroys banks its markers on the destroyer (5 models, one marker each);
	# the core is the sole writer since the table writer left in #5223, so it lands without a split error.
	await _lands(_pair({}, {"faction_folder": "eternal_dynasty", "rules": ["Vengeance"]}, 5), func(_a: GameUnit, _f: GameUnit) -> void: pass,
		0, "vengeance_markers", 0, 5, false)
	# A pool outside CORE_POOLS still reports a split before landing its count.
	var u := _pair({}, {}, 5)
	var split_row := {"unit": u[0].unit_id, "unknown": false, "alive": 5, "shaken": false, "moved": false, "removed": [],
		"fatigued": false, "casts": 0, "stamps": {}, "pools": {"shared_pool": 2}}
	await assert_error(func() -> void: CoreActivation.land_delta(_main, [split_row], [], {})).is_push_error(
		"CoreActivation.land_delta: %s.shared_pool differs (table 0, core 2)" % u[0].get_name())
	assert_int(int(u[0].unit_properties.get("shared_pool", 0))).override_failure_message("shared_pool landed").is_equal(2)


## C-12: carried and landed: the bearer's once-per-game latch. The core's placement closed its own copy; the table's
## flag is what its next placement reads, so the delta closes it (a split is reported: the table's own placement did
## not run here). The target's pool is pre-set to what the core's placement + spend leaves, so the latch is the only
## difference this landing reports. RED: drop `piercing_tag_used` from the delta -> the flag stays open.
func test_out_the_piercing_tag_latch_lands() -> void:
	var u := _pair({"faction_folder": "alien_hives", "rules": ["Piercing Tag(1)"]})
	u[1].unit_properties["piercing_tag_markers"] = 1
	u[1].unit_properties["piercing_tag_source"] = ""
	var v := await _volley(u[0], u[1])
	_end([v])
	print("LEDGER_PROBE out piercing_tag_used: table false, core %s" % _row(v, u[0]).get("piercing_tag_used", "no row"))
	assert_bool(bool(_row(v, u[0]).get("piercing_tag_used", false))).override_failure_message("the delta carries the latch").is_true()
	await assert_error(func() -> void: CoreActivation.land_delta(_main, v["delta"], [], {})).is_push_error(
		"CoreActivation.land_delta: %s.piercing_tag_used differs (table false, core true)" % u[0].get_name())
	assert_bool(bool(u[0].unit_properties.get("piercing_tag_used", false))).override_failure_message("the latch landed").is_true()
	assert_int(int(u[1].unit_properties.get("piercing_tag_markers", 0))).override_failure_message("the pool the core left lands equal").is_equal(1)


## C-12: carried and landed: the standing pool's source. A core "Piercing Target" placement sets the core's persistent
## flag; the table keeps the NAME that placed it, so the landing writes "Piercing Target" — the next table volley reads
## a standing pool, not a spend-whole one. The placed pool and the bearer's latch land with it (their splits are
## reported too: the table's own placement did not run here). RED: drop `piercing_tag_persistent` from the delta ->
## the source stays empty and the pool would spend.
func test_out_the_piercing_target_source_lands() -> void:
	var u := _pair({"faction_folder": "alien_hives", "rules": ["Piercing Target"]})
	var v := await _volley(u[0], u[1])
	_end([v])
	print("LEDGER_PROBE out piercing_tag_persistent: table , core %s" % _row(v, u[1]).get("piercing_tag_persistent", "no row"))
	assert_bool(bool(_row(v, u[1]).get("piercing_tag_persistent", false))).override_failure_message("the delta carries the standing flag").is_true()
	assert_int(int(_row(v, u[1]).get("pools", {}).get("piercing_tag_markers", -1))).override_failure_message("the placed token").is_equal(1)
	await assert_error(func() -> void: CoreActivation.land_delta(_main, v["delta"], [], {})).is_push_error(
		"CoreActivation.land_delta: %s.piercing_tag_source differs (table , core Piercing Target)" % u[1].get_name())
	assert_str(str(u[1].unit_properties.get("piercing_tag_source", ""))).override_failure_message("the source landed").is_equal("Piercing Target")
	assert_int(int(u[1].unit_properties.get("piercing_tag_markers", 0))).override_failure_message("the pool landed").is_equal(1)
	assert_bool(bool(u[0].unit_properties.get("piercing_tag_used", false))).override_failure_message("the bearer's latch landed too").is_true()


## The table's latch stands: the core reads it, picks nothing new and reports no split (the delta of C-9 overwrote it before C-10).
func test_out_the_tables_versatile_latch_stands() -> void:
	var u := _pair({"faction_folder": "battle_brothers", "rules": ["Versatile Attack"]})
	u[0].unit_properties["versatile_pick_round"] = 1
	u[0].unit_properties["versatile_pick"] = {"hit_mod": 1, "ap": 0}
	var v := await _volley(u[0], u[1])
	_end([v])
	await assert_error(func() -> void: CoreActivation.land_delta(_main, v["delta"], [], {})).is_success()
	assert_dict(u[0].unit_properties["versatile_pick"]).is_equal({"hit_mod": 1, "ap": 0})


## C-10: the round stamps the capture sent come back equal. Before the step ledger the eight table stamps below were not on the wire:
## the core's fresh -1 was landed over the table's real stamp as soon as the unit had a delta row (here: the wounded target), one
## `push_error` each. `vs_mark_round` rides the recorder's ledger and always came back equal.
func test_the_round_stamps_come_back_equal() -> void:
	var u := _pair()
	u[1].unit_properties["vs_mark_round"] = 1
	for key in UNSENT_STAMPS:
		u[1].unit_properties[UNSENT_STAMPS[key]] = 1
	u[1].unit_properties["versatile_pick"] = {"hit_mod": 1, "ap": 0}   # the pick that goes with `versatile_pick_round`
	var v := await _volley(u[0], u[1])
	_end([v])
	assert_dict(_row(v, u[1])["stamps"]).override_failure_message("the core read the stamps").contains_key_value("reckless_ap_round", 1)
	await assert_error(func() -> void: CoreActivation.land_delta(_main, v["delta"], [], {})).is_success()
	for prop in ["vs_mark_round"] + UNSENT_STAMPS.values():
		assert_int(int(u[1].unit_properties[prop])).override_failure_message("%s survives the landing" % prop).is_equal(1)


## Wire only: ledger keys of fields a shoot volley cannot exercise, and properties that have no key at all.
func test_the_wire_keys_of_the_fields_a_volley_does_not_exercise() -> void:
	var wired := {"second_wind_used": ["second_wind_used", true], "surprise_attack_used": ["surprise_attack_used", true],
		"reinforcement_spent": ["reinforcement_used", true], SoloController.DELAYED_ACTION_STAMP: ["delayed_action_round", 3],
		"activated_via_coordinate": ["activated_via_coordinate", true], "piercing_tag_used": ["piercing_tag_used", true]}
	for prop in wired:
		var gu := GameUnit.new()
		gu.unit_properties[prop] = (wired[prop] as Array)[1]
		assert_dict(AiActRecorder._ledger_of(gu)).override_failure_message("%s -> ledger key" % prop).is_equal({wired[prop][0]: wired[prop][1]})
	var tp := GameUnit.new()
	tp.unit_properties["teleport_used_this_activation"] = true
	assert_bool(AiActRecorder._ledger_of(tp).has("teleport")).is_true()
	# The recorder's ledger (a corpus format) stays byte-identical for the step-ledger latches: they ride the door's `step_ledger`
	# instead. `piercing_tag_used` is the exception: C-12 stamps it into the ledger itself (the second_wind_used shape).
	for prop in ["versatile_pick", "versatile_pick_round", "reckless_rolled_round", "reckless_ap_round", "reckless_backfire_round",
			"retreating_strike_round", "mind_control_moved_round", "regenerative_strength_round", "piercing_spot_round"]:
		var gu := GameUnit.new()
		gu.unit_properties[prop] = {"hit_mod": 1, "ap": 0} if prop == "versatile_pick" else 1
		assert_dict(AiActRecorder._ledger_of(gu)).override_failure_message("%s has no ledger key" % prop).is_empty()
		# (the Versatile pick needs its round AND the pick: a lone half is nothing to send)
		assert_bool(CoreActivation.step_ledger_of(gu).is_empty()).override_failure_message("%s rides the step ledger" % prop) \
			.is_equal(prop in ["versatile_pick", "versatile_pick_round"])
	var vp := GameUnit.new()
	vp.unit_properties.merge({"versatile_pick_round": 2, "versatile_pick": {"hit_mod": 0, "ap": 1}})
	assert_dict(CoreActivation.step_ledger_of(vp)).is_equal({"versatile_pick_round": 2, "versatile_pick_mode": 2})


## Surprise: a Precision Spotter's placement die has no roll record, so the step API REFUSES the whole activation: the spotter's markers
## cannot come out of a core volley at all. Pinned below the epoch 96 batch (SPOTTER_ROLL_RECORD), which fixes it (the next case).
func test_a_precision_spotter_volley_is_refused_by_the_step_api() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_96_PARITY_BATCH - 1
	var u := _pair({"faction_folder": "dao_union", "rules": ["Precision Spotter"]})
	var v := await _volley(u[0], u[1])
	_end([v])
	assert_str(v["step"]).override_failure_message("answer: %s" % [v]).is_equal("refused")
	assert_str(v["reason"]).contains("without a roll record")


## EPOCH_96_PARITY_BATCH (SPOTTER_ROLL_RECORD): the placement die is a recorded roll, so the activation runs to its end: the spotter's die
## (one per model, at the rule's 4+) is the first throw asked, before the volley's. RED: pin the epoch to 95 here -> refused.
func test_from_96_a_precision_spotter_volley_runs_through_the_step_api() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_96_PARITY_BATCH
	var u := _pair({"faction_folder": "dao_union", "rules": ["Precision Spotter"]})
	var v := await _volley(u[0], u[1])
	_end([v])
	assert_str(v["step"]).override_failure_message("answer: %s" % [v]).is_equal("done")
	assert_str(str((v["asks"] as Array)[0])).override_failure_message("answer: %s" % [v]).is_equal("attack x10 @4")
	# (the sixes place ten markers; the volley spends them all, so its own die then hits on 2+)
	assert_str(str((v["asks"] as Array)[1])).override_failure_message("answer: %s" % [v]).is_equal("attack x10 @2")