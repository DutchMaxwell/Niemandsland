extends GdUnitTestSuite
## D3 Re-Deployment door: the AI's Re-Deployment at the game-start transition is decided by the rules core
## (NmlCore.deploy_redeploy over deployment::redeployment_pass_from). 3.6.1 army books, Re-Deployment: "After all other
## units are deployed (excluding units that were set aside), you may remove up to two friendly units from the table and
## deploy them again. Players alternate in placing Re-Deployment units, starting with the player that activates next."
## Human 1, AI 2. The AI zone is the south strip; the marker sits just south of it.

const ZONE := Rect2(Vector2(-0.9144, -0.6096), Vector2(1.8288, 0.3048))
const NORTH := Rect2(Vector2(-0.9144, 0.3048), Vector2(1.8288, 0.3048))
const MARKER := Vector2(0.0, -0.66)


func _unit(pid: int, uid: String, positions: Array, rules: Array = []) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": rules}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		var n := Node3D.new()
		add_child(n)
		n.global_position = p
		m.node = n
		u.models.append(m)
	return u


func _solo(units: Array) -> SoloController:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var by_id := {}
	for u in units:
		by_id[(u as GameUnit).unit_id] = u
	army.game_units = by_id
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	solo._deploy_objectives = [MARKER]
	for u in units:
		if int((u as GameUnit).unit_properties["player_id"]) == 2 and not (u as GameUnit).is_attached():
			solo._deploy_zone_of[u] = ZONE
	return solo


func _xz(u: GameUnit) -> Vector2:
	var p: Vector3 = (u.models[0] as ModelInstance).node.global_position
	return Vector2(p.x, p.z)


## "remove up to two friendly units": the Commander already stands by the marker; the AI's infantry far from it is
## re-placed toward it, though it does not carry the rule itself. RED on main: only carriers moved.
func test_an_ai_unit_without_the_rule_re_deploys_when_its_army_holds_it() -> void:
	var cmd := _unit(2, "Commander", [Vector3(0.0, 0, -0.59)], ["Hero", "Re-Deployment"])
	var inf := _unit(2, "Infantry", [Vector3(0.7, 0, -0.33)])
	var solo := _solo([cmd, inf])
	var out := solo.redeployment_pass(2)
	assert_int(out.size()).override_failure_message("one AI unit re-deploys: %s" % str(out)).is_equal(1)
	assert_object((out[0] as Dictionary)["unit"]).is_equal(inf)
	assert_float(_xz(inf).distance_to(MARKER)).override_failure_message("re-placed toward the marker: %s" % _xz(inf)) \
		.is_less(Vector2(0.7, -0.33).distance_to(MARKER) - 3.0 * 0.0254)


## A Commander joined to a unit grants the rule: the host is re-placed. RED on main: an attached hero was skipped and
## its host does not carry the rule, so Re-Deployment never fired for a joined Commander.
func test_a_joined_commander_still_grants_re_deployment() -> void:
	var host := _unit(2, "Squad", [Vector3(0.7, 0, -0.33), Vector3(0.74, 0, -0.33)])
	var hero := _unit(2, "Commander", [Vector3(0.78, 0, -0.33)], ["Hero", "Re-Deployment"])
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	var solo := _solo([host, hero])
	var out := solo.redeployment_pass(2)
	assert_int(out.size()).override_failure_message("the host re-deploys: %s" % str(out)).is_equal(1)
	assert_object((out[0] as Dictionary)["unit"]).is_equal(host)
	var carrier_read: Dictionary = (ClassDB.instantiate("NmlCore") as Object) \
		.call("redeploy_carrier", BattleSim._unit_profile(host), AiActRecorder.rules_epoch)
	assert_int(int(carrier_read["hero_index"])).override_failure_message("the door names the joined hero: %s" % str(carrier_read)) \
		.is_equal(1)


## The human side chooses for itself (by hand today): the core moves none of the player's units.
func test_the_human_army_is_never_moved_by_the_core() -> void:
	var cmd := _unit(1, "Captain", [Vector3(0.0, 0, 0.59)], ["Hero", "Re-Deployment"])
	var inf := _unit(1, "Guards", [Vector3(0.7, 0, 0.33)])
	var ai := _unit(2, "Raiders", [Vector3(-0.7, 0, -0.33)])
	var solo := _solo([cmd, inf, ai])
	solo._deploy_objectives = [Vector2(0.0, 0.66)]
	var before := _xz(inf)
	assert_array(solo.redeployment_pass(1)).is_empty()
	assert_bool(_xz(inf) == before).override_failure_message("the player's unit moved").is_true()


