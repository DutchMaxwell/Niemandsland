extends GdUnitTestSuite
## One-core P3 step 46: the Godot binding of the core's round, `NmlCore.round_end` / `round_begin`.
## Real: the NmlCore extension (the CI shards build and load it), BattleSim.capture + state_to_plain.
## Constructed: one objective at the origin owned by side 2; "a" (side 1) 1" from it, "s" (side 2, placed by Spawn this
## round) 2" from it, "b" (side 2) 20" away. The full table-vs-core comparison is step 48's gate.

const IN2M := 0.0254
const WORDS := {"labels": {1: "P1 (Alpha)", 2: "P2 (Beta)"}, "cite": "GF 3.5", "placed_by": {"s": "Spawn"}}

var _core: Object
var _h := 0


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": _unit(1, 1.0, "a"), "s": _unit(2, -2.0, "s"), "b": _unit(2, 20.0, "b")}
	(army.game_units["s"] as GameUnit).unit_properties["ambush_arrived_round"] = 2
	var state := BattleSim.capture(army, func() -> Array: return [Vector3.ZERO], func(_i: int) -> int: return 2, 2, 4)
	_h = _core.capture_plain(BattleSim.state_to_plain(state))


## One bare model at `x_in` inches on the x axis (step_activation_binding_test.gd's `_unit`, one model).
func _unit(pid: int, x_in: float, uid: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": []}
	var m := ModelInstance.new()
	m.is_alive = true
	m.unit = u
	var n: Node3D = auto_free(Node3D.new())
	add_child(n)
	n.global_position = Vector3(x_in * IN2M, 0, 0)
	m.node = n
	u.models.append(m)
	return u


func test_the_round_end_seizes_with_the_arrival_reason_and_the_round_begin_names_the_opener() -> void:
	var r: Dictionary = _core.round_end(_h, WORDS)
	assert_array(r["owners"]).is_equal([1])
	assert_str(str(r["lines"][0]["text"])).is_equal(
		"Objective 1 seized by P1 (Alpha) — s was placed by Spawn this round and cannot seize or contest (GF 3.5)")
	var b: Dictionary = _core.round_begin(int(r["handle"]), 2)
	assert_int(int(b["opener"])).is_equal(2)
	assert_str(str(b["lines"][0]["text"])).is_equal("Round 3 begins")
	for h in [_h, int(r["handle"]), int(b["handle"])]:
		_core.release(h)


func test_round_begin_names_only_tired_units_in_roster_order() -> void:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"z": _unit(1, 1.0, "z"), "b": _unit(2, 20.0, "b"), "a": _unit(2, -2.0, "a")}
	army.game_units["z"].is_fatigued = true
	army.game_units["a"].is_fatigued = true
	var h: int = _core.capture_plain(BattleSim.state_to_plain(BattleSim.capture(army)))
	assert_int(h).is_greater(0)
	var first: Dictionary = _core.round_begin(h, 1)
	var second: Dictionary = _core.round_begin(first["handle"], 1)
	for handle in [h, first["handle"], second["handle"], _h]:
		_core.release(handle)
	assert_array(Array(first.get("fatigue_resets", []))).is_equal(["z", "a"])
	assert_array(Array(second.get("fatigue_resets", ["missing"]))).is_empty()


func test_a_malformed_words_dictionary_and_an_unknown_handle_are_refused() -> void:
	assert_bool(_core.round_end(_h, {"labels": "P1 (Alpha)"}).has("refused")).is_true()
	assert_bool(_core.round_end(_h, {"placed_by": {"s": 3}}).has("refused")).is_true()
	assert_bool(_core.round_end(999999, WORDS).has("refused")).is_true()
	assert_bool(_core.round_begin(999999, 1).has("refused")).is_true()
	_core.set_repo_root(CoreAssets.root())
	assert_bool(bool(_core.set_game_header({"profiles": {}}))).is_true()
	assert_int(int(_core.add_header_profiles({"ok": {"unit_id": "ok", "name": "Ok", "game_system": "gf"}}))).is_equal(1)
	assert_bool(bool(_core.set_game_header({}))).is_false()
	assert_bool(bool(_core.set_game_header({"profiles": []}))).is_false()
	var bad_root: Object = ClassDB.instantiate("NmlCore")
	bad_root.set_repo_root("/nonexistent_nml_r5_probe")
	assert_bool(bool(bad_root.set_game_header({"profiles": {}}))).is_true()
	assert_int(int(bad_root.add_header_profiles({"u": {"unit_id": "u", "name": "U", "game_system": "gf"}}))).is_equal(-1)
	assert_str(str(bad_root.last_error())).contains("rules files unreadable")
	_core.release(_h)


func test_round_begin_expires_round_spell_records_and_keeps_once_and_game() -> void:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var ua := _unit(1, 1.0, "a")
	ua.unit_properties["spell_records"] = [
		{"spell": "Once Buff", "grants_rule": "Shred", "duration": "once"},
		{"spell": "Round Buff", "def_mod": 1, "grants_rule": "Poison", "scope": "melee", "duration": "round"},
		{"spell": "Precision Target", "hit_mod": 1, "beneficiary": "attackers", "duration": "game"},
	]
	army.game_units = {"a": ua, "b": _unit(2, 20.0, "b")}
	var state := BattleSim.capture(army, func() -> Array: return [Vector3.ZERO], func(_i: int) -> int: return 0, 2, 4)
	var plain := BattleSim.state_to_plain(state)
	AiActRecorder._stamp_gate_reads(state, plain)
	var h: int = _core.capture_plain(plain)
	var r: Dictionary = _core.round_end(h, WORDS)
	var b: Dictionary = _core.round_begin(int(r["handle"]), 1)
	assert_bool(b.has("expired_buffs")).override_failure_message("round_begin must return expired_buffs: %s" % str(b)).is_true()
	assert_dict(b.get("expired_buffs", {})).is_equal({"a": [{"index": 1, "spell": "Round Buff", "scope": "melee"}]})
	var b2: Dictionary = _core.round_begin(int(b["handle"]), 2)
	assert_dict(b2.get("expired_buffs", {})).override_failure_message("expired round buff must be gone from next round handle").is_empty()
	for handle in [_h, h, int(r["handle"]), int(b["handle"]), int(b2["handle"])]:
		_core.release(handle)


func test_round_begin_waits_for_reserves_without_delaying_spell_expiry(
		held: bool, test_parameters := [[true], [false]]) -> void:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var a := _unit(1, 1.0, "a")
	var b := _unit(2, 22.0, "b")
	a.unit_properties["spell_records"] = [{"spell": "Ward", "def_mod": 1, "duration": "round"}]
	b.unit_properties["ambush_reserve"] = held
	army.game_units = {"a": a, "b": b}
	var state := BattleSim.capture(army, Callable(), Callable(), 2, 4)
	var plain := BattleSim.state_to_plain(state)
	AiActRecorder._stamp_gate_reads(state, plain)
	var h: int = _core.capture_plain(plain)
	var end: Dictionary = _core.round_end(h, WORDS)
	var begin: Dictionary = _core.round_begin(end.handle, 1)
	assert_int(begin.opener).is_equal(0 if held else 1)
	assert_int(begin.lines.size()).is_equal(0 if held else 1)
	assert_str(begin.expired_buffs.a[0].spell).is_equal("Ward")
	for handle in [_h, h, end.handle, begin.handle]:
		_core.release(handle)
