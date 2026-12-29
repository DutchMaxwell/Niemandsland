extends GdUnitTestSuite
## A model comes back (Reanimation; army books v3.6.1 Robot Legions, Vampiric Undead). At the table the rules core names it and the table stands it up;
## where the core plays on alone it stands the model up itself. From 256 both mean the same model: the one that carried this gear.
## Real: the main scene, the table's list of the fallen and its landing, the core's board after a volley. Constructed: a gun of its own for each model.

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## Three of five fall in a volley and two return: the first two of the fallen by the core's own plan, or those the owner names, in his order.
func test_the_model_that_returns_has_its_own_gear(named_by_owner: bool, who: Array, test_parameters := [
		[false, [0, 1]], [true, [1, 2]], [true, [2, 0]]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(256)
	var foe := _t.unit("gf", 1, "Foe", 1, 9, 0.0, 0.0, {"name": "Cannon", "range_in": 24, "attacks": 3, "count": 1, "rules": []})
	var bots := _t.unit("gf", 2, "Bots", 5, 1, 12.0, 0.0, {}, ["Reanimation"])
	bots.unit_properties["faction_folder"] = "robot_legions"
	for i in 5:
		(bots.models[i] as ModelInstance).properties["weapons"] = [{"name": "Gun %d" % i}]
	var core := DangerousHarness.core_node(_t.main)
	var board := CoreActivation.capture(_t.main)
	var shot := _play(core, board, foe, [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": bots.unit_id}])
	for landing: Dictionary in shot["landings"]:
		for hit: Dictionary in landing["models"]:
			(bots.models[int(hit["slot"])] as ModelInstance).is_alive = not hit["dead"]
	assert_int(bots.get_alive_count()).override_failure_message("premise: three fall\n%s" % shot).is_equal(2)
	var standing := {}
	var fallen := {}
	CoreActivation.reanimation_models(bots, standing, fallen)
	var inputs := [{"t": "begin"}, {"t": "start"}]
	if named_by_owner:   # the core asks only who brings the question along, as the table does for a person
		inputs.append({"t": "choice", "id": "reanimation:" + bots.unit_id, "option": ",".join(who.map(func(k: int) -> String: return "dead:%s:%d" % [bots.unit_id, k]))})
	var start := _play(core, int(shot["handle"]), bots, inputs)
	assert_array(start["revived"].map(func(r: Dictionary) -> int: return int(r["dead"]))).override_failure_message(str(start)).is_equal(who)
	CoreActivation._land_reanimation(_t.main, bots, start["revived"], start["healed"], standing, fallen)
	var kits: Array = core.plain_of(int(start["handle"]))["units"][bots.unit_id]["kits"]
	var guns: Array = kits.map(func(kit: Dictionary) -> String: return kit["weapons"][0])
	# the core puts each returned model in front of the others, the last one first
	var named: Array = start["revived"].map(func(r: Dictionary) -> String: return _gun(fallen[bots.unit_id][int(r["dead"])]))
	named.reverse()
	assert_array(guns.slice(0, 2)).override_failure_message("core %s, table %s" % [guns, named]).is_equal(named)
	var at_table: Array = bots.get_alive_models().map(_gun)
	guns.sort()
	at_table.sort()
	assert_array(guns).is_equal(at_table)
	for h: int in [board, int(shot["handle"]), int(start["handle"])]:
		core.release(h)


func _gun(m: ModelInstance) -> String:
	return m.properties["weapons"][0]["name"]


## The core alone on `h`: every attack hits, every save fails, two of the dice for the return succeed.
func _play(core: Object, h: int, unit: GameUnit, inputs: Array) -> Dictionary:
	for _step in 12:
		var r: Dictionary = core.step_activation(h, unit.unit_id, inputs, false)
		if r["step"] == "need_roll":
			var faces := []
			for i in int(r["faces"]):
				faces.append(1 if r["kind"] == "defense" or r["kind"] == "reanimation" and i > 1 else 6)
			inputs.append({"t": "faces", "faces": faces})
		else:
			assert_str(r["step"]).override_failure_message(str(r)).is_equal("done")
			return r
	return {}