## The side's zone of record is the recorded rectangle of its FIRST NON-Scout row, in row order: the table hands one
## optional rectangle per row over and the core picks. A Scout's own band is never the side's zone. RED on a core that
## takes the last rectangle, or that keeps a Scout's first one: the infantry then re-places out of the north strip.
func test_first_recorded_non_scout_zone_decides_in_row_order() -> void:
	for scout_first in [true, false]:
		for north_first in [true, false]:
			var cmd := _unit(2, "Commander", [Vector3(0, 0, -0.59)], ["Hero", "Re-Deployment"])
			var infantry := _unit(2, "Infantry", [Vector3(0.7, 0, -0.33)])
			var scout := _unit(2, "Scout", [Vector3(-0.2, 0, -0.55)], ["Scout"])
			var units := [infantry, cmd] if north_first else [cmd, infantry]
			if scout_first:
				units.push_front(scout)
			else:
				units.append(scout)
			var solo := _solo(units)
			solo._deploy_zone_of[infantry] = NORTH
			solo._deploy_zone_of[scout] = ZONE if north_first else NORTH
			var before := _xz(infantry)
			solo.redeployment_pass(2)
			var landed := _xz(infantry)
			assert_bool(landed != before).override_failure_message(
				"scout first %s north first %s: infantry landed %s" % [scout_first, north_first, landed]) \
				.is_equal(not north_first)


## Each side reads only its own recorded zone: side 1 (north strip) may not borrow side 2's south strip, and vice
## versa. RED on a core that lets one side's row decide the other side's zone.
func test_each_side_reads_only_its_own_recorded_zone() -> void:
	var c1 := _unit(1, "Warlord", [Vector3(0.5, 0, 0.55)], ["Hero", "Re-Deployment"])
	var c2 := _unit(2, "Commander", [Vector3(0.5, 0, -0.45)], ["Hero", "Re-Deployment"])
	var solo := _solo([c1, c2])
	solo.set_difficulty(1, SoloDifficulty.new())
	solo.set_difficulty(2, SoloDifficulty.new())
	solo._deploy_zone_of[c1] = NORTH
	solo._deploy_zone_of[c2] = ZONE
	var before1 := _xz(c1)
	var before2 := _xz(c2)
	solo.redeployment_pass(1)
	var after1 := _xz(c1)
	var after2 := _xz(c2)
	assert_bool(after1 != before1).override_failure_message("side 1 moves inside its own zone: %s" % after1).is_true()
	assert_bool(after1.y >= NORTH.position.y - 1e-4 and after1.y <= NORTH.end.y + 1e-4) \
		.override_failure_message("side 1 stays in its north strip, landed %s" % after1).is_true()
	assert_bool(after2 != before2).override_failure_message("side 2 moves inside its own zone: %s" % after2).is_true()
	assert_bool(after2.y >= ZONE.position.y - 1e-4 and after2.y <= ZONE.end.y + 1e-4) \
		.override_failure_message("side 2 stays in its south strip, landed %s" % after2).is_true()


## No row recorded a zone: the supplied full table is the side's fallback, so the unit still reaches the marker.
func test_no_recorded_zone_falls_back_to_the_supplied_full_table() -> void:
	var cmd := _unit(2, "Commander", [Vector3(0, 0, 0.55)], ["Hero", "Re-Deployment"])
	var solo := _solo([cmd])
	solo._deploy_zone_of.clear()
	var before := _xz(cmd)
	solo.redeployment_pass(2)
	var landed := _xz(cmd)
	assert_bool(landed != before).override_failure_message("full-table fallback lets it reach the marker: %s" % landed).is_true()
	assert_float(landed.distance_to(MARKER)).is_less(before.distance_to(MARKER) - 3.0 * 0.0254)


## Fail closed: a malformed query answers {} with last_error.
func test_the_door_fails_closed() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var q := {"units": [], "zones": [[0, 0, 1, 1], [0, 0, 1, 1]], "objectives": [], "first_side": 3, "table_ft": [4.0, 4.0],
		"rules_epoch": AiActRecorder.rules_epoch}
	assert_dict(core.call("deploy_redeploy", JSON.stringify(q), null)).is_empty()
	assert_str(str(core.call("last_error"))).contains("first_side")
