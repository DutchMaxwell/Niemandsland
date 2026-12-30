extends GdUnitTestSuite
## Task 171 part 1: a living joined Hero is the unit on every player-facing door.

const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const SlicePin := preload("res://test/one_core/slice_pin.gd")
const TEMPEST := {"name": "Electric Tempest", "threshold": 2, "range_in": 12, "needs_los": false,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 1, "weapon_rules": ["AP(4)"]}}

var _t: SkirmishTable

func after_test() -> void:
	SlicePin.release()
	if _t != null:
		var saved: int = _t._epoch_before
		_t.teardown()
		AiActRecorder.rules_epoch = saved
	_t = null

func _attach(host: GameUnit, hero: GameUnit) -> void:
	EquipmentDistributor.attach_hero_to_unit(hero, host)

func _kill_own(u: GameUnit) -> void:
	for m in u.models:
		(m as ModelInstance).is_alive = false

func _has(needle: String) -> bool:
	return _t.lines.any(func(l: Variant) -> bool: return str(l).contains(needle))


func _lone(sys: String, player: int, name: String, x: float, z: float, host_rules: Array = []) -> GameUnit:
	var host := _t.unit(sys, player, name, 1, 1, x, z, {}, host_rules)
	var hero := _t.unit(sys, player, name + " Hero", 1, 1, x, z + 2.0, {}, ["Hero"])
	_attach(host, hero)
	_kill_own(host)
	return host

func test_coordinate_gate_and_candidates() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var bearer := _t.unit("gf", 2, "Bearer", 1, 1, 0.0, 0.0, {}, ["Coordinate"])
	var hero := _t.unit("gf", 2, "Bearer Hero", 1, 1, 0.0, 2.0, {}, ["Hero"])
	for u: GameUnit in [bearer, hero]:
		u.unit_properties["faction_folder"] = "human_defense_force"
	_attach(bearer, hero)
	var receiver := _t.unit("gf", 2, "Receiver", 1, 1, 5.0, 0.0)
	_t.unit("gf", 1, "Foe", 1, 1, 14.0, 0.0)
	bearer.activate(1)
	_kill_own(bearer)
	# GF Human Defense Force v3.6.1, Coordinate: only a living carrier hands off, so the rule of the dead squad gives nothing.
	await _t.main._solo_try_coordinate_ai(bearer)
	assert_bool(receiver.is_activated).is_false()
	hero.unit_properties["special_rules"] = ["Hero", "Coordinate"]
	assert_bool(_t.main.solo_controller.coordinate_candidates(bearer).has(receiver)).is_true()
	await _t.main._solo_try_coordinate_ai(bearer)
	assert_bool(receiver.is_activated).is_true()

# The same p.: a unit that was itself handed the turn hands it no further, whichever of its names ends.
func test_a_lone_hero_handed_the_turn_hands_it_no_further() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var bearer := _t.unit("gf", 2, "Bearer", 1, 1, 0.0, 0.0, {}, ["Coordinate"])
	var host := _lone("gf", 2, "Host", 8.0, 0.0)
	var third := _t.unit("gf", 2, "Third", 1, 1, 17.0, 0.0)   # out of the bearer's reach, inside the Hero's
	var hero: GameUnit = host.get_attached_heroes()[0]
	hero.unit_properties["special_rules"] = ["Hero", "Coordinate"]
	for u: GameUnit in [bearer, host, hero]:
		u.unit_properties["faction_folder"] = "human_defense_force"
	_t.unit("gf", 1, "Foe", 1, 1, 30.0, 0.0)
	bearer.activate(1)
	await _t.coordinate_ai(bearer)
	assert_bool(hero.is_activated).override_failure_message("\n".join(_t.lines)).is_true()
	# The search reads the mark from each member's own row, so the Hero's row carries what the joined unit holds.
	for u: GameUnit in [host, hero]:
		assert_bool(AiActRecorder._ledger_of(u).get("activated_via_coordinate", false)).override_failure_message(u.get_name()).is_true()
	await _t.coordinate_ai(host)
	assert_bool(third.is_activated).override_failure_message("\n".join(_t.lines)).is_false()

