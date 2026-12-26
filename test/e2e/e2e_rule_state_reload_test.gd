extends GdUnitTestSuite
## E2E — NML-949/950: rule state that outlives the objects that compute it, proven on the REAL
## scenes/main.tscn. Five once-per-game / per-round values live only in RAM today — a save/load
## (or, for the AI-slot-gated pair, an MP rejoin) hands them back at their class defaults. THE
## CORE PROOF the maintainer asked for by name is B4: a round-duration spell buff granted, then
## reloaded, then round-ended — the mechanical record and the visible token must BOTH die with
## the round, and today neither does (for opposite reasons).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


## A real reload. The units go out through GameUnit.to_dict, through JSON (a save is a JSON file,
## and JSON has no integer dictionary keys) and back in through GameUnit.from_dict; the match state
## goes through save_manager's own serializer/deserializer; then the real post-load hooks run.
##
## The one thing a test cannot do cheaply is build a SECOND Main, so the wipe below models one: after
## the wire image is taken, every piece of rule bookkeeping that lives on this node is put back to the
## value a freshly constructed Main would have. Without that the test proves nothing at all — the same
## Main instance simply keeps its variables across the "reload" and every assertion passes for free.
## The defaults here are quoted from their declarations in scripts/main.gd, so if one of them ever
## changes, this helper is wrong in an obvious way rather than a silent one.
func _wipe_to_fresh_process() -> void:
	_main._solo_ai_took_last_activation = true   # main.gd:297 — round 1 opens with the human
	_main._solo_pending_replies = 0              # main.gd:293
	_main._solo_replied_ids.clear()              # main.gd:294
	_main._solo_rapid_round_one_done = false     # main.gd:1067
	_main._solo_spell_mods.clear()               # main.gd:321
	_main._solo_spell_tokens_active.clear()      # main.gd:320


func _reload(units: Array) -> Array:
	var sm = _main.save_manager
	var wire_state: Dictionary = JSON.parse_string(JSON.stringify(sm._serialize_game_state()))
	var wire_units: Array = []
	for u in units:
		wire_units.append(JSON.parse_string(JSON.stringify((u as GameUnit).to_dict())))
	_wipe_to_fresh_process()
	var out: Array = []
	for w in wire_units:
		var nu := GameUnit.from_dict(w)
		_main.opr_army_manager.game_units[nu.unit_id] = nu
		out.append(nu)
	sm._deserialize_game_state(wire_state)
	sm._restore_hero_attachments_after_load()
	_main._on_load_completed(0)
	return out


func _check_joined_stamps(pair: Array, advance: int, rush: int, reach: int) -> void:
	for member: GameUnit in pair:
		var props := member.unit_properties
		assert_bool(props.has("spell_move_mod")).is_equal(advance != 0 or rush != 0)
		assert_bool(props.has("spell_range_mod")).is_equal(reach != 0)
		var bands := MovementRangeController.move_bands_for_props(props)
		assert_int(bands.advance).is_equal(6 + advance)
		assert_int(bands.rush).is_equal(12 + rush)
		assert_int(CoreActivation.boardless_range_bonus_in(member)).is_equal(reach)
		assert_int(CoreActivation.range_bonus_in(SoloHarness.controller(_main), member)).is_equal(reach)


