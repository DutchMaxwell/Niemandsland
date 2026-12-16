extends GdUnitTestSuite
## Godot binding of `NmlCore.step_morale`: verifies pass, Shaken, Rout, already-Shaken auto-fail,
## Fearless recovery, No Retreat self-wounds, cause-dropped Banner, hero quality (accept & decline),
## and refusal on unknown handle/unit.
## Real: NmlCore GDExtension, BattleSim.capture + state_to_plain. Constructed: minimal units.

const IN2M := 0.0254

var _core: Object
var _h := 0


func _unit(pid: int, x_in: float, uid: String, quality := 4, models := 4, rules: Array = []) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": quality, "defense": 4,
		"game_system": "gf", "faction_folder": "robot_legions", "special_rules": rules}
	for i in range(models):
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		var n: Node3D = auto_free(Node3D.new())
		add_child(n)
		n.global_position = Vector3((x_in + 0.5 * i) * IN2M, 0, 0)
		m.node = n
		u.models.append(m)
	return u


func _capture(units: Dictionary) -> int:
	_core = ClassDB.instantiate("NmlCore")
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = units
	var state := BattleSim.capture(army, Callable(), Callable(), 2, 4)
	assert_bool(bool(_core.set_game_header(AiActRecorder._header_line(state, Callable())))).is_true()
	var plain := BattleSim.state_to_plain(state)
	AiActRecorder._stamp_gate_reads(state, plain)
	return int(_core.capture_plain(plain))


func test_step_morale_resolves_pass_shaken_rout_and_autofail() -> void:
	var u := _unit(2, 0.0, "squad", 4, 4)
	(u.models[2] as ModelInstance).is_alive = false
	(u.models[3] as ModelInstance).is_alive = false
	_h = _capture({"squad": u})
	var r0: Dictionary = _core.step_morale(_h, "squad", {"melee": true}, [])
	assert_str(str(r0["step"])).is_equal("need_roll")
	assert_str(str(r0["kind"])).is_equal("morale")
	assert_int(int(r0["target"])).is_equal(4)
	assert_array(r0.get("spend_roles", [])).is_equal(["morale"])
	assert_str(str(r0.get("keep_spell", ""))).is_equal("")
	var r_pass: Dictionary = _core.step_morale(_h, "squad", {"melee": true}, [[4]])
	assert_str(str(r_pass["outcome"])).is_equal("passed")
	var r_rout: Dictionary = _core.step_morale(_h, "squad", {"melee": true}, [[2]])
	assert_str(str(r_rout["outcome"])).is_equal("routed")
	var r_shaken: Dictionary = _core.step_morale(_h, "squad", {"melee": false}, [[2]])
	assert_str(str(r_shaken["outcome"])).is_equal("shaken")
	_core.release(_h)

	# Already-Shaken auto-fail (shooting -> shaken, melee at half strength -> routed).
	u.is_shaken = true
	_h = _capture({"squad": u})
	var rs_shoot: Dictionary = _core.step_morale(_h, "squad", {"melee": false}, [])
	assert_str(str(rs_shoot["step"])).is_equal("done")
	assert_bool(bool(rs_shoot["already_shaken"])).is_true()
	assert_str(str(rs_shoot["outcome"])).is_equal("shaken")
	var rs_melee: Dictionary = _core.step_morale(_h, "squad", {"melee": true}, [])
	assert_bool(bool(rs_melee["already_shaken"])).is_true()
	assert_str(str(rs_melee["outcome"])).is_equal("routed")
	_core.release(_h)

	# Cause-dropped Banner & Great Banner at EPOCH_73+: plain test gets bonus, named cause drops it.
	var b := _unit(1, 0.0, "banner", 4, 4, ["Banner"])
	b.unit_properties["spell_records"] = [{"spell": "Great Banner", "duration": "once", "scope": "", "morale_mod": 1}]
	_h = _capture({"banner": b})
	var rb_plain: Dictionary = _core.step_morale(_h, "banner", {"melee": false, "cause": ""}, [])
	assert_int(int(rb_plain["target"])).is_equal(2)
	assert_bool(bool(rb_plain["skip_great_banner"])).is_false()
	assert_array(rb_plain.get("spend_roles", [])).is_equal(["morale"])
	assert_str(str(rb_plain.get("keep_spell", ""))).is_equal("")
	var rb_cause: Dictionary = _core.step_morale(_h, "banner", {"melee": false, "cause": "Spell Drain"}, [])
	assert_int(int(rb_cause["target"])).is_equal(4)
	assert_bool(bool(rb_cause["skip_great_banner"])).is_true()
	assert_array(rb_cause.get("spend_roles", [])).is_equal(["morale"])
	assert_str(str(rb_cause.get("keep_spell", ""))).is_equal("Great Banner")
	assert_str(str(_core.step_morale(_h, "banner", {}, [[7]])["step"])).is_equal("refused")
	_core.release(_h)
	assert_int(int(_core.live_handles())).is_equal(0)


