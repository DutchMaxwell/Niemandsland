extends GdUnitTestSuite
## One-core P3 step 16: the Godot binding of the core's activation step API, `NmlCore.step_activation`.
## The table sends the ordered inputs (begin, intent, faces); the core answers need_roll / done / refused.
## Real: the NmlCore extension (the CI shards build and load it; a missing core fails
## test/core_extension_loaded_test.gd instead of skipping these cases), BattleSim.capture + state_to_plain.
## Constructed: two bare units, one weapon on "a".

const IN2M := 0.0254

var _core: Object
var _h := 0
var _plain: Dictionary


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore")
	var a := _unit(1, [Vector3.ZERO, Vector3(1.0 * IN2M, 0, 0), Vector3(2.0 * IN2M, 0, 0)], "a")
	var b := _unit(2, [Vector3(10.0 * IN2M, 0, 0), Vector3(11.0 * IN2M, 0, 0), Vector3(12.0 * IN2M, 0, 0)], "b")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": a, "b": b}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4)
	_plain = BattleSim.state_to_plain(state)
	(_plain["units"]["a"]["profile"] as Dictionary)["weapons"] = [
		{"name": "Rifle", "range": 24.0, "attacks": 6, "count": 3, "ap": 0, "rules": []}]
	_h = _core.capture_plain(_plain)