func test_joined_spell_stamps_follow_both_members_across_reload_and_peer_replacement() -> void:
	SoloHarness.start(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	var host := E2EBoot.make_unit(_main, 1, "Host", [Vector3.ZERO])
	var hero := E2EBoot.make_unit(_main, 1, "Hero", [Vector3.RIGHT])
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	for unit in [host, hero]:
		unit.unit_properties["game_system"] = "gf"
		_main.opr_army_manager.game_units[unit.unit_id] = unit
	SoloHarness.record_spell_mod(_main, host, "Shock Speed", {"modifier": {"advance_in": 2, "rush_in": 4}})
	SoloHarness.record_spell_mod(_main, host, "Battle Rune", {"modifier": {"range_in": 6}})
	_check_joined_stamps([host, hero], 2, 4, 6)
	var slow := {"spell": "Slow", "advance_in": -2, "rush_in": -3, "range_in": -2}
	_main.network_manager.remote_spell_mods_updated.emit(hero, [slow])
	_check_joined_stamps([host, hero], 0, 1, 4)
	var back := _reload([host, hero])
	_check_joined_stamps(back, 0, 1, 4)
	_main.network_manager.remote_spell_mods_updated.emit(back[1], [])
	_check_joined_stamps(back, 2, 4, 6)
	_main.network_manager.remote_spell_mods_updated.emit(back[1], [
		{"spell": "Cancel", "advance_in": -2, "rush_in": -4, "range_in": -6},
		{"spell": "Melee", "advance_in": 9, "range_in": 9, "scope": "melee"}])
	_check_joined_stamps(back, 0, 0, 0)


## The arrival loop reads a paced AI list. After a load it must point at the new units, even
## when the controller did not exist before the load, and never keep the previous table's list.
func test_loaded_ai_reserves_follow_the_saved_side_and_the_new_units() -> void:
	_main.solo_ai_slots = {1: true}
	var scout := E2EBoot.make_unit(_main, 1, "Scout", [Vector3.ZERO])
	var relief := E2EBoot.make_unit(_main, 1, "Relief", [Vector3.ZERO])
	var human := E2EBoot.make_unit(_main, 2, "Human", [Vector3.ZERO])
	var fielded := E2EBoot.make_unit(_main, 1, "Fielded", [Vector3.ZERO])
	for unit in [scout, relief, human]:
		unit.unit_properties["ambush_reserve"] = true
	relief.unit_properties["mission_reserve"] = true
	_main.opr_army_manager.rule_state["pending_replies"] = 1
	# In the file the mission reserve comes first. Deployment queued Ambush before the leftovers.
	var back := _reload([relief, scout, human, fielded])
	var controller := SoloHarness.controller(_main)
	assert_int(_main.opr_army_manager.rule_state.get("pending_replies", 0)).is_equal(1)
	assert_array(controller.ambush_reserve).is_equal([back[1], back[0]])
	assert_array(controller.human_reserve_units()).is_equal([back[2]])
	assert_int(controller.ambush_reserve_ready(2)).is_equal(1)
	back[0].unit_properties["mission_arrival_round"] = 2
	assert_int(controller.ambush_reserve_ready(2)).is_equal(2)

	back[1].unit_properties["ambush_reserve"] = false
	var again := _reload(back)
	assert_array(SoloHarness.controller(_main).ambush_reserve).is_equal([again[0]])
	again[0].unit_properties["ambush_reserve"] = false
	_reload(again)
	assert_array(SoloHarness.controller(_main).ambush_reserve).is_empty()


# === B1 — the round opener [state 3] ============================================================

func test_the_round_opener_survives_a_reload(timeout := 120000) -> void:
	_main._solo_ai_took_last_activation = false   # the human took the last activation
	_reload([])
	assert_bool(_main._solo_ai_took_last_activation) \
		.override_failure_message("who opens the next round is an official rule (the side that did NOT take the last activation). A reload drops it to the class default true and hands the opening to the wrong side — save just before the round ends and you pick your opener.") \
		.is_false()


func _activate(unit: GameUnit) -> void:
	await _main._on_solo_human_activated(unit)


# === B2 — the alternation debt [state 5] ========================================================
#
# Course correction (peer review, NML-949): driving the full `_on_solo_human_activated` ->
# `_solo_pump` -> reload -> fresh-controller chain risks a hang/side-effect cascade for no extra
# proof. The defect is provable directly and unambiguously: `_solo_replied_ids` is written keyed
# by `gu.get_instance_id()` (main.gd:1329) — an id `GameUnit.from_dict()` can never reproduce, so
# a reload can never find the mark again by anything that only knows the unit_id (the one thing
# that DOES survive a reload). Proving the key is wrong is proving the persistence is impossible.
func test_the_alternation_debt_survives_a_reload(timeout := 120000) -> void:
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)   # no dialogs, no per-unit frame yield in a headless run

	var u1 := E2EBoot.make_unit(_main, 1, "Wachtturm", [Vector3(-0.2, 0, 0.2)])
	var u2 := E2EBoot.make_unit(_main, 1, "Reserve", [Vector3(-0.2, 0, 0.3)])
	_main.opr_army_manager.game_units[u1.unit_id] = u1
	_main.opr_army_manager.game_units[u2.unit_id] = u2

	# Drive the REAL production write (main.gd:1326-1329) rather than poking the dict directly.
	u1.activate(_main.opr_army_manager.current_round)
	await _activate(u1)

	assert_bool(_main._solo_replied_ids.has(u1.unit_id)) \
		.override_failure_message("the AI's owed-reply bookkeeping is keyed by instance id, which means nothing after a reload — the same unit can earn a second answer, or lose the one it earned.") \
		.is_true()
	await E2EBoot.settle(get_tree())