func test_human_auto_charge_list_has_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var attacker := _t.unit("gf", 1, "Attacker", 1, 1, 0.0, 0.0,
		{"name": "CCW", "range_in": 0, "attacks": 1, "count": 1, "rules": []})
	var host := _lone("gf", 2, "Host", 6.0, 0.0)
	await _t.main.core_activation_start(attacker)
	await _t.main.solo_begin_auto(attacker, AiDecision.Action.CHARGE)
	assert_bool((_t.main._solo_target_mode.get("auto_valid", []) as Array).has(host)).is_true()

func test_cast_after_dangerous_test_asks_the_casters_own_models() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var caster := _t.unit("gf", 1, "Seer", 1, 1, 0.0, 0.0, {}, ["Caster(2)"])
	caster.unit_properties["faction_folder"] = "human_inquisition"
	caster.casts_current = 2
	var captain := _t.unit("gf", 1, "Captain", 1, 3, 0.0, 2.0, {}, ["Hero"])
	_attach(caster, captain)
	var target := _lone("gf", 2, "Foe", 8.0, 0.0)
	var painted := Harness._paint_cover(_t.main, caster, _t.main.terrain_overlay.TerrainType.DANGEROUS)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 6, 6, 6, 6])).is_true()
	assert_bool(await _t.start(caster)).is_true()
	await _t.main._run_human_cast_core(caster, caster, TEMPEST, [target])
	Harness._unpaint_cover(_t.main, painted)
	assert_bool(_has("Seer fell in Dangerous terrain before the cast: no spell, no token spent")).is_true()
	assert_bool(_has("cast roll ")).is_false()
	assert_int(caster.casts_current).is_equal(2)


func test_a_hero_caster_casts_while_the_host_own_models_are_dead() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var host := _t.unit("gf", 1, "Host", 1, 1, 0.0, 0.0)
	var hero := _t.unit("gf", 1, "Captain", 1, 1, 0.0, 2.0, {}, ["Hero", "Caster(2)"])
	hero.unit_properties["faction_folder"] = "human_inquisition"
	hero.casts_current = 2
	_attach(host, hero)
	_kill_own(host)
	var target := _t.unit("gf", 2, "Foe", 1, 1, 8.0, 0.0)
	assert_bool(await _t.start(host)).is_true()
	CoreActivation._sessions[host.unit_id]["transcript"].append({"t": "paid", "dangerous": true})
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 6, 6])).is_true()
	await _t.main._run_human_cast_core(host, hero, TEMPEST, [target])
	var why := "\n".join(_t.lines)
	assert_bool(_has("fell in Dangerous terrain before the cast")).override_failure_message(why).is_false()
	assert_bool(_has("cast roll ")).override_failure_message(why).is_true()
	assert_int(hero.casts_current).override_failure_message(why).is_less(2)

func test_cast_targets_keep_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var target := _lone("gf", 2, "Foe", 6.0, 0.0)
	var kept: Array = CoreActivation._cast_targets({"targets": [target]})
	assert_bool(kept.has(target)).is_true()

func test_spell_token_lands_on_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var target := _lone("gf", 2, "Target", 8.0, 0.0)
	_t.main._solo_place_spell_tokens("Aura Mark", [target], {"kind": "buff", "grants_rule": "Aura"})
	assert_bool(target.unit_properties.has("spell_records")).is_true()

func test_cast_line_without_a_caster_key_is_a_fault_and_opens_nothing() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _lone("gf", 1, "Caster", 0.0, 0.0)
	var hero := host.get_attached_heroes()[0] as GameUnit
	var report := {"casts": [{"caster": hero, "caster_unit": host, "name": "Mend", "spell": {}, "targets": []}]}
	var cx := CoreActivation.cast_context(_t.main, report)
	await CoreActivation._cast_line(_t.main, host, cx,
		{"rule": "cast", "text": "%s: cast roll 4" % hero.get_name()})
	assert_bool((cx["cur"] as Dictionary).is_empty()).is_true()
	assert_array(cx["taken"]).is_empty()
	assert_bool(_has("Cast line has no caster")).override_failure_message(
		"the fault names the missing caster: %s" % [str(_t.lines)]).is_true()


