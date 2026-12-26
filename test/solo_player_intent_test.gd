extends GdUnitTestSuite
## Automodus A1 (NML-202): SoloController.player_intent() — the player's feeder into
## execute_intent(). Refusals move nothing and name why; a legal Charge carries the full
## Melee-Shrouding/Rapid-Charge-adjusted execution band even though the plain fixtures here
## never trigger either rule (charge_band_in == charge == 12" throughout).

const IN2M := 0.0254


func before_test() -> void:
	SoloController.fast_planner = false
	SoloController.fast_planner_guard = SoloController.FAST_PLANNER_GUARD


func _unit(pid: int, unit_name: String, positions: Array) -> GameUnit:
	var unit := GameUnit.new()
	unit.unit_id = unit_name.to_lower().replace(" ", "_")
	unit.unit_properties = {"player_id": pid, "name": unit_name, "quality": 4, "defense": 4,
		"special_rules": []}
	for position in positions:
		var model := ModelInstance.new()
		model.is_alive = true
		model.unit = unit
		var node := Node3D.new()
		add_child(node)
		node.global_position = position
		model.node = node
		unit.models.append(model)
	return unit


func _controller(units: Array) -> SoloController:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	for unit in units:
		army.game_units[(unit as GameUnit).unit_id] = unit
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	return solo


func test_charge_out_of_band_is_refused_with_the_reason() -> void:
	var attacker := _unit(2, "Attacker", [Vector3.ZERO])
	var target := _unit(1, "Target", [Vector3(20 * IN2M, 0, 0)])
	var solo := _controller([attacker, target])
	var intent := solo.player_intent(attacker, AiDecision.Action.CHARGE, target)
	assert_bool(intent.has("refused")).is_true()
	assert_str(str(intent.get("refused", ""))).contains("out of charge band")


func test_charge_in_band_returns_a_charge_intent_with_the_full_band() -> void:
	var attacker := _unit(2, "Attacker", [Vector3.ZERO])
	var target := _unit(1, "Target", [Vector3(8 * IN2M, 0, 0)])
	var solo := _controller([attacker, target])
	var intent := solo.player_intent(attacker, AiDecision.Action.CHARGE, target)
	assert_bool(intent.has("refused")).is_false()
	assert_int(int(intent["action"])).is_equal(AiDecision.Action.CHARGE)
	assert_float(float(intent["charge_band_in"])).is_equal_approx(12.0, 0.01)
	assert_str(str(intent["source"])).is_equal("player")


func test_slow_unit_advances_at_its_reduced_band() -> void:
	var attacker := _unit(2, "Slow Beast", [Vector3.ZERO])
	attacker.unit_properties["special_rules"] = ["Slow"]
	var target := _unit(1, "Target", [Vector3(2.0, 0, 0)])   # far — Advance never kites here
	var solo := _controller([attacker, target])
	var intent := solo.player_intent(attacker, AiDecision.Action.ADVANCE, target)
	assert_bool(intent.has("refused")).is_false()
	assert_int(int(intent["action"])).is_equal(AiDecision.Action.ADVANCE)
	assert_float(float(intent["band_in"])).is_equal_approx(4.0, 0.01)   # Slow: 6" - 2" (GF/AoF v3.5.1 p.13)


func test_immobile_unit_refuses_anything_but_hold() -> void:
	var attacker := _unit(2, "Turret", [Vector3.ZERO])
	attacker.unit_properties["special_rules"] = ["Immobile"]
	var target := _unit(1, "Target", [Vector3(1.0, 0, 0)])
	var solo := _controller([attacker, target])
	var intent := solo.player_intent(attacker, AiDecision.Action.RUSH, target)
	assert_bool(intent.has("refused")).is_true()
	assert_str(str(intent.get("refused", ""))).contains("Hold")


# ===== A2 suggest_target =====

func test_suggest_target_charge_picks_the_chargeable_enemy() -> void:
	var attacker := _unit(2, "Attacker", [Vector3.ZERO])
	var enemy := _unit(1, "Enemy", [Vector3(8 * IN2M, 0, 0)])
	var solo := _controller([attacker, enemy])
	assert_object(solo.suggest_target(attacker, AiDecision.Action.CHARGE)).is_equal(enemy)


func test_suggest_target_rush_picks_the_nearest_enemy_by_gap() -> void:
	var attacker := _unit(2, "Attacker", [Vector3.ZERO])
	var near := _unit(1, "Near", [Vector3(6 * IN2M, 0, 0)])
	var far := _unit(1, "Far", [Vector3(20 * IN2M, 0, 0)])
	var solo := _controller([attacker, near, far])
	assert_object(solo.suggest_target(attacker, AiDecision.Action.RUSH)).is_equal(near)