## The second half of the alternation debt: the COUNT of answers the AI still owes. A reload that
## drops it to zero lets the human play out the rest of the round with no reply at all (it heals at
## the round boundary, which is why this is the mildest of the five — but it is still a rule).
func test_the_owed_reply_count_survives_a_reload(timeout := 120000) -> void:
	var u1 := E2EBoot.make_unit(_main, 1, "Wachtturm", [Vector3(-0.2, 0, 0.2)])
	_main.opr_army_manager.game_units[u1.unit_id] = u1
	_main._solo_pending_replies = 2
	_main._solo_replied_ids[u1.unit_id] = true

	var back: Array = _reload([u1])

	assert_int(_main._solo_pending_replies) \
		.override_failure_message("the alternation debt is zeroed by a reload — the human activates the rest of this round with no answer from the AI.") \
		.is_equal(2)
	assert_bool(_main._solo_replied_ids.has((back[0] as GameUnit).unit_id)) \
		.override_failure_message("the per-unit 'already answered this round' mark did not survive the reload, so the AI owes this unit a second answer it has already given.") \
		.is_true()


# === B3 — round-1 Rapid Ambush beat [precautionary] =============================================

func test_rapid_ambush_round_one_stays_done_after_a_reload(timeout := 120000) -> void:
	_main._solo_rapid_round_one_done = true
	_reload([])
	assert_bool(_main._solo_rapid_round_one_done) \
		.override_failure_message("the round-1 Rapid Ambush beat is once per game; today only a foreign game_phase gate hides the reset (NML-950).") \
		.is_true()


# === B4 — a round-duration spell token still expires after a reload [state 1] ** CORE PROOF ** =
#
# Course correction (peer review, NML-949): built on the REAL production entry point
# `_main._solo_place_spell_tokens(spell_name, targets, effect)` (main.gd:3234) instead of hand-
# assembling the token-library-define + apply_library_token + _solo_record_spell_mod sequence —
# see test/e2e/e2e_cast_split_ux_test.gd:41-62, the closest sibling, for the same call shape.
func test_a_spell_token_still_expires_after_a_reload(timeout := 120000) -> void:
	var tgt := E2EBoot.make_unit(_main, 1, "Blessed", [Vector3.ZERO])
	_main.opr_army_manager.game_units[tgt.unit_id] = tgt

	_main._solo_place_spell_tokens("Round Buff", [tgt],
		{"grants_rule": "Poison", "once": false, "duration": "round", "modifier": {"def_mod": 1}})

	# Sanity BEFORE the reload, via the battle log (easier red to read than a bare dictionary diff).
	var pre := _log_text()
	assert_str(pre) \
		.override_failure_message("fixture: the round-duration token was never placed:\n%s" % pre) \
		.contains("\"Round Buff\" token placed on Blessed (expires at the end of the round)")
	assert_bool((tgt.unit_properties.get("special_rules", []) as Array).has("Poison (spell)")) \
		.override_failure_message("fixture: the grant never landed on the unit before the reload") \
		.is_true()
	assert_bool((tgt.models[0] as ModelInstance).markers.has("Round Buff")) \
		.override_failure_message("fixture: the token marker never landed on model 0 before the reload") \
		.is_true()

	var back: Array = _reload([tgt])
	var t2 := back[0] as GameUnit

	# Round end.
	_main._solo_expire_spell_tokens()

	assert_bool((t2.unit_properties.get("special_rules", []) as Array).has("Poison (spell)")) \
		.override_failure_message("a round-duration spell must end with the round. After a reload the expiry loop has an empty work set, so the grant is never revoked.") \
		.is_false()
	assert_bool((t2.models[0] as ModelInstance).markers.has("Round Buff")) \
		.override_failure_message("the spell token survives the save (it lives on the model) but the bookkeeping that removes it does not — after a reload the token sits on the table forever, decoration for an effect that no longer exists.") \
		.is_false()