func test_cast_line_naming_a_stranger_is_a_fault_and_opens_nothing() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _lone("gf", 1, "Caster", 0.0, 0.0)
	var hero := host.get_attached_heroes()[0] as GameUnit
	var report := {"casts": [{"caster": hero, "caster_unit": host, "name": "Mend", "spell": {}, "targets": []}]}
	var cx := CoreActivation.cast_context(_t.main, report)
	await CoreActivation._cast_line(_t.main, host, cx,
		{"rule": "cast", "text": "%s: cast roll 4" % hero.get_name()}, host.unit_id)
	assert_bool((cx["cur"] as Dictionary).is_empty()).is_true()
	assert_array(cx["taken"]).is_empty()
	assert_bool(_has("Cast line names a caster outside the plan")).override_failure_message(
		"the fault names the stranger key: %s" % [str(_t.lines)]).is_true()


func test_cast_runner_keeps_a_living_hero_caster() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _lone("gf", 1, "Caster", 0.0, 0.0)
	var hero := host.get_attached_heroes()[0] as GameUnit
	var report := {"casts": [{"caster": hero, "caster_unit": host, "name": "Mend", "spell": {}, "targets": []}]}
	var cx := CoreActivation.cast_context(_t.main, report)
	await CoreActivation._cast_line(_t.main, host, cx,
		{"rule": "cast", "text": "%s: cast roll 4" % hero.get_name()}, hero.unit_id)
	assert_bool((cx["cur"] as Dictionary).is_empty()).is_false()
	assert_array(cx["taken"]).is_equal([0])

func test_ground_morale_keeps_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _t.unit("gf", 1, "Host", 2, 1, 0.0, 0.0)
	var hero := _t.unit("gf", 1, "Hero", 1, 1, 0.0, 2.0, {}, ["Hero"])
	_attach(host, hero)
	await _t.start(host)
	(host.models[0] as ModelInstance).is_alive = false
	(host.models[1] as ModelInstance).is_alive = false
	hero.models[0].wounds_current = 1
	CoreActivation._sessions[host.unit_id]["ground_before"] = [2, 2]
	var before_count := CoreActivation.wound_morale_core_runs
	await CoreActivation._ground_morale(_t.main, host)
	assert_int(CoreActivation.wound_morale_core_runs - before_count).is_greater(0)

func test_hero_morale_probe_keeps_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var host := _lone("gf", 1, "Host", 0.0, 0.0)
	assert_bool(CoreActivation.hero_morale_probes(_t.main, host).is_empty()).is_false()

func test_choice_probes_keep_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var attacker := _t.unit("gff", 1, "Breath", 1, 1, 0.0, 0.0, {}, ["Surprise Attack(1)"])
	attacker.unit_properties["faction_folder"] = "alien_hives"
	var target := _lone("gff", 2, "Foe", 8.0, 0.0)
	var surprise: Array = CoreActivation.surprise_alloc_probes(_t.main, attacker, [])
	assert_bool(surprise.any(func(id: Variant) -> bool: return str(id).ends_with(":%s:surprise" % target.unit_id))).is_true()
	var push: Array = CoreActivation._push_probes(_t.main, attacker)
	assert_bool(push.any(func(id: Variant) -> bool: return str(id).begins_with("push:%s:%s" % [attacker.unit_id, target.unit_id]))).is_true()

func test_surprise_bearer_asks_its_own_models() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var bearer := _t.unit("gff", 1, "Breath", 1, 1, 0.0, 0.0, {}, ["Breath Attack"])
	bearer.unit_properties["faction_folder"] = "alien_hives"
	var hero := _t.unit("gff", 1, "Attendant", 1, 1, 0.0, 2.0, {}, ["Hero"])
	_attach(bearer, hero)
	var target := _t.unit("gff", 2, "Foe", 1, 1, 8.0, 0.0)
	_kill_own(bearer)
	var probes: Array = CoreActivation.surprise_alloc_probes(_t.main, bearer, [])
	assert_bool(probes.any(func(id: Variant) -> bool: return str(id).contains(":%s:breath" % target.unit_id))).is_false()


