extends GdUnitTestSuite

## Transport (free core rules, Transport). Put the truck at the board edge. With a tray the
## riders are just across the edge. Without a tray their miniatures stay on the battlefield.
var t: SkirmishTable
var army: OPRArmyManager
var sc: SoloController
var truck: GameUnit
var rider: GameUnit
var gunner: GameUnit
var x: float  # inches
var z: float  # inches
var epoch := AiActRecorder.rules_epoch


func after_test() -> void:
	if t != null:
		t.teardown()
		t = null
	AiActRecorder.rules_epoch = epoch


func _load(slot: bool) -> void:
	t = await SkirmishTable.boot(self, "H")
	army = t.main.opr_army_manager
	sc = t.main.solo_controller
	sc.ai_slot = 1
	sc.human_slot = 2
	if slot:
		var tray := Node3D.new()
		t.main.add_child(tray)
		army.army_trays[2] = tray
	else:
		army.army_trays.erase(2)
	var info := army._get_tray_position_and_bounds(2)
	x = (info.position.x - info.bounds.x / 2.0 - 0.05) / SkirmishTable.INCH
	z = (info.position.z - info.bounds.y / 2.0 + 0.06) / SkirmishTable.INCH
	rider = t.unit("gf", 2, "Rider", 1, 3, x - 0.8, z, {}, ["Caster(3)"])
	truck = t.unit("gf", 2, "Truck", 1, 9, x - 1, z + 8.45, {}, ["Transport(12)"])
	gunner = t.unit("gf", 1, "Gunner", 1, 3, x - 0.65, z - 2.6, {}, ["Caster(3)", "Speed Debuff"])
	rider.unit_properties["faction_folder"] = "alien_hives"
	gunner.unit_properties["faction_folder"] = "dwarf_guilds"
	rider.casts_current = 3
	assert_bool(army.set_unit_embarked(rider, truck, true)).is_true()
	assert_bool(rider.models[0].node.global_position.x > x * SkirmishTable.INCH).is_equal(slot)


## Play the declared shot through the core. Choose automatically and force hits and failed saves.
func _fire(h: int, actor: GameUnit, target: GameUnit) -> String:
	var core := sc._core_node_ready()
	var trace := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": target.unit_id}]
	var ids := CoreActivation.pending_choices(t.main, actor, trace, h)
	for i in 45:
		var choices := ids.map(func(id): return {"t": "choice", "id": id, "option": ""})
		var step: Dictionary = core.step_activation(h, actor.unit_id, trace + choices, true)
		if step.step == "need_choice":
			assert_array(Array(step.options)).not_contains([rider.unit_id])
			trace.append({"t": "choice", "id": step.id, "option": "auto"})
			ids.erase(step.id)
		elif step.step == "need_roll":
			var faces := []
			faces.resize(step.faces)
			faces.fill(6 if step.kind == "attack" else 1)
			trace.append({"t": "faces", "faces": faces})
		else:
			if step.has("handle"):
				core.release(step.handle)
			return "\n".join(step.get("lines", []).map(func(line): return line.text))
	fail("the volley never finished")
	return ""


func test_a_shot_and_a_charge_pass_the_rider_by(slot: bool, test_parameters := [[true], [false]]) -> void:
	await _load(slot)
	var beast := t.unit("gf", 1, "Beast", 1, 1, x - 4.1, z - 1.6, {}, ["Instinctive"])
	beast.unit_properties["faction_folder"] = "goblin_reclaimers"
	var fighter := t.unit("gf", 1, "Fighter", 1, 1, x - 1.6, z - 1.85,
		{"name": "Sword", "attacks": 2, "count": 1, "range_in": 0, "rules": []})
	assert_int(sc._spacing_zones_world(gunner, null).filter(func(z): return z.reserve).size()).is_equal(1)
	assert_object(sc.best_shoot_target_now(gunner)).is_same(truck)
	assert_object(sc.nearest_hurtable_enemy(gunner)).is_same(truck)
	assert_object(sc.nearest_human_unit(gunner)).is_same(truck)
	assert_str(sc.charge_illegal_why(fighter, rider, 12.0)).is_not_empty()
	# A parked miniature's centre cannot stand in for the missing bases.
	assert_bool(is_inf(sc.shoot_reach_gap_in(gunner, rider, 4.0))).is_true()
	assert_bool(is_inf(sc.charge_from_in(rider, fighter, 4.0))).is_true()
	var core := sc._core_node_ready()
	var h := CoreActivation.capture(t.main)
	var gate: Dictionary = core.instinctive_check(h, beast.unit_id, AiDecision.Action.HOLD, PackedStringArray([truck.unit_id, rider.unit_id]))
	assert_bool(gate.refused.has(truck.unit_id)).is_false()
	assert_str(_fire(h, gunner, rider)).not_contains("fires at Rider")
	assert_str(_fire(h, gunner, truck)).contains("Truck takes 1 wound")
	assert_str(_fire(h, rider, gunner)).not_contains("fires at Gunner")
	core.release(h)
	var action := sc._act(fighter)
	assert_object(action.get("target")).is_same(truck)