# === B5 — an apply-once spell is not silently scrubbed by a save [state 1, second half] ========

func test_an_apply_once_spell_is_not_silently_scrubbed_by_a_save(timeout := 120000) -> void:
	var tgt := E2EBoot.make_unit(_main, 1, "Blessed", [Vector3.ZERO])
	_main.opr_army_manager.game_units[tgt.unit_id] = tgt

	_main._solo_place_spell_tokens("Once Buff", [tgt],
		{"grants_rule": "Shred", "once": true, "duration": "once", "modifier": {"advance_in": 2, "rush_in": 4}})

	var pre := _log_text()
	assert_str(pre) \
		.override_failure_message("fixture: the apply-once token was never placed:\n%s" % pre) \
		.contains("\"Once Buff\" token placed on Blessed (persists until it applies)")
	assert_bool((tgt.unit_properties.get("special_rules", []) as Array).has("Shred (spell)")) \
		.override_failure_message("fixture: the grant never landed on the unit before the reload") \
		.is_true()
	assert_bool(tgt.unit_properties.has("spell_move_mod")) \
		.override_failure_message("fixture: the speed stamp never landed on the unit before the reload") \
		.is_true()

	var back: Array = _reload([tgt])
	var t2 := back[0] as GameUnit
	_expire_round()   # a round boundary must NOT consume an apply-once spell

	assert_bool((t2.unit_properties.get("special_rules", []) as Array).has("Shred (spell)")) \
		.override_failure_message("an apply-once spell persists until it applies (maintainer rules check 31.07.). The save path scrubbed it instead — the player's buff vanished in silence.") \
		.is_true()
	assert_bool(t2.unit_properties.has("spell_move_mod")) \
		.override_failure_message("an apply-once spell persists until it applies (maintainer rules check 31.07.). The save path scrubbed it instead — the player's buff vanished in silence.") \
		.is_true()


func _expire_round() -> void:
	_main._solo_expire_spell_tokens()


func _durations(unit: GameUnit) -> Array:
	var records := SoloHarness.spell_mods_of(_main, unit)
	return records.map(func(r: Dictionary): return [r.spell, r.duration, unit.models[0].markers.has(r.spell)])


func test_map_duration_lands_with_the_token_and_survives_reload_until_use() -> void:
	var u := E2EBoot.make_unit(_main, 1, "Runner", [Vector3.ZERO])
	_main.opr_army_manager.game_units[u.unit_id] = u
	_main.opr_army_manager.merge_player_spells({1: [
		{"name": "Shock Speed", "effect": "Synthetic UNTIL THE END OF the round."},
		{"name": "Ward", "effect": "Synthetic NeXt TiMe effect."}]})
	var speed := {"modifier": {"advance_in": 2, "rush_in": 4}, "once": true, "duration": "once"}
	var ward := {"modifier": {"def_mod": 1}, "once": false, "duration": "round"}
	var cx := {"landed": {}, "casts": [
		{"name": "Shock Speed", "caster": u, "targets": [u], "spell": {"effect": speed}},
		{"name": "Ward", "caster": u, "targets": [u], "spell": {"effect": ward}}]}
	CoreActivation.land_cast_effect(_main, cx, 0)
	CoreActivation.land_cast_effect(_main, cx, 1)
	var expected := [["Shock Speed", "once", true], ["Ward", "round", true]]
	assert_array(_durations(u)).is_equal(expected)
	var back := _reload([u])[0] as GameUnit
	assert_array(_durations(back)).is_equal(expected)
	_expire_round()
	assert_array(_durations(back)).is_equal([expected[0]])
	assert_bool(back.models[0].markers.has("Ward")).is_false()
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	back.unit_properties["moved_round"] = 2
	await _activate(back)
	assert_array(_durations(back)).is_empty()
	assert_bool(back.models[0].markers.has("Shock Speed")).is_false()


