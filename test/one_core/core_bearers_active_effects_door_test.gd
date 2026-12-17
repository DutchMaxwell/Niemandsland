extends GdUnitTestSuite
## R18 / R36 rule facts the table must read from the rules core:
## - `SoloController.alive_bearers_of` (`sim::alive_bearers_of`; GF/AoF 3.6.1 Shooting, Hero):
##   how many living models' kits carry a weapon, with no per-model loadout answering -1.
## - the AI's nearest-model objective gap (`geom::nearest_model_gap_in`; GF/AoF 3.6.1 Objectives,
##   "within 3\" of the objective"): the horizontal distance to the nearest living model.
## - whether a spell effect is already active on a target (`mods::spell_already_active`;
##   GF/AoF 3.6.1 p.2 Caster: "on 4+ resolve the spell's effect"; the same spell does not stack).
## Each door is checked through a probe core (the table caller must ask it) and the real core.

const INCH := 0.0254

var _core_before: Object
var _epoch_before: int


class CoreProbe extends NmlCore:
	var alive_answer := 0
	var gap_answer := 0.0
	var active_answer := false
	var alive_asks: Array = []
	var gap_asks: Array = []
	var active_asks: Array = []

	@warning_ignore("native_method_override")
	func combat_alive_bearers_of(weapon_name, attacks_per_copy, has_loadout, alive_names, alive_attacks):
		alive_asks.append({"weapon": str(weapon_name), "attacks": int(attacks_per_copy),
			"loadout": bool(has_loadout), "names": Array(alive_names), "attacks_list": Array(alive_attacks)})
		return alive_answer

	@warning_ignore("native_method_override")
	func nearest_model_gap_in(positions, point):
		gap_asks.append({"positions": Array(positions), "point": point})
		return gap_answer

	@warning_ignore("native_method_override")
	func spell_already_active(rec, held, rules_epoch):
		active_asks.append({"rec": (rec as Dictionary).duplicate(true), "held": (held as Array).duplicate(true),
			"epoch": int(rules_epoch)})
		return active_answer


func before_test() -> void:
	_core_before = AiEv.core
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiEv.core = _core_before
	AiActRecorder.rules_epoch = _epoch_before


func _unit(models: Array) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "u"
	u.unit_properties = {"player_id": 1, "name": "U"}
	for row in models:
		var r: Dictionary = row as Dictionary
		var m := ModelInstance.new()
		m.is_alive = bool(r.get("alive", true))
		m.unit = u
		m.properties = {}
		if r.has("weapons"):
			m.properties["weapons"] = r["weapons"]
		if r.has("pos"):
			var n := Node3D.new()
			add_child(n)
			n.global_position = r["pos"] as Vector3
			m.node = n
		u.models.append(m)
	return u


func test_alive_bearers_asks_the_core_and_missing_loadout_is_minus_one() -> void:
	var u := _unit([
		{"weapons": [{"name": "Bash", "attacks": 2}], "pos": Vector3.ZERO},
		{"alive": false, "weapons": [{"name": "Bash", "attacks": 5}]},
		{"weapons": [{"name": "Bash", "attacks": 1}], "pos": Vector3(0.02, 0, 0)},
	])
	var probe := CoreProbe.new()
	probe.alive_answer = 7
	AiEv.core = probe
	assert_int(SoloController.alive_bearers_of(u, "Bash")).override_failure_message(
		"alive_bearers_of did not ask the core for the bearer count").is_equal(7)
	assert_int(SoloController.alive_bearers_of(u, "Bash", 2)).is_equal(7)
	AiEv.core = _core_before
	assert_array(probe.alive_asks).has_size(2)
	if probe.alive_asks.size() == 2:
		var ask: Dictionary = probe.alive_asks[0]
		assert_str(str(ask["weapon"])).is_equal("Bash")
		assert_int(int(ask["attacks"])).is_equal(-1)
		assert_bool(bool(ask["loadout"])).is_true()
		assert_array(ask["names"] as Array).is_equal(["Bash", "Bash"])
		assert_array(ask["attacks_list"] as Array).is_equal([2, 1])
		assert_int(int((probe.alive_asks[1] as Dictionary)["attacks"])).is_equal(2)
	# The real core: name-only counts both profiles; the per-copy filter keys on attacks (thin data matches).
	assert_int(SoloController.alive_bearers_of(u, "Bash")).is_equal(2)
	assert_int(SoloController.alive_bearers_of(u, "Bash", 2)).is_equal(1)
	assert_int(SoloController.alive_bearers_of(u, "Bash", 1)).is_equal(1)
	AiEv.core = probe
	probe.alive_answer = -1
	assert_int(SoloController.alive_bearers_of(null, "Bash")).is_equal(-1)
	AiEv.core = _core_before
	assert_array(probe.alive_asks).has_size(3)
	if probe.alive_asks.size() == 3:
		assert_bool(bool((probe.alive_asks[2] as Dictionary)["loadout"])).is_false()
	var dead_only := _unit([{"alive": false, "weapons": [{"name": "Bash", "attacks": 2}]}])
	assert_int(SoloController.alive_bearers_of(dead_only, "Bash")).is_equal(0)
	var bare := _unit([{"pos": Vector3.ZERO}])
	assert_int(SoloController.alive_bearers_of(bare, "Bash")).is_equal(-1)


