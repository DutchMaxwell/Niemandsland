extends GdUnitTestSuite
## DOOR-I parity witness: the table's Indirect reads as they stood on main before the door, FROZEN verbatim below (only
## renamed `frozen_*`; main.gd's `_solo_mods_of_chain` read through `SoloHarness.chain_spell_records`), against the rules
## core's answers the door asks: `CoreActivation.indirect_waives` (`NmlCore.indirect_board` on the reach board) for the
## weapon waiver, `CoreActivation.indirect_granted` (`AiSpell.mods_for` + `NmlCore.spell_granted_rules`) for the spell
## grants. Domain: every (system, faction) of the five mechanics maps whose book prints an Indirect-family rule (plus two
## plain factions and an unknown one) x no rule / "Indirect when Shooting" / each such rule, on the unit and on a joined
## hero, through the import's aura pass x six weapon loadouts x held/moved x the unit alone / with its joined heroes,
## built and compared 30 specs at a time; the grants: eight grant names x four beneficiaries x four scopes x once.
## Two named differences are expected, both shapes no data carries (the army-book unit corpus, 10926 weapons, has no
## Indirect weapon with Strafing or with 0 attacks; no spells/rules map entry grants Indirect with scope "charging"):
## B - an Indirect weapon that also strafes, or has no attacks: the table waived sight, the core's shooting list holds no
##     such weapon (it fires only through the move-through trigger / rolls nothing), so the core says no;
## C - a "charging"-scoped Indirect grant on a shot: two table twins said yes (granted_indirect_of,
##     grants_indirect_to_attackers), main.gd's said no; the core reads it as main.gd did (it does not apply to a shot).
## Any other difference turns this red. RED by hand: change one frozen line (e.g. drop the unit-level grant half of
## `frozen_has_indirect_ranged`) or the core.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const OUT_OF_DATA_WEAPONS := ["strafing_indirect", "zero_attacks_indirect"]

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


var _n := 0


func _unit(pid: int, sys: String, fac: String, rules: Array, weapons: Array) -> GameUnit:
	_n += 1
	var u := E2EBoot.make_unit(_main, pid, "sw%d" % _n, [Vector3(float(_n % 40) * 0.2, 0, float(_n / 40) * 0.2)])
	(u.models[0] as ModelInstance).model_index = 0
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for wd in weapons:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = str(wd["name"])
		w.range_value = int(wd["range"])
		w.attacks = int(wd.get("attacks", 2))
		w.count = 1
		for r in (wd.get("rules", []) as Array):
			w.special_rules.append(str(r))
		ws.append(w)
	var src := OPRApiClient.OPRUnit.new()
	src.weapons = ws
	u.source_type = "opr"
	u.source_data = src
	u.unit_properties["game_system"] = sys
	u.unit_properties["faction_folder"] = fac
	u.unit_properties["special_rules"] = rules
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


const WEAPONS := {
	"indirect": [{"name": "Mortar", "range": 30, "rules": ["Indirect"]}],
	"plain": [{"name": "Rifle", "range": 24, "rules": []}],
	"melee_indirect": [{"name": "Claw", "range": 0, "rules": ["Indirect"]}],
	"strafing_indirect": [{"name": "Bomb", "range": 12, "rules": ["Indirect", "Strafing"]}],
	"zero_attacks_indirect": [{"name": "Dud", "range": 24, "attacks": 0, "rules": ["Indirect"]}],
	"mixed": [{"name": "Rifle", "range": 24, "rules": []}, {"name": "Mortar", "range": 30, "rules": ["Indirect(1)"]}],
}


## The specs: [system, faction, loadout, rules].
func _specs() -> Array:
	var specs: Array = []
	for sys in ["gf", "gff", "aof", "aofs", "aofr"]:
		var path := "res://assets/solo/rules_mechanics_%s.json" % sys
		if not FileAccess.file_exists(path):
			continue
		var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		var facs: Dictionary = d.get("factions", {})
		var fac_list: Array = []
		for fac in facs:
			for rn in (facs[fac] as Dictionary):
				var e: Variant = facs[fac][rn]
				if "Indirect" in str(rn) or (e is Dictionary and str(e.get("primitive", "")) == "Indirect"):
					if not fac_list.has(fac):
						fac_list.append(fac)
		fac_list.append_array(facs.keys().slice(0, 2))
		fac_list.append("not_a_faction")
		for fac in fac_list:
			var rule_sets: Array = [[], ["Indirect when Shooting"]]
			if facs.has(fac):
				for rn in (facs[fac] as Dictionary):
					var e: Variant = facs[fac][rn]
					if "Indirect" in str(rn) or (e is Dictionary and str(e.get("primitive", "")) == "Indirect"):
						rule_sets.append([str(rn)])
			for rules in rule_sets:
				for wk in WEAPONS:
					specs.append([sys, fac, wk, rules])
				for wk in ["plain+hero_indirect", "indirect+hero_rules", "plain+hero_rules"]:
					specs.append([sys, fac, wk, rules])
	return specs