## A record picked for ONE model (Casting Buff) keeps that owner on the other table and after a reload: the host and its
## joined Hero both cast, and the +1 counts for the picked one alone, first the host, then the Hero.
func test_a_model_record_keeps_its_model_on_the_other_table_and_after_a_reload(timeout := 120000) -> void:
	var pair := [E2EBoot.make_unit(_main, 1, "Elder", [Vector3.ZERO]), E2EBoot.make_unit(_main, 1, "Shaman", [Vector3.RIGHT])]
	(pair[0] as GameUnit).unit_properties["attached_heroes"] = [pair[1]]
	(pair[1] as GameUnit).unit_properties["attached_to"] = pair[0]
	for unit: GameUnit in pair:
		unit.unit_properties["special_rules"] = ["Caster(1)"]
		_main.opr_army_manager.game_units[unit.unit_id] = unit
	var nets := func(units: Array) -> Array:
		return units.map(func(u: GameUnit) -> int: return int(SoloController.caster_casting_net(u)["net"]))
	for picked in 2:
		var want := [1, 0] if picked == 0 else [0, 1]
		SoloHarness.record_spell_mod(_main, pair[picked], "Casting Buff",
			{"modifier": {"casting_mod": 1}, "duration": "once", "model": true})
		SoloHarness.receive_spell_records(_main, pair[picked], SoloHarness.spell_mods_of(_main, pair[picked]))
		assert_array(nets.call(pair)).override_failure_message("received, picked %d" % picked).is_equal(want)
		pair = _reload(pair)
		assert_array(nets.call(pair)).override_failure_message("reloaded, picked %d" % picked).is_equal(want)
		SoloHarness.receive_spell_records(_main, pair[picked], [])


# === B6 — a record that arrived over the WIRE persists too [state 1, third half] ================
#
# The merge with main brings a FOURTH writer of `_solo_spell_mods` that neither branch had on its
# own: `_on_remote_spell_mods_updated` (main.gd:4802), the NML-929 receiver. It was written before
# the durable mirror existed, so it fills the in-memory store and stops there. On the peer that
# ADOPTED the records, a save therefore carries the granted rule but not the bookkeeping that takes
# it off again — B4's defect exactly, reached through multiplayer instead of through a local cast.
func test_a_wire_adopted_spell_record_still_expires_after_a_reload(timeout := 120000) -> void:
	var tgt := E2EBoot.make_unit(_main, 1, "Blessed", [Vector3.ZERO])
	_main.opr_army_manager.game_units[tgt.unit_id] = tgt

	# The REAL receive path, in the wire shape the sender produces (_broadcast_spell_mods strips
	# `granted_to` — it holds instance ids, which mean nothing on the receiving machine).
	_main._on_remote_spell_mods_updated(tgt, [{
		"spell": "Wire Buff", "grants_rule": "Poison", "duration": "round", "def_mod": 1}])

	assert_bool((tgt.unit_properties.get("special_rules", []) as Array).has("Poison (spell)")) \
		.override_failure_message("fixture: the adopted wire record never granted its rule, so this test would pass for the wrong reason") \
		.is_true()

	var back: Array = _reload([tgt])
	_main._solo_expire_spell_tokens()   # round end

	assert_bool(((back[0] as GameUnit).unit_properties.get("special_rules", []) as Array).has("Poison (spell)")) \
		.override_failure_message("a record that arrived over the wire is kept in RAM only: the peer that adopted it saves the granted rule but not the bookkeeping that removes it, so after a reload the buff never ends.") \
		.is_false()