func test_nearest_model_gap_asks_the_core() -> void:
	var u := _unit([
		{"pos": Vector3(INCH, 0, 0)},
		{"pos": Vector3(3.0 * INCH, 0, 0)},
		{"alive": false, "pos": Vector3.ZERO},
	])
	var solo: SoloController = auto_free(SoloController.new())
	var probe := CoreProbe.new()
	probe.gap_answer = 9.5
	AiEv.core = probe
	assert_float(solo._nearest_model_gap_to_in(u, Vector3.ZERO)).override_failure_message(
		"the nearest-model gap did not ask the core").is_equal(9.5)
	AiEv.core = _core_before
	assert_array(probe.gap_asks).has_size(1)
	if probe.gap_asks.size() == 1:
		assert_array((probe.gap_asks[0] as Dictionary)["positions"] as Array).has_size(2)
		assert_vector((probe.gap_asks[0] as Dictionary)["point"]).is_equal(Vector3.ZERO)
	assert_float(solo._nearest_model_gap_to_in(u, Vector3.ZERO)).is_equal_approx(1.0, 1e-6)
	var empty := _unit([])
	assert_bool(is_inf(solo._nearest_model_gap_to_in(empty, Vector3.ZERO))).is_true()


func test_already_active_asks_the_core_and_skips_spent_records() -> void:
	AiActRecorder.rules_epoch = 95
	var cand := _unit([])
	cand.unit_properties["spell_records"] = []
	var fields := {"spell": "Ward", "hit_mod": 0, "def_mod": 1, "duration": "round"}
	var probe := CoreProbe.new()
	probe.active_answer = true
	AiEv.core = probe
	assert_bool(SoloController._already_active(cand, fields)).override_failure_message(
		"the already-active check did not ask the core").is_true()
	AiEv.core = _core_before
	assert_array(probe.active_asks).has_size(1)
	if not probe.active_asks.is_empty():
		var ask: Dictionary = probe.active_asks[0]
		assert_dict(ask["rec"] as Dictionary).is_equal(fields)
		assert_array(ask["held"] as Array).is_empty()
		assert_int(int(ask["epoch"])).is_equal(95)
	var held := {"spell": "Ward", "hit_mod": 0, "def_mod": 1, "duration": "round", "granted_to": [7], "used": false}
	cand.unit_properties["spell_records"] = [held]
	assert_bool(SoloController._already_active(cand, fields)).is_true()
	var spent := held.duplicate()
	spent["used"] = true
	cand.unit_properties["spell_records"] = [spent]
	assert_bool(SoloController._already_active(cand, fields)).is_false()
	var changed := held.duplicate()
	changed["def_mod"] = 2
	cand.unit_properties["spell_records"] = [changed]
	assert_bool(SoloController._already_active(cand, fields)).is_false()
	cand.unit_properties["spell_records"] = [held]
	AiActRecorder.rules_epoch = 94
	assert_bool(SoloController._already_active(cand, fields)).is_false()