func test_crossed_plain_sees_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var attacker := _t.unit("gf", 1, "Mover", 1, 1, 0.0, 0.0)
	var target := _lone("gf", 2, "Foe", 8.0, 0.0)
	SlicePin.narrow()
	var chords: Array = [[Vector3(0.0, 0.0, 2.0 * 0.0254), Vector3(16.0 * 0.0254, 0.0, 2.0 * 0.0254)]]
	assert_bool(CoreActivation.crossed_plain(_t.main, attacker, chords, false)).is_false()


func test_crossed_plain_epoch_198_keeps_host_only_bases() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var attacker := _t.unit("gf", 1, "Mover", 1, 1, 0.0, 0.0)
	var host := _t.unit("gf", 2, "Foe", 1, 1, 8.0, 0.0)
	var hero := _t.unit("gf", 2, "Foe Hero", 1, 1, 8.0, 2.0, {}, ["Hero"])
	_attach(host, hero)
	SlicePin.narrow()
	var chords: Array = [[Vector3(0.0, 0.0, 2.0 * 0.0254), Vector3(16.0 * 0.0254, 0.0, 2.0 * 0.0254)]]
	_t.need_epoch(198)
	assert_bool(CoreActivation.crossed_plain(_t.main, attacker, chords, false)).is_true()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS
	assert_bool(CoreActivation.crossed_plain(_t.main, attacker, chords, false)).is_false()


func test_cargo_units_keep_lone_hero_passenger() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var truck := _t.unit("gf", 1, "Truck", 1, 5, 0.0, 0.0, {}, ["Transport(6)"])
	var cargo := _lone("gf", 1, "Riders", 1.0, 0.0)
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(cargo, truck, true)).is_true()
	assert_bool(_t.main.opr_army_manager.cargo_units(truck).has(cargo)).is_true()


func test_a_transport_carries_in_its_own_model() -> void:
	_t = await SkirmishTable.boot(self, "H")
	var truck := _t.unit("gf", 1, "Truck", 1, 5, 0.0, 0.0, {}, ["Transport(6)"])
	var truck_hero := _t.unit("gf", 1, "Truck Hero", 1, 1, 0.0, 2.0, {}, ["Hero"])
	_attach(truck, truck_hero)
	var cargo := _t.unit("gf", 1, "Riders", 1, 1, 1.0, 0.0)
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(cargo, truck, true)).is_true()
	_kill_own(truck)
	var other := _t.unit("gf", 1, "Other Riders", 1, 1, 2.0, 0.0)
	assert_bool(bool(_t.main.opr_army_manager.can_embark(other, truck).get("ok", false))).is_false()
	assert_bool(_t.main.solo_controller._cargo_should_wait_for_ride(cargo)).is_false()
	_t.main.opr_army_manager._spill_destroyed_transport(truck)
	assert_bool(_t.main.opr_army_manager.transport_of(cargo) == null).is_true()

func test_split_second_needs_a_living_second_target() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var attacker := _t.unit("gf", 1, "Shooter", 2, 1, 0.0, 0.0)
	var hero := _t.unit("gf", 1, "Shooter Hero", 1, 1, 0.0, 2.0, {}, ["Hero"])
	_attach(attacker, hero)
	var first := _t.unit("gf", 2, "First", 1, 1, 6.0, 0.0)
	_lone("gf", 2, "Second", 16.0, 0.0)
	await _t.main.core_activation_start(attacker)
	assert_bool(_t.main._solo_split_second_ready(attacker, first)).is_true()

func test_drag_line_targets_include_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var shooter := _t.unit("gf", 1, "Shooter", 1, 1, 0.0, 0.0)
	var enemy := _lone("gf", 2, "Foe", 8.0, 0.0)
	assert_bool(_t.main.drag_line_targets(shooter).has(enemy)).is_true()

func test_reinforcement_refusal_keeps_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _t.unit("gf", 1, "Host", 1, 1, 0.0, 0.0, {}, ["Reinforcement"])
	var hero := _t.unit("gf", 1, "Hero", 1, 1, 0.0, 2.0, {}, ["Hero", "Reinforcement"])
	_attach(host, hero)
	_kill_own(host)
	assert_str(SoloController.reinforcement_refusal(host)).contains("neither Shaken nor destroyed")