func test_joined_grant_rebuilds_local_recipients_and_expires_only_the_addition() -> void:
	var host := E2EBoot.make_unit(_main, 1, "Host", [Vector3.ZERO])
	var hero := E2EBoot.make_unit(_main, 1, "Hero", [Vector3.RIGHT])
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var printed := [{"name": "Fear(2)"}]
	host.unit_properties["special_rules"] = printed.duplicate(true)
	hero.unit_properties["special_rules"] = ["Fearless"]
	for unit in [host, hero]:
		_main.opr_army_manager.game_units[unit.unit_id] = unit
	SoloHarness.record_spell_mod(_main, host, "Dread", {"grants_rule": "Fear(1)"})
	var wire := SoloHarness.spell_mods_of(_main, host)
	assert_array(wire[0].granted_to).is_equal([hero.get_instance_id()])
	assert_array(host.get_special_rules()).is_equal(printed)
	assert_array(hero.get_special_rules()).is_equal(["Fearless", "Fear(1) (spell)"])
	wire[0].erase("granted_to")
	var back := _reload([host, hero])
	var owner := back[0] as GameUnit
	var joined := back[1] as GameUnit
	assert_array(SoloHarness.spell_mods_of(_main, owner)[0].granted_to).is_equal([joined.get_instance_id()])
	_main.network_manager.remote_spell_mods_updated.emit(owner, wire)
	assert_array(SoloHarness.spell_mods_of(_main, owner)[0].granted_to).is_equal([joined.get_instance_id()])
	assert_array(joined.get_special_rules()).is_equal(["Fearless", "Fear(1) (spell)"])
	SoloHarness.expire_spell_tokens(_main)
	assert_array(owner.get_special_rules()).is_equal(printed)
	assert_array(joined.get_special_rules()).is_equal(["Fearless"])


func test_target_aware_records_never_stamp_joined_members() -> void:
	var host := E2EBoot.make_unit(_main, 1, "Host", [Vector3.ZERO])
	var hero := E2EBoot.make_unit(_main, 1, "Hero", [Vector3.RIGHT])
	host.unit_properties["attached_heroes"] = [hero]
	SoloHarness.record_spell_mod(_main, host, "Head Bang", {"grants_rule": "Rending", "beneficiary": "attackers"})
	SoloHarness.record_spell_mod(_main, host, "Mark", {"grants_rule": "Bane", "no_live_grant": true})
	var records := SoloHarness.spell_mods_of(_main, host)
	assert_array(records).has_size(2)
	for record in records:
		assert_bool(record.has("granted_to")).is_false()
	assert_array(host.get_special_rules()).is_empty()
	assert_array(hero.get_special_rules()).is_empty()


