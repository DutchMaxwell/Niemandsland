extends GdUnitTestSuite
## EPOCH_130_SPEED_FEAT_FAMILY on the doors: `NmlCore.speed_feat_spend` (may the unit spend its once-per-game Speed Feat now,
## and for how much; no endgame window), the family latch (a spent "Speed Feat Aura" closes THE feat) and
## `NmlCore.set_human_seats` (a human seat gets no endgame auto-spend in `move_allowance`). Boards are captured the way
## CoreActivation.capture_sc captures them: the recorder's ledger carries the spent feats as `feats_used`.

const IN2M := 0.0254


## Three models at `x_in`.. inches along x, Quality 4, no Fast or Slow: a 6" Advance band, 12" Rush.
func _unit(pid: int, x_in: float, uid: String, system: String, faction: String, rules: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": rules.duplicate(),
		"game_system": system, "faction_folder": faction}
	for i in 3:
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		var n: Node3D = auto_free(Node3D.new())
		add_child(n)
		n.global_position = Vector3((x_in + float(i)) * IN2M, 0, 0)
		m.node = n
		u.models.append(m)
	return u


## The bearer "a" (seat 1) as the army import leaves it (`expand_auras_of`: "X Aura" adds "X").
func _bearer(system: String, faction: String, rules: Array) -> GameUnit:
	var a := _unit(1, 0.0, "a", system, faction, rules)
	OPRArmyManager.expand_auras_of([a], {a: a})
	return a


## A core with a game header at `epoch` and a handle on `a` and an enemy 30" off, in round `round_no` of 4.
func _handle(core: Object, a: GameUnit, round_no: int, epoch: int) -> int:
	var b := _unit(2, 30.0, "b", str(a.unit_properties["game_system"]), str(a.unit_properties["faction_folder"]), [])
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"a": a, "b": b}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, round_no, 4)
	var head: Dictionary = AiActRecorder._header_line(state, Callable())
	(head["knobs"] as Dictionary)["rules_epoch"] = epoch
	assert_bool(core.set_game_header(head)).override_failure_message("set_game_header: " + str(core.last_error())).is_true()
	var plain := BattleSim.state_to_plain(state)
	AiActRecorder._stamp_gate_reads(state, plain)
	var h: int = core.capture_plain(plain)
	assert_int(h).override_failure_message("capture_plain: " + str(core.last_error())).is_not_equal(0)
	return h


func test_the_spend_door_offers_the_feat_in_any_round() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _handle(core, _bearer("gf", "orc_marauders", ["Speed Feat"]), 1, 130)
	var d: Dictionary = core.speed_feat_spend(h, "a")
	assert_dict(d).override_failure_message("round 1 of 4: %s" % d).is_equal(
		{"ok": true, "open": true, "name": "Speed Feat", "advance_mod": 2.0, "rush_mod": 4.0})
	assert_dict(core.speed_feat_spend(h, "b")).is_equal({"ok": true, "open": false})   # no feat
	assert_bool(bool(core.speed_feat_spend(h, "nobody")["ok"])).is_false()


## gff (the aura is a once-per-game Quick of its own): the human's one spend went out under the aura's name. From 130 it is
## the unit's one feat: the door has nothing left and the endgame band is the printed 6". At 129 the latch stayed open.
## The closed feat says why. An older game knows one reason only, also for a unit that is Shaken.
func test_the_reason_names_shaken_from_199_only(epoch: int, reason: String, test_parameters := [
	[198, "has already activated this round"], [199, "must stay idle while Shaken"]
]) -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var a := _bearer("gf", "orc_marauders", ["Speed Feat"])
	a.is_activated = true
	a.is_shaken = true
	assert_dict(core.speed_feat_spend(_handle(core, a, 1, epoch), "a")).is_equal(
		{"ok": true, "open": false, "name": "Speed Feat", "reason": reason})


func test_a_spent_speed_feat_aura_closes_the_feat() -> void:
	for epoch in [130, 129]:
		var a := _bearer("gff", "orc_marauders", ["Speed Feat Aura"])
		a.unit_properties[SoloController.speed_feat_flag("Speed Feat Aura")] = true
		var core: Object = ClassDB.instantiate("NmlCore")
		var h := _handle(core, a, 4, epoch)
		var d: Dictionary = core.speed_feat_spend(h, "a")
		var al: Dictionary = core.move_allowance(h, "a")
		var facts := "epoch %d, rules %s, Speed Feat Aura spent: door %s, allowance %s" % [epoch, str(a.get_special_rules()), d, al]
		assert_bool(bool(d["open"])).override_failure_message(facts).is_equal(epoch < 130)
		assert_float(float(al["advance"])).override_failure_message(facts).is_equal(8.0 if epoch < 130 else 6.0)


## A human seat gets no endgame auto-spend from 130 (the spend is the player's choice); the AI's seat keeps it.
func test_a_human_seat_gets_no_endgame_auto_spend() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var h := _handle(core, _bearer("gf", "orc_marauders", ["Speed Feat"]), 4, 130)
	assert_float(float(core.move_allowance(h, "a")["advance"])).override_failure_message("no seats set: every seat auto-spends") \
		.is_equal(8.0)
	core.set_human_seats([1])
	var human: Dictionary = core.move_allowance(h, "a")
	assert_float(float(human["advance"])).override_failure_message("seat 1 is human: %s" % human).is_equal(6.0)
	assert_bool(bool(core.speed_feat_spend(h, "a")["open"])).override_failure_message("the human may still spend it").is_true()
	core.set_human_seats([2])
	assert_float(float(core.move_allowance(h, "a")["advance"])).override_failure_message("seat 1 is the AI's again").is_equal(8.0)