func test_hero_dragged_alone_stamps_host_moved() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _t.unit("gf", 1, "Host", 1, 1, 0.0, 0.0)
	var hero := _t.unit("gf", 1, "Hero", 1, 1, 0.0, 2.0, {}, ["Hero"])
	_attach(host, hero)
	await _t.main._on_units_dropped([{"node": hero.models[0].node, "inches": 2.0}])
	assert_int(int(host.unit_properties.get("moved_round", -1))).is_equal(1)
	assert_int(int(host.unit_properties.get("act_moved_round", -1))).is_equal(1)

func test_coordinate_hold_keeps_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var bearer := _t.unit("gf", 2, "Bearer", 1, 1, 0.0, 0.0, {}, ["Coordinate"])
	var recv := _lone("gf", 2, "Receiver", 5.0, 0.0)
	_t.main._solo_coordinate_hold_id = recv.get_instance_id()
	_t.main._table_coordinate_bearer_id = bearer.get_instance_id()
	_t.main._solo_update_coordinate_hold()
	assert_int(_t.main._solo_coordinate_hold_id).is_not_equal(0)

func test_hotseat_rapid_ambush_list_keeps_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var carrier := _t.unit("gf", 1, "Carrier", 1, 1, 0.0, 0.0, {}, ["Rapid Ambush"])
	var hero := _t.unit("gf", 1, "Carrier Hero", 1, 1, 0.0, 2.0, {}, ["Hero"])
	_attach(carrier, hero)
	_kill_own(carrier)
	carrier.unit_properties["special_rules"] = ["Rapid Ambush"]
	carrier.unit_properties["ambush_reserve"] = true
	assert_bool(bool(SoloController.arrival_window_of(carrier, 1).get("now", false))).is_true()
	await _t.main._hotseat_rapid_ambush_round_one()
	assert_int(_t.count("Rapid Ambush: Carrier may arrive at the start of round 1")).is_equal(1)

func test_run_player_intent_after_dangerous_keeps_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _t.unit("gf", 1, "Charger", 1, 1, 0.0, 0.0)
	var hero := _t.unit("gf", 1, "Charger Hero", 1, 1, 0.0, 2.0, {}, ["Hero"])
	_attach(host, hero)
	_kill_own(host)
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 2.0, 0.0)
	foe.is_activated = true
	var block := _t.unit("gf", 1, "Marker", 1, 1, 0.0, 0.0)
	var painted: Dictionary = Harness._paint_cover(_t.main, block, _t.main.terrain_overlay.TerrainType.DANGEROUS)
	Harness._free_units(_t.main, [block])
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 6, 6, 6, 6])).is_true()
	await _t.main.core_activation_start(host)
	await SoloHarness.auto_verb(_t.main, host, AiDecision.Action.CHARGE, foe)
	Harness._unpaint_cover(_t.main, painted)
	assert_bool(CoreActivation.session_open(host.unit_id)).is_false()

func test_rapid_ambush_waiting_list_keeps_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var carrier := _t.unit("gf", 2, "Carrier", 1, 1, 0.0, 0.0, {}, ["Rapid Ambush"])
	var hero := _t.unit("gf", 2, "Carrier Hero", 1, 1, 0.0, 2.0, {}, ["Hero"])
	_attach(carrier, hero)
	_kill_own(carrier)
	carrier.unit_properties["special_rules"] = ["Rapid Ambush"]
	carrier.unit_properties["ambush_reserve"] = true
	_t.main.solo_controller.ambush_reserve = [carrier]
	await _t.main._solo_rapid_ambush_round_one({"passed": {1: true, 2: true}})
	assert_bool(_has("Rapid Ambush: Carrier waits for a later round")).is_true()

func test_arrival_ask_keeps_lone_hero_reserve() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var carrier := _t.unit("gf", 1, "Carrier", 1, 1, 0.0, 0.0, {}, ["Ambush"])
	var hero := _t.unit("gf", 1, "Carrier Hero", 1, 1, 0.0, 2.0, {}, ["Hero"])
	_attach(carrier, hero)
	_kill_own(carrier)
	carrier.unit_properties["special_rules"] = ["Ambush"]
	carrier.unit_properties["ambush_reserve"] = true
	var held: Array = _t.main._arrival_held_of(1)
	assert_int(held.size()).is_equal(1)
	var step: Dictionary = _t.main._arrival_ask(2, 1, 0, {1: held}, {})
	assert_bool((step.get("ready", PackedStringArray()) as PackedStringArray).has(str(carrier.get_instance_id()))).is_true()

