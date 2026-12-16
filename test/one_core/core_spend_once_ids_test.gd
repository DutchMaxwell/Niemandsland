extends GdUnitTestSuite
## Prove-only: core spend_once_ids mirrors the live table selection and host chain.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, pos: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [pos])
	u.unit_properties["special_rules"] = []
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _rec(spell: String, extra: Dictionary = {}) -> Dictionary:
	return {"spell": spell, "duration": "once", "scope": "", "beneficiary": ""}.merged(extra, true)


func _names(rs: Array) -> Array:
	return rs.map(func(r: Dictionary) -> String: return str(r.get("spell", "")))


func _lines(unit: GameUnit, records: Array, ids: PackedInt64Array, epoch: int) -> Array:
	var out: Array = []
	var said: Dictionary = {}
	for id in ids:
		var rd: Dictionary = records[int(id)]
		var spell := str(rd.get("spell", ""))
		if said.has(spell):
			continue
		said[spell] = true
		var regen: bool = epoch >= AiActRecorder.EPOCH_73_V36 \
			and str(rd.get("duration", "")) == "once" \
			and RulesRegistry.base_rule_name(str(rd.get("grants_rule", ""))) == "Regeneration"
		if regen:
			out.append("Regeneration Buff: %s's Regeneration is spent by a wounding exchange" % unit.get_name())
		else:
			out.append("\"%s\" on %s is consumed (applies once)" % [spell, unit.get_name()])
	return out


func _row(unit: GameUnit, records: Array, roles: Array, melee: bool, keep_spell: String,
		attacking: bool, only: Array, epoch: int) -> void:
	AiActRecorder.rules_epoch = epoch
	SoloHarness.set_spell_mods(_main, unit, records)
	var ids: PackedInt64Array = CoreActivation.rules_core().spend_once_ids(
		records, roles, melee, keep_spell, attacking, only, epoch)
	var left: Array = []
	for i in records.size():
		if not ids.has(i):
			left.append(str((records[i] as Dictionary).get("spell", "")))
	var lines := _lines(unit, records, ids, epoch)
	var live: Array = []
	var tap := func(e: Dictionary) -> void: live.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	SoloHarness.spend_once_mods(_main, unit, roles, melee, keep_spell, attacking, only)
	_main.battle_log.entry_added.disconnect(tap)
	var said: Array = live.filter(func(l: String) -> bool:
		return l.contains("consumed (applies once)") or l.contains("Regeneration is spent"))
	assert_array(_names(SoloHarness.spell_mods_of(_main, unit))) \
		.override_failure_message("left for %s" % str(_names(records))).is_equal(left)
	assert_array(said).override_failure_message("spent order").is_equal(lines)


func test_spend_once_ids_match_the_live_table_selection() -> void:
	var unit := _unit(1, "Carrier", Vector3.ZERO)
	var rows := [
		_rec("Aid", {"grants_rule": "Furious"}),
		_rec("Fury", {"hit_mod": 1, "grants_rule": "Furious"}),
		_rec("Shot", {"hit_mod": 1, "scope": "shooting"}),
		_rec("Melee", {"hit_mod": 1, "scope": "melee"}),
	]
	_row(unit, rows.duplicate(true), ["attacker_own", "grant"], true, "", false, [], 73)
	_row(unit, rows.duplicate(true), ["attacker_own"], false, "", false, [], 73)
	_row(unit, rows.duplicate(true), ["grant"], false, "Aid", false, [], 73)
	var only := rows.duplicate(true)
	_row(unit, only, ["attacker_own", "grant"], true, "", false, [only[0]], 73)
	var defense := [
		_rec("Dome", {"grants_rule": "Evasive"}),
		_rec("Ward", {"grants_rule": "Melee Evasion"}),
		_rec("Regen Unused", {"grants_rule": "Regeneration", "used": false}),
		_rec("Regen Used", {"grants_rule": "Regeneration", "used": true}),
	]
	_row(unit, defense.duplicate(true), ["grant"], false, "", true, [], 73)
	_row(unit, defense.duplicate(true), ["grant"], false, "", false, [], 73)
	_row(unit, defense.duplicate(true), ["grant"], false, "", false, [], 72)
	var host := _unit(2, "Host", Vector3.ZERO)
	var member := _unit(1, "Hero", Vector3(0, 0, 0.2))
	member.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [member]
	var mem := [_rec("Hero Cast", {"casting_mod": 1}), _rec("Keep", {"morale_mod": 1})]
	var hrec := [_rec("Host Cast", {"casting_mod": -1}), _rec("Banner", {"morale_mod": 1})]
	AiActRecorder.rules_epoch = 73
	SoloHarness.set_spell_mods(_main, member, mem)
	SoloHarness.set_spell_mods(_main, host, hrec)
	var core := CoreActivation.rules_core()
	assert_array(Array(core.spend_once_ids(mem, ["casting"], false, "", false, [], 73))).is_equal([0])
	assert_array(Array(core.spend_once_ids(hrec, ["casting"], false, "", false, [], 73))).is_equal([0])
	var live: Array = []
	var tap := func(e: Dictionary) -> void: live.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	SoloHarness.spend_once_kind(_main, member, ["casting"])
	_main.battle_log.entry_added.disconnect(tap)
	assert_array(_names(SoloHarness.spell_mods_of(_main, member))).is_equal(["Keep"])
	assert_array(_names(SoloHarness.spell_mods_of(_main, host))).is_equal(["Banner"])
	assert_array(live.filter(func(l: String) -> bool: return l.contains("consumed (applies once)"))) \
		.is_equal(["\"Hero Cast\" on %s is consumed (applies once)" % member.get_name(),
			"\"Host Cast\" on %s is consumed (applies once)" % host.get_name()])