func test_spells_and_auras_follow_the_host(slot: bool, test_parameters := [[true], [false]]) -> void:
	await _load(slot)
	var ally := t.unit("gf", 2, "Friend", 1, 3, x - 0.8, z + 1.6, {}, ["Caster(3)", "Speed Buff"])
	ally.unit_properties["faction_folder"] = "soul_snatcher_cults"
	var officer := t.unit("gf", 2, "Officer", 1, 9, x - 1.6, z + 3, {}, ["Hero", "Tough(9)"])
	officer.unit_properties["quality"] = 2
	var hero := t.unit("gf", 2, "Joined", 1, 3, x - 1.6, z + 6, {}, ["Hero", "Caster(3)"])
	hero.casts_current = 3
	EquipmentDistributor.attach_hero_to_unit(hero, rider)
	var state := BattleSim.capture(army)
	sc.ai_slot = 2
	sc.human_slot = 1
	assert_bool(sc.is_eligible(rider)).is_true()
	assert_int(state.units[ally.unit_id].aura_quality).is_equal(2)
	for unit in [rider, hero]:
		var row: Dictionary = state.units[unit.unit_id]
		assert_int(row.alive).is_equal(1)
		assert_array(row.wounds).is_equal([3])
		assert_array(row.positions).is_empty()
		assert_bool(row.has("aura_quality")).is_false()
	assert_array(sc._aura_casters(2, ally, ally)).is_empty()
	ally.casts_current = 0
	assert_bool(t.main._solo_side_has_caster_tokens(2)).is_false()
	ally.casts_current = 1
	assert_bool(t.main._solo_side_has_caster_tokens(2)).is_true()
	for side in ["friendly", "enemy"]:
		var own := 2 if side == "friendly" else 1
		var spell := {"target": {"side": side}, "range_in": 12, "needs_los": true}
		var offered := sc.spell_candidates(ally if own == 2 else gunner, spell, own, 3 - own)
		assert_array(offered).contains([ally]).not_contains([rider, hero])
	var h := CoreActivation.capture(t.main)
	var core := sc._core_node_ready()
	var at := PackedVector3Array([Vector3(x - 5, 0, z), Vector3(x - 6, 0, z)])
	for i in at.size():
		at[i] *= SkirmishTable.INCH
	var outside: int = core.stand_after_exit(h, rider.unit_id, at, null)
	assert_int(outside).is_not_equal(0)
	if outside != 0:
		assert_str(_fire(outside, rider, gunner)).contains("Gunner takes")
		core.release(outside)
	core.release(h)
	AiActRecorder.rules_epoch = 198
	state = BattleSim.capture(army)
	assert_int(state.units[rider.unit_id].positions.size()).is_equal(1)
	assert_int(state.units[hero.unit_id].positions.size()).is_equal(1)