## battle_sim_capture_test.gd:10-24 (copy, don't import); the nodes sit in the tree so global_position reads.
func _unit(pid: int, positions: Array, uid: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": []}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		var n: Node3D = auto_free(Node3D.new())
		add_child(n)
		n.global_position = p
		m.node = n
		u.models.append(m)
	return u


func test_a_hold_and_shoot_activation_runs_to_done_and_reports_the_landing() -> void:
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": "b"}]
	var r: Dictionary = _core.step_activation(_h, "a", t, false)
	var rolls := 0
	while r["step"] == "need_roll" and rolls < 20:
		rolls += 1
		var faces: Array = []
		for i in int(r["faces"]):
			faces.append(6 if r["kind"] == "attack" else 1)   # every attack hits, every save fails
		t.append({"t": "faces", "faces": faces})
		r = _core.step_activation(_h, "a", t, false)
	assert_str(r["step"]).is_equal("done")
	assert_int(rolls).is_greater(0)
	# The new handle holds the state after the volley: all three models of "b" are gone.
	assert_int(int(_core.plain_of(int(r["handle"]))["units"]["b"]["alive"])).is_equal(0)
	# The landing names the unit and each model by its capture-order slot (P4.0-1), and keeps its start position
	# (x in inches 10, 11, 12 for slots 0, 1, 2; metres here).
	var landing: Dictionary = (r["landings"] as Array)[0]
	assert_str(landing["unit"]).is_equal("b")
	var xs := {}   # slot -> x
	for m in landing["models"]:
		xs[int(m["slot"])] = (m["at"] as Vector3).x
		assert_bool(m["dead"]).is_true()
	assert_array(xs.keys()).contains_exactly_in_any_order([0, 1, 2])
	for i in 3:
		assert_float(float(xs.get(i, -1.0))).is_equal_approx((10.0 + i) * IN2M, 0.0001)
	# The done answer carries the delta: only "b" changed - its three models are gone, nobody moved.
	var delta: Array = r["delta"]
	assert_int(delta.size()).is_equal(1)
	assert_str(delta[0]["unit"]).is_equal("b")
	assert_int(int(delta[0]["alive"])).is_equal(0)
	var removed: Array = (delta[0]["removed"] as Array).duplicate()
	removed.sort()
	assert_array(removed).is_equal([0, 1, 2])


func test_an_input_the_core_does_not_know_is_refused_with_its_index() -> void:
	var r: Dictionary = _core.step_activation(_h, "a", [{"t": "begin"}, {"t": "wat"}], false)
	assert_str(r["step"]).is_equal("refused")
	assert_int(int(r["index"])).is_equal(1)
	assert_str(r["reason"]).is_equal("input 1 is not understood")


## CC-4: one planned cast, with typed and plain arrays the way the planner builds them. The core resolves no cast yet (CC-3), so
## the answer is ITS refusal at the cast's index: "input 2 is not understood" would mean the binding dropped the input.
func _cast(extra: Dictionary = {}) -> Dictionary:
	var targets: Array[String] = ["b"]
	var cast := {"t": "cast", "seq": 0, "caster": "a", "spell": "Bolt", "targets": targets, "base": 4, "threshold": 1,
		"boost": 1, "boost_sources": [["a", 1]], "interference": 1, "interference_sources": [["b", 1]], "conduit": "",
		"conduit_shaken": PackedStringArray(), "pools": [[1, [["b", 2]]]], "once": false, "open": false}
	cast.merge(extra, true)
	return cast


func test_a_cast_input_is_understood_and_refused_by_the_core_until_it_resolves_casts() -> void:
	var start: Array = [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": "b"}]
	var r: Dictionary = _core.step_activation(_h, "a", start + [_cast()], false)
	assert_str(r["step"]).is_equal("refused")
	assert_int(int(r["index"])).is_equal(2)
	# The fixture caster holds no spell "Bolt", so the core's own cast check (CC-5a) answers first: its "cast 0: ..." sentence.
	assert_str(r["reason"]).starts_with("cast 0: ")
	# A minimal cast (only the required fields) is understood too.
	var minimal := {"t": "cast", "seq": 0, "caster": "a", "spell": "Bolt", "targets": ["b"], "base": 4, "threshold": 1}
	r = _core.step_activation(_h, "a", start + [minimal], false)
	assert_str(r["reason"]).starts_with("cast 0: ")
	# The core's own order rule still reads first.
	r = _core.step_activation(_h, "a", [{"t": "begin"}, _cast()], false)
	assert_str(r["reason"]).is_equal("a cast before the action was declared")


func test_a_malformed_cast_is_refused_not_dropped() -> void:
	var start: Array = [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": "b"}]
	for bad in [{"targets": "b"}, {"targets": [1]}, {"boost_sources": [["a"]]}, {"boost_sources": "a"}, {"pools": [[1]]},
			{"pools": [[1, [["b"]]]]}, {"conduit": 3}, {"caster": 7}]:
		var r: Dictionary = _core.step_activation(_h, "a", start + [_cast(bad)], false)
		assert_str(str(r.get("reason", ""))).override_failure_message("cast %s" % [bad]).is_equal("input 2 is not understood")
	for gone in ["seq", "caster", "spell", "targets", "base", "threshold"]:
		var c := _cast()
		c.erase(gone)
		var r: Dictionary = _core.step_activation(_h, "a", start + [c], false)
		assert_str(str(r.get("reason", ""))).override_failure_message("cast without %s" % gone).is_equal("input 2 is not understood")


func test_an_unknown_handle_is_refused() -> void:
	var r: Dictionary = _core.step_activation(9999, "a", [{"t": "begin"}], false)
	assert_str(r["step"]).is_equal("refused")
	assert_str(r["reason"]).is_equal("unknown handle")


## Rolls a started activation to its end: `faces_for(roll_no, step)` answers every need_roll (roll_no counts from 0).
func _drive(t: Array, faces_for: Callable) -> Dictionary:
	var r: Dictionary = _core.step_activation(_h, "a", t, false)
	var n := 0
	while r["step"] == "need_roll" and n < 20:
		t.append({"t": "faces", "faces": faces_for.call(n, r)})
		n += 1
		r = _core.step_activation(_h, "a", t, false)
	return r


func test_the_delta_reports_casualties_and_shaken_of_a_partial_volley() -> void:
	# Roll 0 = attacks (all hit), roll 1 = saves (the first two fail), roll 2 = the morale test (fails).
	var faces_for := func(n: int, r: Dictionary) -> Array:
		var f: Array = []
		for i in int(r["faces"]):
			f.append(6 if n == 0 else (1 if n == 2 or i < 2 else 6))
		return f
	var r := _drive([{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": "b"}], faces_for)
	assert_str(r["step"]).is_equal("done")
	var delta: Array = r["delta"]
	assert_int(delta.size()).is_equal(1)
	assert_str(delta[0]["unit"]).is_equal("b")
	assert_int(int(delta[0]["alive"])).is_equal(1)
	assert_int((delta[0]["removed"] as Array).size()).is_equal(2)
	assert_bool(delta[0]["shaken"]).is_true()
	assert_bool(delta[0]["moved"]).is_false()
	assert_bool(delta[0]["unknown"]).is_false()


func test_the_delta_marks_a_unit_that_moved() -> void:
	var to := [Vector3(3.0 * IN2M, 0, 0), Vector3(4.0 * IN2M, 0, 0), Vector3(5.0 * IN2M, 0, 0)]
	var r := _drive([{"t": "begin"}, {"t": "intent", "kind": 1, "shoot": ""}, {"t": "placed", "positions": to}], func(_n: int, _r: Dictionary) -> Array: return [])
	assert_str(r["step"]).is_equal("done")
	var delta: Array = r["delta"]
	assert_int(delta.size()).is_equal(1)
	assert_str(delta[0]["unit"]).is_equal("a")
	assert_bool(delta[0]["moved"]).is_true()
	assert_bool(delta[0]["unknown"]).is_false()
	assert_int(int(delta[0]["alive"])).is_equal(3)
	assert_array(delta[0]["removed"]).is_empty()


func test_the_move_allowance_of_a_unit_is_its_own_band_and_names_no_rule_for_a_plain_one() -> void:
	# A band that is not the default 6/12 (a constant answer or an Advance/Rush swap shows).
	var p := _plain.duplicate(true)
	(p["units"]["a"]["bands"] as Dictionary)["advance"] = 5.0
	(p["units"]["a"]["bands"] as Dictionary)["rush"] = 11.0
	var a: Dictionary = _core.move_allowance(_core.capture_plain(p), "a")
	assert_float(a["advance"]).is_equal(5.0)
	assert_float(a["rush"]).is_equal(11.0)
	assert_float(a["charge"]).is_equal(11.0)
	assert_array(a["widened_by"]).is_empty()
	# And the default unit: 6 / 12.
	var d: Dictionary = _core.move_allowance(_h, "a")
	assert_float(d["advance"]).is_equal(6.0)
	assert_float(d["rush"]).is_equal(12.0)


func test_the_move_allowance_of_an_unknown_unit_or_handle_is_empty_with_a_reason() -> void:
	assert_dict(_core.move_allowance(_h, "zzz")).is_empty()
	assert_str(_core.last_error()).is_equal("unknown unit")
	assert_dict(_core.move_allowance(9999, "a")).is_empty()
	assert_str(_core.last_error()).is_equal("unknown handle")


## ---- the header's rules epoch reaches `resolve` and `step_activation` ----
## `seams_now()` carried no epoch, so every epoch-gated rule was OFF inside both calls (plan_inner read the header's).
## Probe rule: Speed Feat (epoch 7) - in the endgame its bearer's once-per-game bonus is +2" Advance. Here "a" (orc_marauders,
## round 4 of 4) has a 6" Advance band, so 8" with the epoch and 6" without it.

## A fresh core with a game header stamped `epoch`, and a handle on "a" (a Speed Feat bearer, 3 models) and "b" (30" away).
func _headed_handle(core: Object, epoch: int, rules := ["Speed Feat"]) -> int:
	var a := _unit(1, [Vector3.ZERO, Vector3(1.0 * IN2M, 0, 0), Vector3(2.0 * IN2M, 0, 0)], "a")
	var b := _unit(2, [Vector3(30.0 * IN2M, 0, 0), Vector3(31.0 * IN2M, 0, 0), Vector3(32.0 * IN2M, 0, 0)], "b")
	for u in [a, b]:   # the header's rules registry needs a system (e2e_core_ledger_seam_test.gd `_unit`)
		(u as GameUnit).unit_properties["game_system"] = "gf"
		(u as GameUnit).unit_properties["faction_folder"] = "orc_marauders"
	a.unit_properties["special_rules"] = rules
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": a, "b": b}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 4, 4)
	var head: Dictionary = AiActRecorder._header_line(state, Callable())
	(head["knobs"] as Dictionary)["rules_epoch"] = epoch
	assert_bool(core.set_game_header(head)).override_failure_message("set_game_header: " + str(core.last_error())).is_true()
	var h: int = core.capture_plain(BattleSim.state_to_plain(state))
	assert_int(h).override_failure_message("capture_plain: " + str(core.last_error())).is_not_equal(0)
	return h


## "a"'s centre x (inches) after `resolve` sent it to x = 11" (its start centre is 1"): the Advance band clamps it.
func _centre_x_after_advance(epoch: int) -> float:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _headed_handle(core, epoch)
	var h2: int = core.resolve(h, {"kind": AiDecision.Action.ADVANCE, "unit": "a", "dest": Vector3(11.0 * IN2M, 0, 0)})
	assert_int(h2).override_failure_message("resolve: " + str(core.last_error())).is_not_equal(0)
	var sum := 0.0
	var positions: Array = core.plain_of(h2)["units"]["a"]["positions"]
	for p in positions:
		sum += float((p as Array)[0])
	return sum / positions.size() / IN2M


func test_resolve_reads_the_headers_rules_epoch() -> void:
	assert_float(_centre_x_after_advance(76)).override_failure_message(
		"epoch 76: Speed Feat widens the Advance band to 8\" (centre 1\" -> 9\")").is_equal_approx(9.0, 0.05)
	assert_float(_centre_x_after_advance(6)).override_failure_message(
		"epoch 6: no Speed Feat, the 6\" Advance band (centre 1\" -> 7\")").is_equal_approx(7.0, 0.05)


## One Advance whose three models all go `inches` east, enforcing the movement limit; the core's answer.
func _advance(epoch: int, inches: float) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _headed_handle(core, epoch)
	var placed: Array = []
	for i in 3:
		placed.append(Vector3((float(i) + inches) * IN2M, 0, 0))
	var t: Array = [{"t": "begin"}, {"t": "placed", "positions": placed}, {"t": "intent", "kind": AiDecision.Action.ADVANCE}]
	return core.step_activation(h, "a", t, true)


func test_step_activation_reads_the_headers_rules_epoch() -> void:
	var r := _advance(76, 7.0)
	assert_str(str(r.get("reason", ""))).override_failure_message(
		"epoch 76: Speed Feat makes 7\" a legal Advance, got " + str(r)).not_contains("allowance")
	# Controls: past the feat's 8" it is refused with the widened band named, and below epoch 7 the 6" band refuses 7".
	assert_str(str(_advance(76, 9.0).get("reason", ""))).contains("the Advance allowance is 8.0")
	assert_str(str(_advance(6, 7.0).get("reason", ""))).contains("the Advance allowance is 6.0")


## `move_allowance` reads the header's rules epoch as well (it handed the core `seams_now()`, epoch 0): the Speed Feat bearer
## "a" (round 4 of 4) has 8" Advance at epoch 76 and names the feat, and the plain 6" below epoch 7.
func test_move_allowance_reads_the_headers_rules_epoch() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var a: Dictionary = core.move_allowance(_headed_handle(core, 76), "a")
	assert_float(a["advance"]).override_failure_message("epoch 76: Speed Feat widens the Advance band to 8.0, got " + str(a)).is_equal(8.0)
	assert_array(a["widened_by"]).is_equal(["Speed Feat"])
	var old: Object = ClassDB.instantiate("NmlCore")
	var b: Dictionary = old.move_allowance(_headed_handle(old, 6), "a")
	assert_float(b["advance"]).is_equal(6.0)
	assert_array(b["widened_by"]).is_empty()


## ---- step 18: `check_move` and `check_begin` ----

## A drop of "a" (models at x = 0", 1", 2"): every model goes `dx` inches east; `trails` as given (per model).
func _drop(mode: int, dx: float, trails: Array = []) -> Dictionary:
	var placed := PackedVector3Array()
	for i in 3:
		placed.append(Vector3((float(i) + dx) * IN2M, 0, 0))
	return {"mode": mode, "positions": placed, "trails": trails}


func test_an_enforced_drop_past_the_band_is_refused_with_the_sentence() -> void:
	var r: Dictionary = _core.check_move(_h, "a", _drop(1, 13.0), true)
	assert_bool(r["ok"]).is_false()
	assert_str(str(r.get("reason", ""))).is_equal("a: a model moved 13.0\" - the Advance allowance is 6.0\".")
	var inside: Dictionary = _core.check_move(_h, "a", _drop(1, 5.0), true)
	assert_bool(inside["ok"]).is_true()
	assert_array(inside.get("lines", [1])).is_empty()
	# The mode number picks the band: 11" is a legal Rush (12") and an illegal Advance (6").
	assert_bool(_core.check_move(_h, "a", _drop(2, 11.0), true)["ok"]).is_true()
	assert_bool(_core.check_move(_h, "a", _drop(1, 11.0), true)["ok"]).is_false()
	assert_str(str(_core.check_move(_h, "a", _drop(3, 13.0), true).get("reason", ""))).contains("the Charge allowance is 12.0")


## An Aircraft flown over the table edge by the player is refused from 199. A recorded drop of an older game stands.
func test_an_aircraft_over_the_edge_is_refused_from_199_only(epoch: int, ok: bool, test_parameters := [[198, true], [199, false]]) -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _headed_handle(core, epoch, ["Aircraft"])
	var drop := _drop(AiDecision.Action.ADVANCE, 30.0)
	var rows := PackedFloat64Array()
	for p: Vector3 in drop["positions"]:
		rows.append_array([p.x, p.y, p.z, 0.0, 0.016, 0.0, 0.0, 0.0])
	drop.merge({"aircraft_bases": rows, "half": Vector2(32.0, 24.0) * IN2M})   # the third model stands on the edge, 32 inches out
	var r: Dictionary = core.check_move(h, "a", drop, true)
	assert_bool(bool(r["ok"])).override_failure_message("epoch %d: %s" % [epoch, r]).is_equal(ok)
	assert_str(str(r.get("reason", ""))).is_equal("" if ok else "Aircraft base crosses the table edge")


func test_an_overrun_with_enforce_off_is_accepted_with_one_line() -> void:
	var r: Dictionary = _core.check_move(_h, "a", _drop(1, 13.0), false)
	assert_bool(r["ok"]).is_true()
	var lines: Array = r.get("lines", [])
	assert_int(lines.size()).is_equal(1)
	assert_str(lines[0]["rule"]).is_equal("move_overrun")
	assert_str(lines[0]["text"]).is_equal("a: a model moved 13.0\" - the Advance allowance is 6.0\".")


## Model 0 walks 5" east, then 2" along z: 7" walked, chord 5.39" - inside the 6" band by its chord, outside by its walk.
func test_the_walked_path_of_a_trail_is_measured_not_its_chord() -> void:
	var placed := PackedVector3Array([Vector3(5.0 * IN2M, 0, 2.0 * IN2M), Vector3(1.0 * IN2M, 0, 0), Vector3(2.0 * IN2M, 0, 0)])
	var trail := PackedVector2Array([Vector2(0, 0), Vector2(5.0 * IN2M, 0), Vector2(5.0 * IN2M, 2.0 * IN2M)])
	var with_trail := {"mode": 1, "positions": placed, "trails": [trail, PackedVector2Array(), PackedVector2Array()]}
	var r: Dictionary = _core.check_move(_h, "a", with_trail, true)
	assert_bool(r["ok"]).is_false()
	assert_str(str(r.get("reason", ""))).is_equal("a: a model moved 7.0\" - the Advance allowance is 6.0\".")
	assert_bool(_core.check_move(_h, "a", {"mode": 1, "positions": placed}, true)["ok"]).is_true()
	# A trail that does not end at the placed model is refused as such.
	var off := PackedVector2Array([Vector2(0, 0), Vector2(5.0 * IN2M, 0), Vector2(5.0 * IN2M, 3.0 * IN2M)])
	var bad: Dictionary = _core.check_move(_h, "a", {"mode": 1, "positions": placed, "trails": [off]}, true)
	assert_str(str(bad.get("reason", ""))).is_equal("trail does not match the placed model")


func test_a_drop_that_is_not_understood_is_refused_with_a_reason() -> void:
	assert_str(str(_core.check_move(9999, "a", _drop(1, 1.0), true).get("reason", ""))).is_equal("unknown handle")
	assert_str(str(_core.check_move(_h, "zzz", _drop(1, 1.0), true).get("reason", ""))).is_equal("unknown unit")
	assert_str(str(_core.check_move(_h, "a", {"mode": 1, "positions": [1, 2, 3]}, true).get("reason", ""))).is_equal("positions are not all Vector3")
	assert_str(str(_core.check_move(_h, "a", {"mode": 1, "positions": _drop(1, 1.0)["positions"], "trails": [[1]]}, true).get("reason", ""))).is_equal("trails are not all Vector2")
	assert_str(str(_core.check_move(_h, "a", _drop(0, 1.0), true).get("reason", ""))).is_equal("movement mode not declared")
	assert_str(str(_core.check_move(_h, "a", {"mode": 1, "positions": PackedVector3Array([Vector3.ZERO])}, true).get("reason", ""))).is_equal("placement does not match the unit's models")


## drag_price: the read-only price of a drag, with keep in metres and used/band in inches; malformed specs are refused.
func _drag_spec(dx: float, extra: Dictionary = {}) -> Dictionary:
	var offsets: Array = []
	for i in 3:
		offsets.append(Vector2(i * IN2M, 0))
	var spec := {"mode": 1, "anchor": Vector2.ZERO, "offsets": offsets,
		"path": [Vector2.ZERO, Vector2(dx * IN2M, 0)]}
	spec.merge(extra, true)
	return spec


func test_drag_price_returns_keep_model_used_band_and_why() -> void:
	var r: Dictionary = _core.drag_price(_h, "a", _drag_spec(7.0))
	assert_bool(r["ok"]).is_true()
	assert_float(float(r["keep"])).is_equal_approx(6.01 * IN2M, 0.0001)
	assert_str(r["why"]).is_equal("over budget")
	assert_str(str(r["reason"])).contains("the Advance allowance is 6.0")
	assert_bool(r["dry"]).is_true()
	assert_float(float(r["used"])).is_equal_approx(6.0, 0.05)
	assert_float(float(r["band"])).is_equal_approx(6.0, 0.05)
	assert_float(float(r["limit"])).is_equal_approx(6.0, 0.05)
	assert_float(float(r["climb"])).is_equal_approx(0.0, 0.05)
	assert_str((r["model"] as Dictionary)["unit"]).is_equal("a")
	assert_int(int((r["model"] as Dictionary)["index"])).is_greater_equal(0)
	var inside: Dictionary = _core.drag_price(_h, "a", _drag_spec(5.0))
	assert_bool(inside["ok"]).is_true()
	assert_float(float(inside["keep"])).is_equal_approx(5.0 * IN2M, 0.0001)
	assert_str(inside["why"]).is_equal("")
	assert_str(str(inside["reason"])).is_equal("")
	assert_bool(inside["dry"]).is_false()
	assert_float(float(inside["limit"])).is_equal_approx(6.0, 0.05)
	assert_float(float(inside["climb"])).is_equal_approx(0.0, 0.05)
	var prior := [[], [], []]
	prior[0] = [PackedVector2Array([Vector2.ZERO, Vector2(2.0 * IN2M, 0)])]
	var moved := _drag_spec(5.0, {"anchor": Vector2(2.0 * IN2M, 0), "prior": prior})
	moved["path"] = [Vector2(2.0 * IN2M, 0), Vector2(7.0 * IN2M, 0)]
	moved["offsets"] = [Vector2.ZERO, Vector2(-1.0 * IN2M, 0), Vector2.ZERO]
	var earlier: Dictionary = _core.drag_price(_h, "a", moved)
	assert_bool(earlier["ok"]).is_true()
	assert_float(float(earlier["keep"])).is_equal_approx(4.01 * IN2M, 0.0001)
	assert_str(earlier["why"]).is_equal("over budget")
	assert_str(str(earlier["reason"])).contains("the Advance allowance is 6.0")
	assert_int(roundi(float(earlier["used"]))).is_equal(6)
	assert_float(float(earlier["limit"])).is_equal_approx(6.0, 0.05)
	assert_float(float(earlier["climb"])).is_equal_approx(0.0, 0.05)
	assert_bool(earlier["dry"]).is_true()
	var exited_h: int = _headed_handle(_core, 248)
	var exited: Dictionary = _core.drag_price(exited_h, "a", _drag_spec(1.0, {"exited": true}))
	assert_bool(exited["ok"]).is_true()
	assert_float(float(exited["keep"])).is_equal_approx(0.0, 0.0001)
	assert_str(exited["why"]).is_equal("other")
	assert_str(str(exited["reason"])).contains("left its transport")
	assert_bool(exited["dry"]).is_true()


func test_drag_price_refuses_unknown_and_malformed_specs() -> void:
	assert_str(str(_core.drag_price(9999, "a", _drag_spec(1.0)).get("reason", ""))).is_equal("unknown handle")
	assert_str(str(_core.drag_price(_h, "zzz", _drag_spec(1.0)).get("reason", ""))).is_equal("unknown unit")
	var good := _drag_spec(1.0)
	for bad in [{"anchor": null}, {"offsets": "x"}, {"path": [1]}, {"mode": "advance"}, {"models": ["a"]}, {"prior": [1]}]:
		var spec := good.duplicate(true)
		spec.merge(bad, true)
		var r: Dictionary = _core.drag_price(_h, "a", spec)
		assert_bool(r["ok"]).override_failure_message("spec %s" % [bad]).is_false()


## AoF: Regiments: "a" stands as a three-wide block on 25 mm bases, facing +z, its front edge's centre at `_FRONT`. A drop
## that names its end pose is checked as one block from PENDING_EPOCH_AOFR_BLOCK_MOVE (acts.rs).
const _BLOCK_MOVE := 201
const _FRONT := Vector3(1.0 * IN2M, 0, 0.0125)


func _regiment_handle(core: Object, epoch: int) -> int:
	var a := _unit(1, [Vector3.ZERO, Vector3(1.0 * IN2M, 0, 0), Vector3(2.0 * IN2M, 0, 0)], "a")
	var b := _unit(2, [Vector3(30.0 * IN2M, 0, 0)], "b")
	for u: GameUnit in [a, b]:
		u.unit_properties["game_system"] = "aofr"
		u.unit_properties["base_size_round"] = 25
		u.unit_properties["faction_folder"] = "goblins"
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": a, "b": b}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4)
	var head: Dictionary = AiActRecorder._header_line(state, Callable())
	(head["knobs"] as Dictionary)["rules_epoch"] = epoch
	assert_bool(core.set_game_header(head)).override_failure_message("set_game_header: " + str(core.last_error())).is_true()
	var plain := BattleSim.state_to_plain(state)
	(plain["units"]["a"] as Dictionary).merge({"facing": 0.0, "anchor": [_FRONT.x, _FRONT.y, _FRONT.z], "frontage": 3, "start_models": 3}, true)
	var h: int = core.capture_plain(plain)
	assert_int(h).override_failure_message("capture_plain: " + str(core.last_error())).is_not_equal(0)
	return h


func test_a_regiment_drop_with_its_pose_is_checked_as_one_block() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _regiment_handle(core, _BLOCK_MOVE)
	var to := func(mode: int, step: Vector3, facing: float) -> Dictionary:
		return core.check_move(h, "a", {"mode": mode, "pose": {"anchor": _FRONT + step, "facing": facing}}, true)
	var ahead: Dictionary = to.call(1, Vector3(0, 0, 5.0 * IN2M), 0.0)
	assert_bool(ahead["ok"]).override_failure_message("5\" ahead: %s" % ahead).is_true()
	assert_str(str(to.call(2, Vector3(2.0 * IN2M, 0, 0), 0.0).get("reason", ""))).is_equal("a: Rush moves ahead only")
	# A Hold turns about the block's centre: the front edge swings from +z to +x of it.
	var turn: Dictionary = to.call(0, Vector3(0.0125, 0, -0.0125), PI / 2.0)
	assert_bool(turn["ok"]).override_failure_message("a Hold's turn: %s" % turn).is_true()
	assert_array((turn.get("lines", []) as Array).map(func(l: Dictionary) -> String: return l["text"])) \
		.contains_exactly(["Pivot: a turns 90 degrees (Hold: up to 180)"])
	assert_str(str(core.check_move(h, "a", {"mode": 1, "pose": {"facing": 0.0}}, true).get("reason", ""))) \
		.is_equal("pose needs an anchor (Vector3) and a facing (float)")
	# One epoch below, the pose is not read: each model's own 2" sideways is a legal Rush, as before.
	var old: Object = ClassDB.instantiate("NmlCore")
	var drop := _drop(2, 2.0)
	drop["pose"] = {"anchor": _FRONT + Vector3(2.0 * IN2M, 0, 0), "facing": 0.0}
	assert_bool(old.check_move(_regiment_handle(old, _BLOCK_MOVE - 1), "a", drop, true)["ok"]).is_true()


## The activation step reads the placed block's pose too: a Hold's turn resolves; a pose without its anchor is refused.
func test_a_regiment_step_reads_the_placed_blocks_pose() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _regiment_handle(core, _BLOCK_MOVE)
	var at := PackedVector3Array()
	for x in [0.0, 1.0, 2.0]:   # turned 90 degrees about the block's centre (1", 0"), in the tray's files
		at.append(Vector3(1.0 * IN2M, 0, (1.0 - x) * IN2M))
	var turn := {"t": "placed", "positions": at, "pose": {"anchor": _FRONT + Vector3(0.0125, 0, -0.0125), "facing": PI / 2.0}}
	var hold := {"t": "intent", "kind": 0}
	var r: Dictionary = core.step_activation(h, "a", [{"t": "begin"}, turn, hold], true)
	assert_str(str(r.get("step", ""))).override_failure_message("a Hold's turn: %s" % r).is_equal("done")
	assert_array((r.get("lines", []) as Array).map(func(l: Dictionary) -> String: return l["text"])) \
		.contains(["Pivot: a turns 90 degrees (Hold: up to 180)"])
	var bad := {"t": "placed", "positions": at, "pose": {"facing": 0.0}}
	assert_str(str(core.step_activation(h, "a", [{"t": "begin"}, bad, hold], true).get("step", ""))).is_equal("refused")


## `check_move` reads the header's rules epoch: 7" is a legal Advance for the Speed Feat bearer "a" at epoch 76, not at epoch 6.
func test_check_move_reads_the_headers_rules_epoch() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.check_move(_headed_handle(core, 76), "a", _drop(1, 7.0), true)["ok"]).override_failure_message("epoch 76: Advance 8\"").is_true()
	var old: Object = ClassDB.instantiate("NmlCore")
	assert_str(old.check_move(_headed_handle(old, 6), "a", _drop(1, 7.0), true).get("reason", "")).contains("the Advance allowance is 6.0")


func test_a_unit_may_not_begin_while_another_is_open() -> void:
	assert_bool(_core.check_begin("")["ok"]).is_true()
	var r: Dictionary = _core.check_begin("Blades")
	assert_bool(r["ok"]).is_false()
	assert_str(str(r.get("reason", ""))).is_equal("Finish Blades's activation first.")


## Firefight step 7: the stateless check_begin also reads the loaded header - a table whose lists carry two game
## systems is refused with its reason and a battle-log line; a one-system table opens.
func test_check_begin_refuses_a_header_that_mixes_game_systems() -> void:
	for sys in [["gf", "gff", false], ["gff", "gff", true], ["gf", "gf", true]]:
		var core: Object = ClassDB.instantiate("NmlCore")
		var a := _unit(1, [Vector3.ZERO], "a")
		var b := _unit(2, [Vector3(30.0 * IN2M, 0, 0)], "b")
		a.unit_properties["game_system"] = sys[0]
		b.unit_properties["game_system"] = sys[1]
		var army: OPRArmyManager = auto_free(OPRArmyManager.new())
		army.game_units = {"a": a, "b": b}
		var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4)
		assert_bool(core.set_game_header(AiActRecorder._header_line(state, Callable()))).override_failure_message(str(core.last_error())).is_true()
		var r: Dictionary = core.check_begin("")
		assert_bool(r["ok"]).override_failure_message("%s + %s" % [sys[0], sys[1]]).is_equal(sys[2])
		if not sys[2]:
			assert_str(str(r.get("reason", ""))).contains("two game systems")
			assert_str(str(((r.get("lines", [{}]) as Array)[0] as Dictionary).get("rule", ""))).is_equal("mixed_systems")


## ---- the step path runs with the table's casualty order and the moving shot (step 17b) ----
## "a" (3 models, a 24" Rifle) and "b" (5 models in a 1" line whose slot 0 stands in the MIDDLE) under a game header
## of `epoch`. Slot order kills slot 0 first; the table's order (`tray_exact` from epoch 70) kills an outer model.
func _volley_handle(core: Object, epoch: int) -> int:
	var a := _unit(1, [Vector3.ZERO, Vector3(1.0 * IN2M, 0, 0), Vector3(2.0 * IN2M, 0, 0)], "a")
	var b := _unit(2, [14.0, 12.0, 13.0, 15.0, 16.0].map(func(x: float) -> Vector3: return Vector3(x * IN2M, 0, 0)), "b")
	for u in [a, b]:
		(u as GameUnit).unit_properties["game_system"] = "gf"
		(u as GameUnit).unit_properties["faction_folder"] = "robot_legions"
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rifle"
	w.range_value = 24
	w.attacks = 1
	w.count = 3
	a.source_type = "opr"
	a.source_data = OPRApiClient.OPRUnit.new()
	(a.source_data as OPRApiClient.OPRUnit).weapons.append(w)
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": a, "b": b}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4)
	var head: Dictionary = AiActRecorder._header_line(state, Callable())
	(head["knobs"] as Dictionary)["rules_epoch"] = epoch
	assert_bool(core.set_game_header(head)).override_failure_message("set_game_header: " + str(core.last_error())).is_true()
	return core.capture_plain(BattleSim.state_to_plain(state))


## One hit, one failed save: which slot of "b" the core removed.
func _one_kill_removes(epoch: int) -> Array:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _volley_handle(core, epoch)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": "b"}]
	var r: Dictionary = core.step_activation(h, "a", t, false)
	while r["step"] == "need_roll" and t.size() < 8:
		t.append({"t": "faces", "faces": range(int(r["faces"])).map(func(i: int) -> int:
			return 6 if r["kind"] == "attack" and i == 0 else 1)})
		r = core.step_activation(h, "a", t, false)
	assert_str(r["step"]).override_failure_message(str(r)).is_equal("done")
	return r["delta"][0]["removed"]


func test_step_activation_removes_casualties_in_the_tables_order_from_the_tray_exact_epoch() -> void:
	assert_array(_one_kill_removes(76)).override_failure_message("epoch 76: an outer model goes first").is_equal([1])
	assert_array(_one_kill_removes(69)).override_failure_message("epoch 69: slot order").is_equal([0])


func test_step_activation_lets_a_unit_that_advanced_shoot() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _volley_handle(core, 76)
	var placed: Array = []
	for i in 3:
		placed.append(Vector3((float(i) + 4.0) * IN2M, 0, 0))
	var t: Array = [{"t": "begin"}, {"t": "placed", "positions": placed},
		{"t": "intent", "kind": AiDecision.Action.ADVANCE, "shoot": "b"}]
	var r: Dictionary = core.step_activation(h, "a", t, true)
	assert_str("%s %s" % [r.get("step"), r.get("kind")]).override_failure_message(str(r)).is_equal("need_roll attack")


## ---- R1: the step path reads every rule switch of the game header, not only its epoch ----
## The binding took the epoch (and `tray_exact`) off the header and every other switch from `seams_now()`, where they are
## all off. These cases send a REAL stamped header (`AiActRecorder._header_line`, what `CoreActivation.capture` sends).

## A core with a stamped header over "a" (models at `a_xs`, one 24" Rifle each) and "b" (models at `b_xs`), x in inches;
## `board` = a school world for the header's terrain ({} = no terrain). The handle on the captured state.
func _stamped_handle(core: Object, a_xs: Array, b_xs: Array, board: Dictionary = {}, copies := -1, b_rules := []) -> int:
	var at := func(x: float) -> Vector3: return Vector3(x * IN2M, 0, 0)
	var a := _unit(1, a_xs.map(at), "a")
	var b := _unit(2, b_xs.map(at), "b")
	for u in [a, b]:
		(u as GameUnit).unit_properties["game_system"] = "gf"
		(u as GameUnit).unit_properties["faction_folder"] = "robot_legions"
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rifle"
	w.range_value = 24
	w.attacks = 1
	w.count = a_xs.size() if copies < 0 else copies
	b.unit_properties["special_rules"] = b_rules
	a.source_type = "opr"
	a.source_data = OPRApiClient.OPRUnit.new()
	(a.source_data as OPRApiClient.OPRUnit).weapons.append(w)
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": a, "b": b}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4)
	assert_bool(core.set_game_header(AiActRecorder._header_line(state, Callable(), board))).override_failure_message(
		"set_game_header: " + str(core.last_error())).is_true()
	return core.capture_plain(BattleSim.state_to_plain(state))


## `dangerous_end_morale` (stamped true on every header): "a" (two one-wound models) ends its Advance in Dangerous terrain
## (x 3..6", z -3..3") and one model dies to the test - half strength - so the activation ends with the morale test.
func test_a_dangerous_loss_to_half_strength_rolls_the_morale_test_the_header_asks_for() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var lava := TerrainRules.TerrainType.DANGEROUS
	var h := _stamped_handle(core, [1.0, 2.0], [30.0], {"cells": {Vector2i(16, 14): lava, Vector2i(16, 15): lava}})
	var t: Array = [{"t": "begin"}, {"t": "placed", "positions": [Vector3(4.0 * IN2M, 0, 0), Vector3(5.0 * IN2M, 0, 0)]},
		{"t": "intent", "kind": AiDecision.Action.ADVANCE}]
	var asked: Array = []   # the dice of every roll the core asked for, in order
	var r: Dictionary = core.step_activation(h, "a", t, true)
	while r["step"] == "need_roll" and asked.size() < 4:
		asked.append(int(r["faces"]))
		t.append({"t": "faces", "faces": [1, 6] if asked.size() == 1 else [6]})   # one model dies, the morale test passes
		r = core.step_activation(h, "a", t, true)
	assert_str(r["step"]).override_failure_message(str(r)).is_equal("done")
	assert_array(asked).override_failure_message("the Dangerous test (2 dice), then the morale test (1 die), got %s" % [asked]) \
		.is_equal([2, 1])


## `range_by_base_edge` (stamped with table fidelity on, `AiPlanner.table_fidelity_stamp`): "b" stands 24.3" from "a" centre
## to centre and under 24" base edge to base edge, so the 24" Rifle reaches it and the volley asks for its attack die.
## Control: at 25.5" the base edges are over 24" apart and nothing is fired.
func test_a_target_in_range_by_its_base_edge_is_shot_when_the_header_says_so() -> void:
	assert_str(_first_answer_to_a_shot_at(24.3)).is_equal("need_roll attack")
	assert_str(_first_answer_to_a_shot_at(25.5)).is_equal("done ")


## "a" holds and shoots "b" standing `x` inches away, under a header stamped with table fidelity on; "<step> <kind>".
func _first_answer_to_a_shot_at(x: float) -> String:
	var was: bool = AiPlanner.table_fidelity
	AiPlanner.table_fidelity = true
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _stamped_handle(core, [0.0], [x])
	AiPlanner.table_fidelity = was
	var r: Dictionary = core.step_activation(h, "a", [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": "b"}], true)
	return "%s %s" % [r.get("step"), r.get("kind", "")]


## ---- R3: a drop without walked paths is checked along its straight line ----

## The header's board: `type` cells at column 16 (x 3..6"), rows `rows` (3" each, row 15 starts at z 0); `walls` in inches.
func _board(type: int, rows: Array, walls: Array = []) -> Dictionary:
	var cells := {}
	for j in rows:
		cells[Vector2i(16, j)] = type
	var to_m := func(w: Array) -> Array: return [[w[0] * IN2M, w[1] * IN2M], [w[2] * IN2M, w[3] * IN2M]]
	return {"cells": cells, "walls": walls.map(to_m)}


## The binding's check of "a" (one model at the origin, no trails sent) moved `x` inches east in `mode` on `board`.
func _trailless_check(board: Dictionary, mode: int, x: float) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _stamped_handle(core, [0.0], [30.0], board)
	return core.check_move(h, "a", {"mode": mode, "positions": PackedVector3Array([Vector3(x * IN2M, 0, 0)])}, true)


## A Rush across a forest strip (x 3..6") is capped at 6"; an Advance onto a container (x 3..6", walled) pays its 2.5"
## climb. Both were accepted on their bare 8" / 4" chord. Controls: the same drops on open ground.
func test_a_drop_without_trails_pays_the_terrain_on_its_straight_line() -> void:
	var forest := _board(TerrainRules.TerrainType.FOREST, [14, 15])
	var rush := _trailless_check(forest, 2, 8.0)
	assert_str(str(rush.get("reason", ""))).override_failure_message("forest Rush: %s" % rush) \
		.is_equal("a: a model moved 8.0\" - the Rush allowance is 6.0\" in Difficult terrain.")
	var box := _board(TerrainRules.TerrainType.CONTAINER, range(9, 21), [[3, -18, 6, -18], [6, -18, 6, 18], [6, 18, 3, 18], [3, 18, 3, -18]])
	var climb := _trailless_check(box, 1, 4.0)
	assert_str(str(climb.get("reason", ""))).override_failure_message("container Advance: %s" % climb) \
		.is_equal("a: a model moved 6.5\" - the Advance allowance is 6.0\".")
	assert_bool(_trailless_check({}, 2, 8.0)["ok"]).is_true()
	assert_bool(_trailless_check({}, 1, 4.0)["ok"]).is_true()


## 42d: "a" (five models, captured with no per-model loadout - the table's `alive_bearers_of` -1) carries `copies` Rifle
## copies (A1 each); "b" stands 12" away. The table fires the unit's ratio, round(copies x 5 / 5); the core read the five
## empty kits as zero bearers and fired nothing (one copy: "done", no roll). 7 copies of 5 keeps the plain ratio too.
func test_a_weapon_with_fewer_copies_than_models_and_no_loadout_fires_its_ratio() -> void:
	for copies in [1, 3, 5, 7]:
		var core: Object = ClassDB.instantiate("NmlCore")
		var h := _stamped_handle(core, [0.0, 0.5, 1.0, 1.5, 2.0], [12.0], {}, copies)
		var r: Dictionary = core.step_activation(h, "a", [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD,
			"shoot": "b"}], true)
		assert_str("%s %s %s" % [r.get("step"), r.get("kind", ""), r.get("faces", "")]) \
			.override_failure_message("%d copies: %s" % [copies, r]).is_equal("need_roll attack %d" % copies)


## 42e: the binding kept the statics it built for a set of unit keys, whatever those units' profiles became. A spell grant
## appends a " (spell)" rule to a unit and its revoke takes it away again (main.gd `_solo_apply_grant` /
## `_solo_revoke_grant`); the unit keeps its key, so the next capture must read the profile of that moment. "a" holds and
## shoots "b" 12" away: with a granted Stealth its hit dice need 5+, without it 4+ - grant, revoke, grant on ONE core.
func test_a_capture_reads_the_profile_a_spell_grant_changed_under_the_same_key() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var to_hit := func(rules: Array) -> int:
		var h := _stamped_handle(core, [0.0], [12.0], {}, -1, rules)
		var r: Dictionary = core.step_activation(h, "a", [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD,
			"shoot": "b"}], true)
		return int(r.get("target", 0))
	var got: Array = [to_hit.call(["Stealth (spell)"]), to_hit.call([]), to_hit.call(["Stealth (spell)"])]
	assert_array(got).override_failure_message("to-hit with, without, with the granted Stealth: %s" % [got]) \
		.is_equal([5, 4, 5])


## 42e: the kept closure is also tied to the header's rules epoch - statics built before a header (epoch 0) are not
## reused under it. Probe rule as in core_activation_test: Speed Feat (epoch 7) gives its bearer an 8" Advance in the
## last round, the printed 6" at epoch 0.
func test_a_capture_after_the_header_rebuilds_the_statics_at_its_epoch() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var a := _unit(1, [Vector3.ZERO], "a")
	a.unit_properties.merge({"special_rules": ["Speed Feat"], "game_system": "gf", "faction_folder": "orc_marauders"}, true)
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": a, "b": _unit(2, [Vector3(30.0 * IN2M, 0, 0)], "b")}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 4, 4)
	var plain := BattleSim.state_to_plain(state)
	var before := float((core.move_allowance(core.capture_plain(plain), "a") as Dictionary).get("advance", 0.0))
	assert_bool(core.set_game_header(AiActRecorder._header_line(state, Callable(), {}))).is_true()
	var after := float((core.move_allowance(core.capture_plain(plain), "a") as Dictionary).get("advance", 0.0))
	assert_array([before, after]).override_failure_message("no header, then the game's header").is_equal([6.0, 8.0])


## P4.D-14: an intent's optional "split" (an array of {member, weapon, target}) is split fire's aim. "a" holds with a Rifle
## aimed at "b" and a Pistol aimed at "c", both single-model enemies 10" away; every attack hits and every save fails.
func _split_handle() -> int:
	var a := _unit(1, [Vector3.ZERO, Vector3(1.0 * IN2M, 0, 0), Vector3(2.0 * IN2M, 0, 0)], "a")
	var b := _unit(2, [Vector3(10.0 * IN2M, 0, 0)], "b")
	var c := _unit(2, [Vector3(0, 0, 10.0 * IN2M)], "c")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": a, "b": b, "c": c}
	var plain := BattleSim.state_to_plain(BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4))
	(plain["units"]["a"]["profile"] as Dictionary)["weapons"] = [
		{"name": "Rifle", "range": 24.0, "attacks": 2, "count": 3, "ap": 0, "rules": []},
		{"name": "Pistol", "range": 12.0, "attacks": 2, "count": 3, "ap": 0, "rules": []}]
	return _core.capture_plain(plain)


## The alive counts of "b" and "c" after "a" holds and shoots with `intent` (every attack hits, every save fails).
func _split_result(intent: Dictionary) -> Array:
	var h := _split_handle()
	var t: Array = [{"t": "begin"}, intent]
	var r: Dictionary = _core.step_activation(h, "a", t, false)
	var rolls := 0
	while r["step"] == "need_roll" and rolls < 20:
		rolls += 1
		var faces: Array = []
		for i in int(r["faces"]):
			faces.append(6 if r["kind"] == "attack" else 1)
		t.append({"t": "faces", "faces": faces})
		r = _core.step_activation(h, "a", t, false)
	assert_str(r["step"]).is_equal("done")
	var units: Dictionary = _core.plain_of(int(r["handle"]))["units"]
	return [int(units["b"]["alive"]), int(units["c"]["alive"])]


func test_a_split_intent_fires_each_weapon_at_its_own_target() -> void:
	var aim := [{"member": "a", "weapon": "Rifle", "target": "b"}, {"member": "a", "weapon": "Pistol", "target": "c"}]
	var intent := {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": "b"}
	# No aim, or an empty one: the volley is the one-target volley, "c" is never fired at.
	assert_array(_split_result(intent)).is_equal([0, 1])
	assert_array(_split_result(intent.merged({"split": []}))).is_equal([0, 1])
	# The aim: the Pistol's dice go to "c" and the Rifle's to "b" - both fall.
	assert_array(_split_result(intent.merged({"split": aim}))).is_equal([0, 0])


## A split that is not an array of {member, weapon, target} text entries is not understood: refused with the input's index.
func test_a_malformed_split_is_refused_not_dropped() -> void:
	for bad in [[{"member": "a", "weapon": "Rifle"}], [{"member": "a", "weapon": "Rifle", "target": 7}], ["b"], "b"]:
		var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": "b", "split": bad}]
		var r: Dictionary = _core.step_activation(_split_handle(), "a", t, false)
		assert_str(r["step"]).override_failure_message("split %s" % [bad]).is_equal("refused")
		assert_str(str(r.get("reason", ""))).override_failure_message("split %s" % [bad]).is_equal("input 1 is not understood")


## ---- P4.D-22: the wound-allocation choice through the binding ----
## "a" (3 models, a 24" Rifle) shoots "b": two Tough(3) models at 12" and 14" carrying a Rifle and a Pistol (a mixed
## loadout), under a stamped header of epoch 76. Every attack hits and every save fails: 3 unsaved wounds, a pool of 6.
func _alloc_handle(core: Object, rules_epoch := 76) -> int:
	var a := _unit(1, [Vector3.ZERO, Vector3(1.0 * IN2M, 0, 0), Vector3(2.0 * IN2M, 0, 0)], "a")
	var b := _unit(2, [Vector3(12.0 * IN2M, 0, 0), Vector3(14.0 * IN2M, 0, 0)], "b")
	for u in [a, b]:
		(u as GameUnit).unit_properties["game_system"] = "gf"
		(u as GameUnit).unit_properties["faction_folder"] = "robot_legions"
	for i in 2:
		var m: ModelInstance = (b as GameUnit).models[i]
		m.properties = {"weapons": [{"name": ["Rifle", "Pistol"][i]}], "equipment": []}
		m.wounds_max = 3
		m.wounds_current = 3
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rifle"
	w.range_value = 24
	w.attacks = 1
	w.count = 3
	a.source_type = "opr"
	a.source_data = OPRApiClient.OPRUnit.new()
	(a.source_data as OPRApiClient.OPRUnit).weapons.append(w)
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": a, "b": b}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4)
	var head: Dictionary = AiActRecorder._header_line(state, Callable())
	(head["knobs"] as Dictionary)["rules_epoch"] = rules_epoch
	assert_bool(core.set_game_header(head)).override_failure_message("set_game_header: " + str(core.last_error())).is_true()
	return core.capture_plain(BattleSim.state_to_plain(state))


## The activation to its next answer: attacks hit, saves fail, morale fails; `choice` is the wound-allocation choice sent
## first ({} = none, `option` "" = only asked).
func _alloc_step(core: Object, h: int, choice: Dictionary) -> Dictionary:
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": "b"}]
	if not choice.is_empty():
		t.append(choice.merged({"t": "choice", "id": "wound_alloc:a:b:0"}))
	var r: Dictionary = core.step_activation(h, "a", t, false)
	while r["step"] == "need_roll" and t.size() < 12:
		t.append({"t": "faces", "faces": range(int(r["faces"])).map(func(_i: int) -> int: return 6 if r["kind"] == "attack" else 1)})
		r = core.step_activation(h, "a", t, false)
	return r


## "b" after a `done` answer (-1 / [] for any other answer, so a failed case reports instead of crashing).
func _units_of(core: Object, r: Dictionary) -> Dictionary:
	return core.plain_of(int(r["handle"]))["units"] if str(r.get("step")) == "done" else {}


func _alive_of_b(core: Object, r: Dictionary) -> int:
	return int((_units_of(core, r).get("b", {}) as Dictionary).get("alive", -1))


func _wounds_of_b(core: Object, r: Dictionary) -> Array:
	return (_units_of(core, r).get("b", {}) as Dictionary).get("wounds", [])


func test_the_wound_allocation_choice_is_asked_and_answered_through_the_binding() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _alloc_handle(core)
	var ask := _alloc_step(core, h, {"option": ""})
	assert_str(str(ask.get("step"))).override_failure_message(str(ask)).is_equal("need_choice")
	assert_str(str(ask.get("id"))).is_equal("wound_alloc:a:b:0")
	assert_array(ask.get("options", [])).is_equal(["slot:0", "slot:1"])
	assert_str(str(ask.get("owner"))).is_equal("b")
	# Without any choice in the transcript the landing is the automatic one: the lead model takes the three wounds and dies.
	var auto := _alloc_step(core, h, {})
	assert_str(str(auto.get("step"))).override_failure_message(str(auto)).is_equal("done")
	assert_int(_alive_of_b(core, auto)).is_equal(1)
	# The owner's slots, as an Array of ints or as text: one wound on slot 0, two on slot 1 - both models survive.
	for option in [[0, 1, 1], "slot:0,slot:1,slot:1", PackedInt32Array([0, 1, 1])]:
		var done := _alloc_step(core, h, {"option": option})
		assert_str(str(done.get("step"))).override_failure_message("%s: %s" % [option, done]).is_equal("done")
		assert_int(_alive_of_b(core, done)).override_failure_message(str(option)).is_equal(2)
		assert_array(_wounds_of_b(core, done)).override_failure_message(str(option)).is_equal([2, 1])


## p.15 Tough at the recorder's epoch (137 on): the same answer the epoch-76 case above lands - one wound on slot 0, then two
## on slot 1 - starts a second Tough model while slot 0 is wounded; the core refuses it and the binding hands the table the
## reason, in every answer form. Finishing slot 1 first is answered. RED: below the gate (76) the same answers land.
func test_a_pick_against_the_tough_order_is_refused_with_the_reason_through_the_binding() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _alloc_handle(core, AiActRecorder.rules_epoch)
	for option in [[0, 1, 1], "slot:0,slot:1,slot:1", PackedInt32Array([0, 1, 1])]:
		var r := _alloc_step(core, h, {"option": option})
		assert_str(str(r.get("step"))).override_failure_message("%s: %s" % [option, r]).is_equal("refused")
		assert_str(str(r.get("reason"))).override_failure_message(str(r)).contains("slot:1 is refused for wound_alloc:a:b:0")
		assert_str(str(r.get("reason"))).contains("p.15")
	var done := _alloc_step(core, h, {"option": "slot:1,slot:1,slot:1"})
	assert_str(str(done.get("step"))).override_failure_message(str(done)).is_equal("done")
	assert_int(_alive_of_b(core, done)).is_equal(1)


func test_a_wrong_slot_or_a_malformed_answer_is_refused_not_dropped() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _alloc_handle(core)
	for bad in [[7], "slot:0,slot:9", "b"]:
		var r := _alloc_step(core, h, {"option": bad})
		assert_str(str(r.get("step"))).override_failure_message("%s: %s" % [bad, r]).is_equal("refused")
	# An option that is no text and no array of slots is not understood by the binding itself - never an ask in disguise.
	for odd in [3, 1.5, {"slot": 1}, [1.5]]:
		var r := _alloc_step(core, h, {"option": odd})
		assert_str(str(r.get("reason"))).override_failure_message("%s: %s" % [odd, r]).is_equal("input 2 is not understood")


## ---- the step path folds a joined hero whatever the header's search knob says ----
## "Host" (3 one-wound models, no weapon) plus a joined "Hero" with its own 12" Pistol, a foe at 16"; the placement carries
## the table's chain (host models, then the hero). The header's `hero_attach` is the AI preset's search knob (OFF for the
## legacy kriegsherr grade), while at the table the hero moves and fires with its host in EVERY seat's activation.
func _fold_handle(core: Object) -> int:
	var at := func(x: float) -> Vector3: return Vector3(x * IN2M, 0, 0)
	var host := _unit(2, [0.0, 1.0, 2.0].map(at), "Host")
	var hero := _unit(2, [0.5].map(at), "Hero")
	var foe := _unit(1, [16.0].map(at), "Foe")
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	for u in [host, hero, foe]:
		(u as GameUnit).unit_properties["game_system"] = "gf"
		(u as GameUnit).unit_properties["faction_folder"] = "robot_legions"
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Pistol"
	w.range_value = 12
	w.attacks = 1
	w.count = 1
	hero.source_type = "opr"
	hero.source_data = OPRApiClient.OPRUnit.new()
	(hero.source_data as OPRApiClient.OPRUnit).weapons.append(w)
	host.source_type = "opr"
	host.source_data = OPRApiClient.OPRUnit.new()
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"Host": host, "Hero": hero, "Foe": foe}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4)
	var head: Dictionary = AiActRecorder._header_line(state, Callable())
	(head["knobs"] as Dictionary)["hero_attach"] = false
	assert_bool(core.set_game_header(head)).override_failure_message("set_game_header: " + str(core.last_error())).is_true()
	return core.capture_plain(BattleSim.state_to_plain(state))


func test_the_step_path_folds_a_joined_hero_whatever_the_headers_search_knob_says() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _fold_handle(core)
	var placed := [4.0, 5.0, 6.0, 4.5].map(func(x: float) -> Vector3: return Vector3(x * IN2M, 0, 0))
	var t: Array = [{"t": "begin"}, {"t": "placed", "positions": placed},
		{"t": "intent", "kind": AiDecision.Action.ADVANCE, "shoot": "Foe"}]
	var r: Dictionary = core.step_activation(h, "Host", t, false)
	assert_str("%s %s" % [r.get("step"), r.get("kind")]).override_failure_message(
		"the hero's own pistol must fire from the placed chain: %s" % [r]).is_equal("need_roll attack")
	assert_int(int(r.get("faces", 0))).is_equal(1)


## ---- the step path measures range by the table's rule, not the preset's knobs ----
## "a" (one model, a 12" Pistol) and "b" (one model, 32 mm bases) stand 12.96" centre to centre, i.e. 11.7" base edge to
## base edge, so the table's 12" reaches. The header is a real stamped one WITHOUT the table-fidelity keys (the nachtmahr
## preset leaves `table_fidelity` off), so a centre-to-centre step would answer `done` with no die.
func _edge_handle(core: Object) -> int:
	var at := func(x: float) -> Vector3: return Vector3(x * IN2M, 0, 0)
	var a := _unit(1, [0.0].map(at), "a")
	var b := _unit(2, [12.96].map(at), "b")
	for u in [a, b]:
		(u as GameUnit).unit_properties["game_system"] = "gf"
		(u as GameUnit).unit_properties["faction_folder"] = "robot_legions"
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Pistol"
	w.range_value = 12
	w.attacks = 1
	w.count = 1
	a.source_type = "opr"
	a.source_data = OPRApiClient.OPRUnit.new()
	(a.source_data as OPRApiClient.OPRUnit).weapons.append(w)
	b.source_type = "opr"
	b.source_data = OPRApiClient.OPRUnit.new()
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": a, "b": b}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4)
	var head: Dictionary = AiActRecorder._header_line(state, Callable())
	for key in ["table_fidelity", "range_by_base_edge", "fire_in_range_only", "casualties_bearers_last",
			"hero_counts_in_size", "reply_threat_by_speed", "charge_needs_path", "fearless_roll_when_shaken"]:
		(head["knobs"] as Dictionary).erase(key)
	assert_bool(core.set_game_header(head)).override_failure_message("set_game_header: " + str(core.last_error())).is_true()
	return core.capture_plain(BattleSim.state_to_plain(state))


func test_the_step_path_measures_range_by_the_base_edge_whatever_the_headers_knobs_say() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _edge_handle(core)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": "b"}]
	var r: Dictionary = core.step_activation(h, "a", t, false)
	assert_str("%s %s" % [r.get("step"), r.get("kind")]).override_failure_message(
		"the 12\" pistol must reach the 11.7\" base-edge gap: %s" % [r]).is_equal("need_roll attack")
	assert_int(int(r.get("faces", 0))).is_equal(1)


## A spell lends "a" the Enhanced form of its rule, and "a" shoots in the same activation: as many Defense dice as when the
## rule is printed on it, more than without (the base rule asks for the closest enemy, and that is "c"). GF, GFF, AoF and AoFS army books 3.6.1; each attack die shows 1 to 6 in turn.
@warning_ignore("unused_parameter")
func test_a_rule_a_spell_lends_counts_in_the_volley_of_the_same_activation(sys: String, book: String, rule: String, spell: String,
		test_parameters := [
			["gf", "orc_marauders", "Ferocious", "Path of War"], ["gff", "orc_marauders", "Ferocious", "Path of War"],
			["aof", "orcs", "Ferocious", "Way-Clan Chant"], ["aofs", "orcs", "Ferocious", "Way-Clan Chant"],
			["gff", "berserker_clans", "Berserker", "Clan Power"]]) -> void:
	var saves := func(rules: Array, cast: bool) -> int:
		var core: Object = ClassDB.instantiate("NmlCore")
		var h := _lent_handle(core, sys, book, rules)
		var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": "b"}]
		if cast:
			t.append({"t": "cast", "seq": 0, "caster": "a", "spell": spell, "targets": ["a"], "base": 4, "threshold": 3, "once": true})
		var defense := 0
		var r: Dictionary = core.step_activation(h, "a", t, true)
		while r["step"] == "need_roll" and t.size() < 20:
			defense += int(r["faces"]) if r["kind"] == "defense" else 0
			t.append({"t": "faces", "faces": range(int(r["faces"])).map(func(i: int) -> int:
				return i % 6 + 1 if r["kind"] == "attack" else 6)})
			r = core.step_activation(h, "a", t, true)
		assert_str(r["step"]).override_failure_message(str(r)).is_equal("done")
		return defense
	var printed: int = saves.call([rule, "Enhanced " + rule, "Caster(3)"], false)
	assert_int(printed).is_greater(saves.call([rule, "Caster(3)"], false))
	assert_int(saves.call([rule, "Caster(3)"], true)).is_equal(printed)


## "a" (12 shots, `rules`, three spell tokens), "b" 12" and "c" 6" away, all of the army `book` of the game `sys`, under the game's header.
func _lent_handle(core: Object, sys: String, book: String, rules: Array) -> int:
	var a := _unit(1, [Vector3.ZERO], "a")
	var b := _unit(2, [Vector3(12.0 * IN2M, 0, 0)], "b")
	var c := _unit(2, [Vector3(0, 0, 6.0 * IN2M)], "c")
	for u: GameUnit in [a, b, c]:
		u.unit_properties.merge({"game_system": sys, "faction_folder": book}, true)
	a.unit_properties["special_rules"] = rules
	a.casts_current = 3
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rifle"
	w.range_value = 24
	w.attacks = 12
	w.count = 1
	a.source_type = "opr"
	a.source_data = OPRApiClient.OPRUnit.new()
	(a.source_data as OPRApiClient.OPRUnit).weapons.append(w)
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": a, "b": b, "c": c}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4)
	assert_bool(core.set_game_header(AiActRecorder._header_line(state, Callable()))).override_failure_message(str(core.last_error())).is_true()
	return core.capture_plain(BattleSim.state_to_plain(state))