func test_step_morale_handles_fearless_no_retreat_and_use_hero_flag() -> void:
	var f := _unit(2, 0.0, "fearless", 5, 2, ["Fearless"])
	var nr := _unit(2, 6.0, "noretreat", 5, 3, ["No Retreat"])
	var host := _unit(1, -6.0, "host", 5, 2, [])
	var hero := _unit(1, -5.0, "hero", 3, 1, ["Hero"])
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	_h = _capture({"fearless": f, "noretreat": nr, "host": host, "hero": hero})

	var rf1: Dictionary = _core.step_morale(_h, "fearless", {}, [[2]])
	assert_str(str(rf1["step"])).is_equal("need_roll")
	assert_str(str(rf1["kind"])).is_equal("fearless")
	assert_array(rf1.get("spend_roles", [])).is_empty()
	assert_str(str(rf1.get("keep_spell", ""))).is_equal("")
	var rf2: Dictionary = _core.step_morale(_h, "fearless", {}, [[2], [5]])
	assert_str(str(rf2["outcome"])).is_equal("passed")

	var rnr1: Dictionary = _core.step_morale(_h, "noretreat", {}, [[2]])
	assert_str(str(rnr1["kind"])).is_equal("no_retreat")
	assert_array(rnr1.get("spend_roles", [])).is_empty()
	assert_str(str(rnr1.get("keep_spell", ""))).is_equal("")
	assert_int(int(rnr1["faces"])).is_equal(3)
	var rnr2: Dictionary = _core.step_morale(_h, "noretreat", {}, [[2], [1, 2, 5]])
	assert_str(str(rnr2["outcome"])).is_equal("passed")
	assert_int(int(rnr2["self_wounds"])).is_equal(2)

	var rh_yes: Dictionary = _core.step_morale(_h, "host", {"use_hero": true}, [])
	assert_int(int(rh_yes["target"])).is_equal(3)
	var rh_no: Dictionary = _core.step_morale(_h, "host", {"use_hero": false}, [])
	assert_int(int(rh_no["target"])).is_equal(5)

	assert_str(str(_core.step_morale(999999, "host", {}, [])["step"])).is_equal("refused")
	assert_str(str(_core.step_morale(_h, "missing", {}, [])["step"])).is_equal("refused")
	_core.release(_h)
	assert_int(int(_core.live_handles())).is_equal(0)


## The number on the board, the seed that crosses the binding and the rule name must agree.
func _check_capture(host: GameUnit, hero: GameUnit, epoch: int, bonus: int, source: String) -> void:
	var previous := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var h := _capture({"host": host, "hero": hero})
	var seed_read: int = _core.plain_of(h)["units"]["host"]["morale_bonus"]
	var live := SoloController.morale_bonus_named_of(host)
	var input := AiEv._facts_view(host)
	var opts := {"use_hero": false, "over_in": 10.0, "rules_epoch": epoch}
	var roll: Dictionary = _core.step_morale(h, "host", opts, [])
	var result: Dictionary = _core.step_morale(h, "host", opts, [[2]])
	_core.release(h)
	AiActRecorder.rules_epoch = previous
	assert_int(seed_read).is_equal(bonus)
	assert_dict(live).is_equal({"bonus": bonus, "name": source})
	assert_int(int(roll["target"])).is_equal(maxi(2, 4 - bonus))
	assert_str(result["outcome"]).is_equal("passed" if bonus >= 2 else "shaken")
	assert_bool(_core.has_method("captured_morale")).override_failure_message("missing captured_morale").is_true()
	if _core.has_method("captured_morale"):
		assert_dict(_core.captured_morale(input, epoch)).is_equal(live)


func test_captured_morale_preserves_ties_and_recounts_living_carriers_after_loss() -> void:
	var host := _unit(1, 0.0, "host", 4, 2, ["Valiant", "Banner"])
	var hero := _unit(1, 1.5, "hero", 4, 1, ["Hero", "Bravery Aura", "Bravery"])
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	_check_capture(host, hero, 72, 1, "Banner")
	_check_capture(host, hero, 73, 2, "Banner + Bravery Aura")
	host.unit_properties["special_rules"] = ["Valiant"]
	_check_capture(host, hero, 73, 2, "Valiant + Bravery Aura")
	host.models[1].is_alive = false
	_check_capture(host, hero, 73, 1, "Bravery Aura")
	hero.unit_properties["item_grants"] = {"order": ["Morale(2)"]}
	_check_capture(host, hero, 73, 3, "Bravery Aura")
	hero.models[0].is_alive = false
	_check_capture(host, hero, 73, 1, "Valiant")


class MoraleProbe:
	func captured_morale(view: Dictionary, epoch: int) -> Dictionary:
		return {"bonus": 3 if epoch == 73 and view.alive == 2 else 0, "name": "Bravery Aura"}


func test_the_capture_and_live_label_take_the_same_core_answer() -> void:
	var host := _unit(1, 0.0, "host", 4, 2)
	var previous := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 73
	var script: Script = load("res://scripts/solo/solo_controller.gd")
	var real: Variant = script.get("_morale_core")
	script.set("_morale_core", MoraleProbe.new())
	var answer := SoloController.morale_bonus_named_of(host)
	var h := _capture({"host": host})
	var seed_read: int = _core.plain_of(h)["units"]["host"]["morale_bonus"]
	_core.release(h)
	script.set("_morale_core", real)
	AiActRecorder.rules_epoch = previous
	assert_int(seed_read).is_equal(3)
	assert_dict(answer).is_equal({"bonus": 3, "name": "Bravery Aura"})
	assert_dict(SoloController.morale_bonus_named_of(null)).is_equal({"bonus": 0, "name": "Banner"})
