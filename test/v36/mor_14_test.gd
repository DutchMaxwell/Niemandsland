extends GdUnitTestSuite
## Rules 3.6 row MOR-14 (lead ruling D-SPELL-LOS): a spell needs line of sight only when its own entry
## carries `needs_los: true`; everything else reaches a target in range even when nobody can see it.
## Rules 3.5 (the frozen EPOCH_72 leg) still required sight for every spell — the `_at_epoch_72`
## controls below pin that, read through the real engine's live seam (the twin's version of these three
## rules is the core's: core/nml-core/src/tests/sim/v36_mor_14.rs).

const IN2M := 0.0254

var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests: restore


func _unit(pid: int, uid: String, positions: Array, rules: Array = [],
		faction: String = "", tokens: int = 0) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4,
		"special_rules": rules, "faction_folder": faction, "game_system": "gf"}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		m.wounds_current = 1
		m.wounds_max = 1
		m.unit = u
		var n: Node3D = auto_free(Node3D.new())
		add_child(n)
		n.global_position = p
		m.node = n
		u.models.append(m)
	u.casts_current = tokens
	u.casts_per_round = tokens
	return u


## The real-engine fixture: the SoloController fixture style, P1 caster vs P2 enemy 3" away, with a
## sight checker that answers "no" for every pair.
func _solo_hidden() -> Dictionary:
	var caster := _unit(1, "caster", [Vector3.ZERO])
	var foe := _unit(2, "foe", [Vector3(3.0 * IN2M, 0, 0)])
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {caster.unit_id: caster, foe.unit_id: foe}
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	solo.unit_los_checker = func(_a: GameUnit, _b: GameUnit) -> bool: return false
	return {"solo": solo, "caster": caster}


func _candidate_ids(table: Dictionary, entry: Dictionary) -> Array:
	var ids: Array = []
	for c in (table["solo"] as SoloController).spell_candidates(
			table["caster"] as GameUnit, entry, 1, 2):
		ids.append((c as GameUnit).unit_id)
	return ids


# --- the real engine (SoloController.spell_candidates) ----------------------------------------

func test_a_spell_without_the_clause_targets_a_hidden_unit_at_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var entry := SpellsRegistry.entry_for("gf", "dao_union", "Deadly Surge")
	assert_array(_candidate_ids(_solo_hidden(), entry)).contains(["foe"])


func test_a_spell_with_the_clause_refuses_a_hidden_unit_at_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var entry := SpellsRegistry.entry_for("gf", "alien_hives", "Hive Shriek")
	assert_array(_candidate_ids(_solo_hidden(), entry)).not_contains(["foe"])


func test_every_spell_needs_sight_at_epoch_72() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	var entry := SpellsRegistry.entry_for("gf", "dao_union", "Deadly Surge")
	assert_array(_candidate_ids(_solo_hidden(), entry)).not_contains(["foe"])


## Both seats use spell_candidates before the human picks or the AI ranks. Only the joined
## hero puts the host at the relay's exact reach. A Shaken relay still supplies a table origin.
func test_table_target_order_and_sight_match_each_seat(own: int, test_parameters := [[1], [2]]) -> void:
	var caster := _unit(own, "caster", [Vector3.ZERO])
	var relay := _unit(own, "relay", [Vector3(0.25, 0, 0)], ["Spell Conduit"], "high_elf_fleets")
	relay.is_shaken = true
	var host := _unit(3 - own, "host", [Vector3(0.85, 0, 0)])
	var hero := _unit(3 - own, "hero", [Vector3(0.5, 0, 0)], ["Hero"])
	host.unit_properties.attached_heroes = [hero]
	hero.unit_properties.attached_to = host
	var hidden := _unit(3 - own, "hidden", [Vector3(0.125, 0, 0)])
	var near := _unit(3 - own, "near", [Vector3(-0.25, 0, 0)])
	var units := [host, caster, hero, hidden, relay, near]
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var rows := []
	for u: GameUnit in units:
		army.game_units[u.unit_id] = u
		rows.append({"side": u.unit_properties.player_id, "bases": CoreActivation._contact_rows(u, {}),
			"alive": not u.is_destroyed(), "reserve": SoloController.unit_in_reserve(u), "attached": u.is_attached()})
	rows[4].conduit_in = 12.0
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	var calls := []
	solo.unit_los_checker = func(a: GameUnit, b: GameUnit) -> bool:
		calls.append([a.unit_id, b.unit_id, CoreActivation.melee_gap_in(a, b)])
		return b != hidden
	var sight := func(a: int, b: int) -> bool: return solo.unit_los_checker.call(units[a], units[b])
	var request := {"caster": 1, "own": own, "other": 3 - own, "range_in": CoreActivation.melee_gap_in(relay, host)}
	for epoch in [72, 73]:
		AiActRecorder.rules_epoch = epoch
		request.epoch = epoch
		for needs in [false, true]:
			request.needs_los = needs
			calls.clear()
			var live := solo.spell_candidates(caster, request, own, 3 - own).map(func(u): return u.unit_id)
			var expected := calls.duplicate()
			calls.clear()
			var ids: PackedInt64Array = CoreActivation.rules_core().table_spell_targets(rows, request, sight)
			assert_array(Array(ids).map(func(i): return units[i].unit_id)).is_equal(live)
			assert_array(calls).is_equal(expected)
			assert_array(live).is_equal(["host", "hidden", "near"] if epoch == 73 and not needs else ["host", "near"])
	hero.unit_properties.erase("attached_to")
	host.unit_properties.erase("attached_heroes")