func test_suggest_target_advance_falls_back_to_nearest_enemy_with_no_shot() -> void:
	var attacker := _unit(2, "Attacker", [Vector3.ZERO])   # no weapons -> best_shoot_target_now is null
	var near := _unit(1, "Near", [Vector3(6 * IN2M, 0, 0)])
	var far := _unit(1, "Far", [Vector3(20 * IN2M, 0, 0)])
	var solo := _controller([attacker, near, far])
	assert_object(solo.suggest_target(attacker, AiDecision.Action.ADVANCE)).is_equal(near)


# ===== A4 capped-move honesty =====

func test_capped_move_honesty_note_names_the_difficult_cap() -> void:
	var attacker := _unit(2, "Runner", [Vector3.ZERO])
	var enemy := _unit(1, "Foe", [Vector3(20 * IN2M, 0, 0)])
	var solo := _controller([attacker, enemy])
	# A forest cell (GF/AoF v3.5.1 p.11 difficult terrain) sits square in the Rush's 12" corridor —
	# the p.11 cap shortens the granted reach to 6", well short of the 12" band.
	solo.terrain_type_at = func(p: Vector3) -> int:
		return TerrainRules.TerrainType.FOREST if p.x > 1.0 * IN2M else TerrainRules.TerrainType.NONE
	var intent := solo.player_intent(attacker, AiDecision.Action.RUSH, enemy)
	var report := solo.execute_intent(intent, ActIntent.blank_report(attacker))
	var texts := PackedStringArray()
	for note in report.get("rule_notes", []):
		texts.append(str((note as Dictionary).get("text", "")) if note is Dictionary else str(note))
	var joined := "\n".join(texts)
	assert_str(joined) \
		.override_failure_message("no capped-move honesty note in the rule notes (got: %s)" % joined) \
		.contains("moved")
	assert_str(joined).contains("difficult cap")


# ===== A5 hardening — edge refusals (the logic is step 5's; these are new coverage) =====

func test_aircraft_moves_by_hand() -> void:
	var attacker := _unit(2, "Bomber", [Vector3.ZERO])
	attacker.unit_properties["special_rules"] = ["Aircraft"]
	var target := _unit(1, "Target", [Vector3(8 * IN2M, 0, 0)])
	var solo := _controller([attacker, target])
	assert_str(str(solo.player_intent(attacker, AiDecision.Action.RUSH, target).get("refused", ""))) \
		.contains("moves by hand")


func test_regiment_moves_by_hand() -> void:
	var attacker := _unit(2, "Block", [Vector3.ZERO])
	var target := _unit(1, "Target", [Vector3(8 * IN2M, 0, 0)])
	var solo := _controller([attacker, target])
	solo.army_manager.regiments[attacker.unit_id] = true   # _is_regiment only checks membership
	assert_str(str(solo.player_intent(attacker, AiDecision.Action.RUSH, target).get("refused", ""))) \
		.contains("moves by hand")


func test_embarked_cargo_moves_by_hand() -> void:
	var attacker := _unit(2, "Passenger", [Vector3.ZERO])
	var transport := _unit(2, "Truck", [Vector3(0.5, 0, 0)])
	attacker.unit_properties["embarked_in"] = transport.unit_id
	var target := _unit(1, "Target", [Vector3(8 * IN2M, 0, 0)])
	var solo := _controller([attacker, transport, target])
	assert_str(str(solo.player_intent(attacker, AiDecision.Action.RUSH, target).get("refused", ""))) \
		.contains("moves by hand")


## A joined hero has no refusal of its OWN in player_intent — main._solo_combat_unit resolves it to
## its host BEFORE player_intent ever sees a unit (same door solo_begin_targeting already uses), so
## the host's intent is what this layer always sees; nothing to gate here.
func test_shaken_refusal_names_the_idle_rule() -> void:
	var attacker := _unit(2, "Routed", [Vector3.ZERO])
	attacker.is_shaken = true
	var target := _unit(1, "Target", [Vector3(8 * IN2M, 0, 0)])
	var solo := _controller([attacker, target])
	var refused := str(solo.player_intent(attacker, AiDecision.Action.CHARGE, target).get("refused", ""))
	assert_str(refused).contains("Shaken")
	assert_str(refused).contains("idle")


func test_joined_hero_shaken_refuses_the_host_intent() -> void:
	var attacker := _unit(2, "Host", [Vector3.ZERO])
	var hero := _unit(2, "Hero", [Vector3(0.5, 0, 0)])
	hero.is_shaken = true
	attacker.unit_properties["attached_heroes"] = [hero]
	var target := _unit(1, "Target", [Vector3(8 * IN2M, 0, 0)])
	var solo := _controller([attacker, hero, target])
	var refused := str(solo.player_intent(attacker, AiDecision.Action.CHARGE, target).get("refused", ""))
	assert_str(refused).contains("Shaken")
	assert_str(refused).contains("idle")