func test_mechanical_spell_fields_and_token_only_placement() -> void:
	var blank := {"spell": "Ward", "hit_mod": 0, "def_mod": 0, "casting_mod": 0, "morale_mod": 0,
			"range_in": 0, "advance_in": 0, "rush_in": 0, "grants_rule": "", "scope": "",
			"beneficiary": "", "duration": "round"}
	for field in ["hit_mod", "def_mod", "casting_mod", "morale_mod", "range_in", "advance_in", "rush_in"]:
		var expected := blank.duplicate()
		expected[field] = -2
		var record := SoloHarness.spell_record(_main, "Ward", {"modifier": {field: -2}, "used": true})
		assert_array(record.keys()).is_equal(expected.keys())
		assert_dict(record).is_equal(expected)
	var grant := {"grants_rule": "Regeneration(5+)", "duration": "once", "scope": "melee",
			"beneficiary": "attackers", "used": false, "no_live_grant": true}
	var granted := blank.duplicate()
	granted.merge(grant, true)
	var actual := SoloHarness.spell_record(_main, "Ward", grant)
	assert_array(actual.keys()).is_equal(granted.keys())
	assert_dict(actual).is_equal(granted)
	var u := E2EBoot.make_unit(_main, 1, "Runner", [Vector3.ZERO])
	_main.opr_army_manager.game_units[u.unit_id] = u
	SoloHarness.place_spell_tokens(_main, "Marker", [u], {"modifier": {"range_in": 0}, "no_live_grant": true})
	assert_bool(u.models[0].markers.has("Marker")).is_true()
	assert_array(SoloHarness.spell_mods_of(_main, u)).is_empty()
	SoloHarness.place_spell_tokens(_main, "Reach", [u], {"modifier": {"range_in": 6}})
	var reach := blank.duplicate()
	reach.merge({"spell": "Reach", "range_in": 6}, true)
	assert_array(SoloHarness.spell_mods_of(_main, u)).is_equal([reach])
	var restored: Dictionary = JSON.parse_string(JSON.stringify(reach))
	restored["granted_to"] = [] # the reload path rebuilds recipient metadata
	assert_array(SoloHarness.spell_mods_of(_main, _reload([u])[0])).is_equal([restored])


## EPOCH_95_PARITY_BATCH (GF 3.6 "Rules priority & stacking effects": the same spell does not stack). A save turns the
## record's whole numbers into JSON floats (1 -> 1.0); the identical recast after the reload must still refresh the
## loaded record: one record, one "does not stack" line, no second token line. A different value still stacks.
## Below 95 the old stacking replays. `epoch` 148 = the current stamp.
func test_an_identical_recast_after_a_reload_refreshes_instead_of_stacking(epoch: int,
		test_parameters := [[94], [95], [148]]) -> void:
	var epoch_before: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var tgt := E2EBoot.make_unit(_main, 1, "Marked", [Vector3.ZERO])
	_main.opr_army_manager.game_units[tgt.unit_id] = tgt
	var effect := {"modifier": {"hit_mod": 1}, "duration": "round"}
	SoloHarness.place_spell_tokens(_main, "Mark", [tgt], effect)
	var back := _reload([tgt])[0] as GameUnit
	var lines: Array[String] = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e.text))
	_main.battle_log.entry_added.connect(tap)
	SoloHarness.place_spell_tokens(_main, "Mark", [back], effect)
	var copies := 1 if epoch >= AiActRecorder.EPOCH_95_PARITY_BATCH else 2
	var after_recast := SoloHarness.spell_mods_of(_main, back).size()
	var refreshed := lines.filter(func(s): return s.contains("does not stack")).size()
	var placed := lines.filter(func(s): return s.contains("token placed")).size()
	effect.modifier.hit_mod = 2
	SoloHarness.place_spell_tokens(_main, "Mark", [back], effect)
	var after_new_value := SoloHarness.spell_mods_of(_main, back).size()
	_main.battle_log.entry_added.disconnect(tap)
	AiActRecorder.rules_epoch = epoch_before
	assert_int(after_recast).override_failure_message("records after the recast at %d: %d" % [epoch, after_recast]).is_equal(copies)
	assert_int(refreshed).is_equal(2 - copies)
	assert_int(placed).is_equal(copies - 1)
	assert_int(after_new_value).is_equal(copies + 1)


# === every key of a spell record reaches the other table ============================================

const ParityTable := preload("res://test/parity/parity_table.gd")
## The keys a record does not send, each with its reason.
const NOT_SENT := {"granted_to": "instance ids; the receiving table rebuilds them"}


## The list `unit`'s table puts on the wire (`_broadcast_spell_mods`).
func _sent(unit: GameUnit) -> Array:
	var wire := SoloHarness.spell_mods_of(_main, unit)
	for rec in wire:
		(rec as Dictionary).erase("granted_to")
	return wire