func test_blast_cannot_spill_into_a_transport(slot: bool, test_parameters := [[true], [false]]) -> void:
	await _load(slot)
	var mortar := t.unit("gff", 1, "Mortar", 1, 3, x - 10, z,
		{"name": "Mortar", "attacks": 1, "count": 1, "range_in": 24, "rules": ["Blast(3)"]})
	var primary := t.unit("gff", 2, "Primary", 1, 3, x - 2.65, z)
	for u in [rider, truck, gunner]:
		u.unit_properties["game_system"] = "gff"
	var h := CoreActivation.capture(t.main)
	var log_text := _fire(h, mortar, primary)
	sc._core_node_ready().release(h)
	assert_str(log_text).contains("Primary takes 1 wound").not_contains("Rider")


func test_the_wreck_puts_the_passenger_back_on_the_field(slot: bool, test_parameters := [[true], [false]]) -> void:
	await _load(slot)
	var model: ModelInstance = truck.models[0]
	var place := model.node.global_position
	assert_bool(model.apply_damage(9)).is_true()
	army.set_loose_model_dead(model.node, 2, true, truck.unit_id)
	assert_bool(rider.is_shaken).is_true()
	assert_bool(SoloController.is_passenger(rider)).is_false()
	var spots: Array = BattleSim.capture(army).units[rider.unit_id].positions
	assert_int(spots.size()).is_equal(1)
	if not spots.is_empty():
		assert_float(place.distance_to(spots[0]) / SkirmishTable.INCH).is_less_equal(6.0)
	assert_int(OPRArmyManager.dangerous_dice_for(rider)).is_equal(3)
	var messages := PackedStringArray()
	for entry in t.main.battle_log.entries():
		messages.append(entry.text)
	assert_str("\n".join(messages)).contains("Dangerous Terrain test")
	assert_object(sc.nearest_hurtable_enemy(gunner)).is_same(rider)


func test_the_computer_aims_an_exit_from_the_truck(slot: bool, test_parameters := [[true], [false]]) -> void:
	await _load(slot)
	sc.ai_slot = 2
	sc.human_slot = 1
	var guard := t.unit("gf", 1, "Guard", 1, 3, x - 5, z + 8.45)
	AiActRecorder.rules_epoch = 198
	assert_object(sc._nearest_enemy_of(rider)).is_same(gunner)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS
	assert_object(sc.suggest_target(rider, AiDecision.Action.HOLD)).is_null()
	var report := sc._act_disembark(rider)
	assert_bool(report.disembarked).is_true()
	assert_bool(report.can_shoot).is_true()
	assert_object(army.transport_of(rider)).is_null()
	assert_object(report.target).is_same(guard)
	assert_float(sc.unit_centre(rider).x).is_less(sc.unit_centre(truck).x)


func test_sight_ignores_riders_but_checks_the_last_hero(slot: bool, test_parameters := [[true], [false]]) -> void:
	await _load(slot)
	var shooter := t.unit("gf", 1, "Shooter", 1, 3, -12, 0)
	var host := t.unit("gf", 2, "Escort", 1, 3, 10, 0)
	var hero := t.unit("gf", 2, "Hero", 1, 3, 12, 0, {}, ["Hero"])
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	assert_bool(host.models[0].apply_damage(3)).is_true()
	assert_bool(sc.unit_los_checker.call(shooter, host)).is_true()
	var overlay: Node3D = t.main.terrain_overlay
	for i in range(-4, 5):
		for side: float in [-0.01, 0.01]:   # the models stand on a grid line: the cells on both sides of it
			overlay.grid_cells[overlay.world_to_cell(Vector3(i * SkirmishTable.INCH, 0, side))] = overlay.TerrainType.CONTAINER
	overlay._sight_dirty = true
	assert_bool(sc.unit_los_checker.call(shooter, host)).is_false()
	for stamp in [198, AiActRecorder.EPOCH_199_MARK_GRANTS]:
		AiActRecorder.rules_epoch = stamp
		var units: Dictionary = BattleSim.capture(army, Callable(), Callable(), 1, 4, Callable(), sc.unit_los_checker).units
		assert_bool(units[shooter.unit_id].los.get(host.unit_id, true)).is_false()
		assert_bool(units[gunner.unit_id].los.get(rider.unit_id, true)).is_equal(stamp == 198)
		assert_bool(units[rider.unit_id].los.get(gunner.unit_id, true)).is_equal(stamp == 198)