func test_post_move_fire_reads_the_settled_gap_and_indirect_requires_hold() -> void:
	var shooter := _unit(2, "Gunners", [Vector3.ZERO])
	shooter.unit_properties["game_system"] = "gf"
	shooter.unit_properties["faction_folder"] = "human_inquisition"
	var target := _unit(1, "Target", [Vector3(16 * IN2M, 0, 0)])
	var solo := _controller([shooter, target])
	var gun := OPRApiClient.OPRWeapon.new()
	gun.name = "Mortar"
	gun.range_value = 12
	gun.attacks = 1
	gun.count = 1
	var src := OPRApiClient.OPRUnit.new()
	src.weapons.append(gun)
	shooter.source_type = "opr"
	shooter.source_data = src
	var fire := func(action: int) -> bool:
		var report := ActIntent.blank_report(shooter)
		report["can_shoot"] = true   # stale permission must not survive a fresh refusal
		return solo.execute_intent(solo.player_intent(shooter, action, target), report)["can_shoot"]
	assert_bool(fire.call(AiDecision.Action.HOLD)).is_false()
	assert_bool(fire.call(AiDecision.Action.ADVANCE)).is_true()
	solo.unit_los_checker = func(_from, _to): return false
	assert_bool(fire.call(AiDecision.Action.HOLD)).is_false()
	gun.special_rules.append("Indirect")
	assert_bool(fire.call(AiDecision.Action.HOLD)).is_true()
	assert_bool(fire.call(AiDecision.Action.ADVANCE)).is_false()


## "Target only" (Automodus 0.3.15, step 1.3): the player chose ONE target. The AI's post-move
## retarget (Bug 27/28) must not quietly fire on another enemy that happens to be in reach.
func test_player_advance_does_not_retarget_to_another_enemy() -> void:
	var attacker := _unit(2, "Riflemen", [Vector3.ZERO])
	var opr := OPRApiClient.OPRUnit.new()
	var weapon := OPRApiClient.OPRWeapon.new()
	weapon.name = "Rifle"
	weapon.range_value = 12
	weapon.attacks = 1
	opr.weapons = [weapon]
	attacker.source_type = "opr"
	attacker.source_data = opr
	var chosen := _unit(1, "Chosen", [Vector3(40 * IN2M, 0, 0)])
	var near := _unit(1, "Near", [Vector3(0, 0, 10 * IN2M)])
	var solo := _controller([attacker, chosen, near])
	var intent := solo.player_intent(attacker, AiDecision.Action.ADVANCE, chosen)
	assert_bool(intent.has("refused")).is_false()
	var report := solo.execute_intent(intent, ActIntent.blank_report(attacker))
	assert_bool(bool(report["can_shoot"])) \
		.override_failure_message("a player Advance retargeted to the enemy at 10\"") \
		.is_false()
	var notes := ""
	for n in report.get("rule_notes", []):
		notes += str((n as Dictionary)["text"]) + "\n"
	assert_str(notes).contains("no shot")


## F6 leftovers: the two refusal texts a player reads without any toggle cite the rules version through
## the helper (rules_cite), never a bare page number that goes stale when the rules move.
func test_default_visible_refusals_cite_the_rules_version_not_a_page() -> void:
	var attacker := _unit(2, "Runner", [Vector3.ZERO])
	var target := _unit(1, "Foe", [Vector3(10 * IN2M, 0, 0)])
	var turret := _unit(2, "Turret", [Vector3(0, 0, 30 * IN2M)])
	turret.unit_properties["special_rules"] = ["Immobile"]
	var solo := _controller([attacker, target, turret])
	# A forest cell sits across the 10" charge corridor: over the 6" difficult cap, so the charge is refused.
	solo.terrain_type_at = func(p: Vector3) -> int:
		return TerrainRules.TerrainType.FOREST if p.x > 1.0 * IN2M else TerrainRules.TerrainType.NONE
	var cap_why := solo.charge_illegal_why(attacker, target, 12.0)
	var hold_why := str(solo.player_intent(turret, AiDecision.Action.RUSH, target).get("refused", ""))
	var cite := OPRApiClient.rules_cite(RulesRegistry.system_of_unit(attacker))
	var stale := PackedStringArray()
	if cap_why != "difficult cap (%s)" % cite:
		stale.append("difficult cap: %s" % cap_why)
	if hold_why != "may only use Hold actions (%s)" % cite:
		stale.append("hold only: %s" % hold_why)
	assert_array(stale) \
		.override_failure_message("refusal text does not cite '%s' through rules_cite: %s" % [cite, "; ".join(stale)]) \
		.is_empty()