## One spec on the table, its auras handed out as the army import does: [unit, loadout, rules].
func _build(spec: Array) -> Array:
	var sys: String = spec[0]
	var fac: String = spec[1]
	var wk: String = spec[2]
	var rules: Array = spec[3]
	var host: GameUnit
	if wk.contains("+"):
		# plain host + the mortar hero (both carry the rules), Indirect host + a plain hero carrying them, or a plain
		# host + a plain hero carrying them (the hero's own grant)
		var host_rules: Array = rules if wk == "plain+hero_indirect" else []
		host = _unit(1, sys, fac, host_rules, WEAPONS["indirect" if wk == "indirect+hero_rules" else "plain"])
		var hero := _unit(1, sys, fac, ["Hero"] + rules, WEAPONS["indirect" if wk == "plain+hero_indirect" else "plain"])
		EquipmentDistributor.attach_hero_to_unit(hero, host)
	else:
		host = _unit(1 + (_n % 2), sys, fac, rules, WEAPONS[wk])
	OPRArmyManager.expand_auras_of([host.source_data], {host.source_data: host})
	return [host, wk, rules]


func _drop(u: GameUnit) -> void:
	var gone: Array = [u]
	gone.append_array(u.get_attached_heroes())
	for g in gone:
		_main.opr_army_manager.game_units.erase((g as GameUnit).unit_id)
		for m in (g as GameUnit).models:
			if (m as ModelInstance).node != null:
				(m as ModelInstance).node.queue_free()


func test_the_core_answers_every_indirect_read_as_the_frozen_table_did() -> void:
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	var sc: SoloController = _main.solo_controller
	var specs := _specs()
	var calls := 0
	var positives := 0
	var pinned_b := 0
	var other: Array = []
	var batch: Array = []
	for bi in range(0, specs.size(), 30):
		for c in batch:
			_drop(c[0])
		batch = []
		for spec in specs.slice(bi, bi + 30):
			batch.append(_build(spec))
		for c in batch:
			var u: GameUnit = c[0]
			for held in [true, false]:
				for chain in [true, false]:
					var weapons: Array = SoloHarness.all_weapons(_main, u) if chain else sc._unit_weapons(u)
					var t: bool = frozen_has_indirect_ranged(weapons, u) and frozen_indirect_ignores_los(u, held)
					var core: bool = CoreActivation.indirect_waives(sc, u, held, chain)
					calls += 1
					positives += int(t)
					if t == core:
						continue
					var line := "%s/%s %s rules=%s held=%s chain=%s table=%s core=%s" % [u.unit_properties["game_system"],
						u.unit_properties["faction_folder"], c[1], str(c[2]), held, chain, t, core]
					if t and not core and OUT_OF_DATA_WEAPONS.has(c[1]):
						pinned_b += 1
					else:
						other.append(line)
	print("INDIRECT-WITNESS weapon specs=%d calls=%d table_true=%d pinned_B=%d other=%d" % [
		specs.size(), calls, positives, pinned_b, other.size()])
	assert_int(calls).is_greater(4000)
	assert_int(positives).is_greater(1000)
	assert_int(pinned_b).override_failure_message("B: the out-of-data weapons stay a named difference").is_greater(0)
	assert_array(other).override_failure_message("unexpected weapon-waiver differences: %s" % str(other.slice(0, 8))) \
		.is_empty()