func test_epoch_198_keeps_host_only_old_result() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(198)
	var target := _lone("gf", 2, "Foe", 6.0, 0.0)
	assert_bool(CoreActivation._cast_targets({"targets": [target]}).has(target)).is_false()


func test_end_after_a_hero_shot_opens_the_step() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var weapon := {"name": "Rifle", "range_in": 24, "attacks": 4, "count": 1, "rules": []}
	var host := _t.unit("gf", 1, "Runner", 1, 9, 0.0, 0.0, weapon, ["Hit & Run Shooter"])
	host.unit_properties["faction_folder"] = "custodian_brothers"
	host.unit_properties["quality"] = 2
	var hero := _t.unit("gf", 1, "Runner Hero", 1, 9, 0.0, 2.0, weapon, ["Hero", "Hit & Run Shooter"])
	hero.unit_properties["faction_folder"] = "custodian_brothers"
	hero.unit_properties["quality"] = 2
	_attach(host, hero)
	var guard := _t.unit("gf", 2, "Guard", 1, 18, 12.0, 0.0)
	_t.unit("gf", 1, "Spare", 1, 3, -16.0, 10.0)
	_t.main.seed_tray_rng(1)
	assert_bool(await _t.start(host)).override_failure_message("\n".join(_t.lines)).is_true()
	_kill_own(host)
	await _t.shoot(host, guard)
	assert_int(int(host.unit_properties.get("shot_round", -1))).override_failure_message("no shot:\n" + "\n".join(_t.lines)).is_equal(1)
	assert_bool(CoreActivation.last_move_open(host)).override_failure_message("\n".join(_t.lines)).is_true()
	assert_bool(_has("may step after its shot")).is_true()


func test_end_opens_dash_while_only_the_hero_lives() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _t.unit("gf", 1, "Runner", 1, 9, 0.0, 0.0)
	host.unit_properties["faction_folder"] = "custodian_brothers"
	host.unit_properties["quality"] = 2
	var hero := _t.unit("gf", 1, "Runner Hero", 1, 9, 0.0, 2.0, {}, ["Hero", "Dash"])   # his own rule: the dead squad's ends with it
	hero.unit_properties["faction_folder"] = "custodian_brothers"
	hero.unit_properties["quality"] = 2
	_attach(host, hero)
	_t.unit("gf", 2, "Guard", 1, 18, 12.0, 0.0)
	assert_bool(await _t.start(host)).override_failure_message("\n".join(_t.lines)).is_true()
	_kill_own(host)
	assert_bool(await _t.press(host, "End activation")).is_true()
	await _t.runner.simulate_frames(3)
	assert_bool(CoreActivation.last_move_open(host)).override_failure_message("\n".join(_t.lines)).is_true()
	assert_bool(_has("Dash: Runner Hero rolled")).is_true()


var _offer_took := true

func _teleport_offer(host: GameUnit) -> void:
	_offer_took = await TeleportLanding.offer(_t.main, host, [{"t": "intent", "kind": AiDecision.Action.ADVANCE}], {})


func test_teleport_offer_keeps_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _t.unit("gff", 1, "Scout", 1, 1, 0.0, 0.0)
	var hero := _t.unit("gff", 1, "Scout Hero", 1, 1, 0.0, 2.0, {}, ["Hero", "Teleport"])
	hero.unit_properties["faction_folder"] = "wormhole_daemons_of_change"
	_attach(host, hero)
	_kill_own(host)
	_t.unit("gff", 2, "Guard", 1, 1, 8.0, 0.0)
	_offer_took = true
	_teleport_offer.call_deferred(host)
	var seen := false
	for i in 8:
		await _t.runner.simulate_frames(1)
		if _t.main.get_node_or_null("TeleportLanding") != null:
			seen = true
			break
	assert_bool(seen).override_failure_message("the landing was not offered").is_true()
	if seen:
		assert_bool(_t.press_button("Skip")).is_true()
		await _t.runner.simulate_frames(3)
		assert_bool(_offer_took).is_false()


