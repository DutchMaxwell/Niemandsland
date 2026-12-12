extends GdUnitTestSuite
## D3 Re-Deployment door: the AI's Re-Deployment at the game-start transition is decided by the rules core
## (NmlCore.deploy_redeploy over deployment::redeployment_pass_from). 3.6.1 army books, Re-Deployment: "After all other
## units are deployed (excluding units that were set aside), you may remove up to two friendly units from the table and
## deploy them again. Players alternate in placing Re-Deployment units, starting with the player that activates next."
## Human 1, AI 2. The AI zone is the south strip; the marker sits just south of it.

const ZONE := Rect2(Vector2(-0.9144, -0.6096), Vector2(1.8288, 0.3048))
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


## Fail closed: a malformed query answers {} with last_error.
func test_the_door_fails_closed() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var q := {"units": [], "zones": [[0, 0, 1, 1], [0, 0, 1, 1]], "objectives": [], "first_side": 3, "table_ft": [4.0, 4.0],
		"rules_epoch": AiActRecorder.rules_epoch}
	assert_dict(core.call("deploy_redeploy", JSON.stringify(q), null)).is_empty()
	assert_str(str(core.call("last_error"))).contains("first_side")