func test_the_core_answers_every_indirect_grant_as_the_frozen_table_did() -> void:
	var grants: Array = ["Indirect", "Indirect when Shooting", "Indirect(1)", " Indirect ", "Ignores Cover", "Indirect Fire",
		"Indirect when Shooting (Aura)", ""]
	var calls := 0
	var positives := 0
	var pinned_c := 0
	var other: Array = []
	for g in grants:
		for ben in ["", "self", "attackers", "allies"]:
			for scope in ["", "shooting", "melee", "charging"]:
				for once in [true, false]:
					var rec := {"spell": "Witness", "grants_rule": g, "beneficiary": ben, "scope": scope, "once": once}
					var a := _unit(1, "gf", "robot_legions", [], WEAPONS["plain"])
					var t := _unit(2, "gf", "robot_legions", [], WEAPONS["plain"])
					a.unit_properties["spell_records"] = [rec]
					t.unit_properties["spell_records"] = [rec]
					SoloHarness.set_spell_mods(_main, t, [rec])
					var own_c: bool = CoreActivation.indirect_granted(a, null)
					var vs_c: bool = CoreActivation.indirect_granted(null, t)
					for row in [["own", frozen_granted_indirect_of(a), own_c],
							["vs_solo", frozen_grants_indirect_to_attackers(t), vs_c],
							["vs_main", frozen_solo_target_grants_indirect(t), vs_c]]:
						calls += 1
						positives += int(row[1])
						if row[1] == row[2]:
							continue
						if scope == "charging" and row[1] and not row[2] and row[0] != "vs_main":
							pinned_c += 1
						else:
							other.append("%s rule='%s' ben='%s' scope='%s' once=%s table=%s core=%s" % [
								row[0], g, ben, scope, once, row[1], row[2]])
					SoloHarness.set_spell_mods(_main, t, [])
	print("INDIRECT-WITNESS grant calls=%d table_true=%d pinned_C=%d other=%d" % [calls, positives, pinned_c, other.size()])
	assert_int(positives).is_greater(50)
	# 5 grant names whose base is Indirect x (3 own beneficiaries + the attackers one) x once / not
	assert_int(pinned_c).override_failure_message("C: the charging-scoped grants stay a named difference").is_equal(40)
	assert_array(other).override_failure_message("unexpected grant differences: %s" % str(other.slice(0, 8))).is_empty()


# ===== FROZEN table code (main before DOOR-I, after the unit-level Indirect fix), verbatim but for the names =====

static func frozen_has_indirect_ranged(weapons: Array, unit: GameUnit = null) -> bool:
	for w in weapons:
		var rng_in: int = int((w as Object).range_value) if (w is Object and (w as Object).get("range_value") != null) else 0
		if rng_in <= 0:
			continue
		var rules: Array = (w as Object).special_rules if (w is Object and (w as Object).get("special_rules") != null) else []
		for r in rules:
			if GameUnit.rule_name_matches(str(r), "Indirect"):
				return true
	if unit == null:
		return false
	var members: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		members = members + unit.get_attached_heroes()
	for m in members:
		var gu := m as GameUnit
		if gu == null or not (gu.source_data is OPRApiClient.OPRUnit) \
				or not RulesRegistry.unit_rule_active(gu, "Indirect when Shooting"):
			continue
		for w in (gu.source_data as OPRApiClient.OPRUnit).weapons:
			if (w as OPRApiClient.OPRWeapon).range_value > 0 and weapons.has(w):
				return true
	return false


static func frozen_granted_indirect_of(unit: GameUnit) -> bool:
	if unit == null:
		return false
	for rd in (unit.unit_properties.get("spell_records", []) as Array):
		var rec := rd as Dictionary
		if str(rec.get("beneficiary", "")) == "attackers" or str(rec.get("scope", "")) == "melee":
			continue
		var base := RulesRegistry.base_rule_name(str(rec.get("grants_rule", "")))
		var cut := base.find(" when ")
		if cut >= 0:
			base = base.substr(0, cut)
		if base == "Indirect":
			return true
	return false


static func frozen_grants_indirect_to_attackers(target: GameUnit) -> bool:
	if target == null:
		return false
	for rd in (target.unit_properties.get("spell_records", []) as Array):
		var rec := rd as Dictionary
		if str(rec.get("beneficiary", "")) != "attackers" or str(rec.get("scope", "")) == "melee":
			continue
		var base := RulesRegistry.base_rule_name(str(rec.get("grants_rule", "")))
		var cut := base.find(" when ")
		if cut >= 0:
			base = base.substr(0, cut)
		if base == "Indirect":
			return true
	return false


static func frozen_indirect_ignores_los(unit: GameUnit, held: bool = true) -> bool:
	if unit == null:
		return true
	return bool(RulesRegistry.unit_param(unit, "Indirect", "ignores_los", true)) \
		and (held or not frozen_indirect_needs_hold(unit, "los_needs_hold"))


static func frozen_indirect_needs_hold(unit: GameUnit, key: String) -> bool:
	if AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36 or unit == null \
			or not bool(RulesRegistry.unit_param(unit, "Indirect", key, false)):
		return false
	for e in RulesRegistry.unit_rules_of_primitive(unit, "Indirect"):
		if ((e as Dictionary).get("params", {}) as Dictionary).get(key, true) == false:
			return false
	return true


func frozen_solo_target_grants_indirect(target: GameUnit) -> bool:
	if target == null:
		return false
	for rd in AiSpell.mods_for(SoloHarness.chain_spell_records(_main, target), "grant_vs", false):
		if str((rd as Dictionary).get("beneficiary", "")) != "attackers":
			continue
		var base := RulesRegistry.base_rule_name(str((rd as Dictionary).get("grants_rule", "")))
		var cut := base.find(" when ")
		if cut >= 0:
			base = base.substr(0, cut)
		if base == "Indirect":
			return true
	return false