func test_landing_line_ends_on_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var shooter := _t.unit("gf", 1, "Shooter", 1, 1, 0.0, 0.0)
	var host := _lone("gf", 2, "Foe", 8.0, 6.0)
	var hero := host.get_attached_heroes()[0] as GameUnit
	var om: Node = _t.main.object_manager
	om.begin_landing_preview([], {}, shooter, _t.main)
	om.step_landing_lines(_t.main)
	assert_int((om._lines as Array).size()).override_failure_message("no landing line").is_equal(1)
	if not (om._lines as Array).is_empty():
		var to: Variant = (om._lines[0] as Dictionary)["to"]
		var hp: Vector3 = (hero.models[0] as ModelInstance).node.global_position
		assert_float(Vector2((to as Vector3).x - hp.x, (to as Vector3).z - hp.z).length()) \
			.override_failure_message("line ends at %s, hero at %s" % [str(to), str(hp)]).is_less(0.01)


func test_ambush_redeploy_offer_keeps_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _t.unit("gf", 2, "Jesters", 1, 1, 0.0, 0.0, {}, ["Ambush Re-Deployment"])
	var hero := _t.unit("gf", 2, "Jesters Hero", 1, 1, 0.0, 2.0, {}, ["Hero", "Ambush Re-Deployment"])
	_attach(host, hero)
	_kill_own(host)
	_t.unit("gf", 1, "Hunters", 1, 1, 3.0, 0.0)
	_t.main.solo_controller._deploy_objectives = [Vector2(0.5, 0.5)]
	_t.main.opr_army_manager.current_round = 2
	assert_bool(SoloController.ambush_redeploy_allowed(host)).is_true()
	assert_bool(await _t.main._solo_try_ambush_redeploy(host)).is_true()
	assert_bool(SoloController.unit_in_reserve(host)).is_true()
	assert_int(int(host.unit_properties.get("ambush_return_round", 0))).is_equal(3)


func test_host_stamps_wait_while_the_hero_places_a_fallen_host_model() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _t.unit("gf", 1, "Host", 2, 3, 0.0, 0.0)
	var hero := _t.unit("gf", 1, "Host Hero", 1, 1, 0.0, 2.0, {}, ["Hero"])
	_attach(host, hero)
	assert_bool(await _t.start(host)).override_failure_message("\n".join(_t.lines)).is_true()
	CoreActivation._sessions[host.unit_id]["fall_replace"] = host.models[1]
	host.unit_properties["moved_round"] = 7
	host.unit_properties["act_moved_round"] = 9
	await _t.walk(hero, 0.0, 2.0, CoreActivation.CAP_ADVANCE, [hero.models[0]])
	assert_int(int(host.unit_properties.get("moved_round", -1))).override_failure_message("\n".join(_t.lines)).is_equal(7)
	assert_int(int(host.unit_properties.get("act_moved_round", -1))).is_equal(9)


func test_coordinate_skips_hero_joined_to_reserve_unit() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var bearer := _t.unit("gf", 2, "Bearer", 1, 1, 0.0, 0.0, {}, ["Coordinate"])
	bearer.unit_properties["faction_folder"] = "human_defense_force"
	bearer.activate(1)
	var host := _t.unit("gf", 2, "Held", 1, 1, 5.0, 0.0, {}, ["Ambush"])
	var hero := _t.unit("gf", 2, "Held Hero", 1, 1, 5.0, 2.0, {}, ["Hero"])
	_attach(host, hero)
	_kill_own(host)
	host.unit_properties["ambush_reserve"] = true
	assert_bool(_t.main.solo_controller.coordinate_candidates(bearer).is_empty()).is_true()
	host.unit_properties["ambush_reserve"] = false
	var released: Array = _t.main.solo_controller.coordinate_candidates(bearer)
	assert_int(released.size()).override_failure_message(str(released)).is_equal(1)
	var truck := _t.unit("gf", 2, "Truck", 1, 5, 30.0, 0.0, {}, ["Transport(6)"])
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(host, truck, true)).is_true()
	assert_bool(_t.main.solo_controller.coordinate_candidates(bearer).is_empty()).is_true()