## Corrode Weapons leaves AP(-1) on the target's own weapons. The record the caster's table sends arrives whole: the owner's
## volley pays it, and it is still whole when the owner's table sends its list back.
func test_an_ap_once_record_is_paid_on_the_owners_table(timeout := 240000) -> void:
	SoloHarness.start(_main, [1, 2], 2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	var side := {"quality": 2, "defense": 4, "tough": 1, "z_step_in": 1.5, "game_system": "gf",
		"faction_folder": "machine_cults", "rules": []}
	var att := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Gunners", "models": 1, "x_in": 0.0}),
		{"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": ["AP(1)"]})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Guard", "models": 5, "x_in": 10.0}), {})
	var effect := CoreActivation.cast_effect_of("Corrode Weapons", {"kind": "utility"}, AiActRecorder.rules_epoch)
	SoloHarness.record_spell_mod(_main, att, "Corrode Weapons", effect)
	SoloHarness.receive_spell_records(_main, att, _sent(att))   # the owner's table adopts the caster's list
	SoloHarness.receive_spell_records(_main, att, _sent(att))   # and its own list goes back to the caster
	var adopted: Dictionary = SoloHarness.spell_mods_of(_main, att)[0]
	var shot := await SoloHarness.seeded_volley(_main, att, foe, false)
	assert_int(int(adopted.get("ap_mod", 0))).override_failure_message(shot.text).is_equal(-1)
	assert_str(shot.text).override_failure_message(shot.text).contains("Guard saves on 4+")   # AP(1) corroded to AP(0)


func test_an_ap_once_record_survives_the_owners_reload(timeout := 120000) -> void:
	var unit := E2EBoot.make_unit(_main, 1, "Corroded", [Vector3.ZERO])
	_main.opr_army_manager.game_units[unit.unit_id] = unit
	SoloHarness.receive_spell_records(_main, unit, [{"spell": "Corrode Weapons", "ap_mod": -1, "scope": "shooting", "duration": "once"}])
	var back := _reload([unit])
	assert_int(int(SoloHarness.spell_mods_of(_main, back[0])[0].get("ap_mod", 0))).is_equal(-1)


## Every key a record can carry at its birth arrives at the other table, or is named in `NOT_SENT` with its reason.
func test_every_record_key_reaches_the_other_table(timeout := 120000) -> void:
	var born: Dictionary = SoloHarness.spell_record(_main, "Everything", {"modifier": {"hit_mod": 1, "def_mod": 1, "casting_mod": 1,
		"morale_mod": 1, "range_in": 1, "advance_in": 1, "rush_in": 1, "ap_mod": 1}, "grants_rule": "Regeneration",
		"scope": "melee", "beneficiary": "attackers", "duration": "once", "used": true, "no_live_grant": true, "model": true})
	born["offered"] = true   # put on the record after its birth, by the core's landing
	# The core's builder names its keys in one place: a new one belongs into `born`, or this test cannot see it.
	var source := FileAccess.get_file_as_string("res://core/nml-core-godot/src/lib.rs")
	var builder := source.substr(source.find("fn spell_record("))
	builder = builder.substr(0, builder.find("\n    }\n"))
	var named := RegEx.create_from_string("d\\.set\\(\"([a-z_]+)\"").search_all(builder)
	assert_int(named.size()).override_failure_message("the builder was not found").is_greater(12)
	for m: RegExMatch in named:
		assert_bool(born.has(m.get_string(1))).override_failure_message("`born` lacks %s" % m.get_string(1)).is_true()
	var unit := E2EBoot.make_unit(_main, 1, "Receiver", [Vector3.ZERO])
	_main.opr_army_manager.game_units[unit.unit_id] = unit
	SoloHarness.receive_spell_records(_main, unit, [born.duplicate(true)])
	var got: Dictionary = SoloHarness.spell_mods_of(_main, unit)[0]
	var lost := born.keys().filter(func(k: String) -> bool: return not NOT_SENT.has(k) and str(got.get(k)) != str(born[k]))
	assert_array(lost).override_failure_message("lost on the way: %s" % str(lost)).is_empty()
