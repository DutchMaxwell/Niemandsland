extends GdUnitTestSuite
## one-core-move B1 (OpenSpec one-core-move 2.1): the move door `NmlCore.unit_move` answers the core's own executor.
##
## Every Stage A case of the position parity fixture (test/fixtures/position_parity/cases.json: recorded and generated
## Advance, Rush and charge actions with their boards) is asked twice on the same core: through the parity harness's
## `position_action` envelope (`plan_unit_step`, tools/position_parity.gd) and through the door on a captured handle with
## the same board as the game header's terrain. Both run `MoveRules` at the live epoch, so every model lands on the same
## spot (1e-9 m); the core's legality checker refuses exactly the named cases below. On main the door is missing.

const CASES := "res://test/fixtures/position_parity/cases.json"
const EPS_M := 1e-9
## The Stage A cases whose landing by the core's own executor breaks a rule the start did not break (D-PAR1
## ILLEGAL-CHOICE on the core side): the door refuses them, so the table holds the unit. Findings for B2, listed by name so
## a new one and a fixed one both turn this red: a Rush that ends 0.6" inside 1" of an enemy (the four generated boards)
## and one recorded move that ends on a wall band or on another base. A charge the door finishes with the core's close-in
## (`close_in` > 0; GF / AoF 3.6 Charge Moves) is not the envelope's snap landing and is checked for legality only:
## recorded-026 and recorded-141, two charges that stopped inside the target's 1", now close in and are legal. From
## EPOCH_164_CLIMB_LEDGES painted CONTAINER cells carry 2.5" climb ledges (`Terrain::extra_ledges_world_m`), so
## generated-terrain-d3-strider's per-model trim across painted containers splits coherency and is refused as illegal.
const CORE_ILLEGAL := ["generated-board-36x36-rush", "generated-board-44x60-rush", "generated-board-48x48-rush",
	"generated-board-72x48-rush", "generated-terrain-d3-strider", "recorded-046"]

var _core: Object


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null


func _units_of(f: Dictionary) -> Dictionary:
	var out := {}
	for spec in f["units"]:
		out[str(spec["id"])] = {"player": spec["player"], "positions": spec["positions"], "radii": spec["radii"],
			"alive": spec["positions"].size(), "wounds": spec["wounds"], "activated": false, "attached": spec["attached"],
			"attached_to": spec["attached_to"], "dormant": spec["dormant"], "aircraft": spec["aircraft"],
			"charge_no_difficult": spec["charge_no_difficult"], "charge_probe_r": spec["charge_probe_r"],
			"profile": {"unit_id": spec["id"], "name": spec["id"], "quality": 4, "defense": 4,
				"model_count": spec["positions"].size(), "wounds_max": spec["wounds"], "base_shape": spec["base_shape"],
				"base_w_mm": spec["base_w_mm"], "base_d_mm": spec["base_d_mm"], "game_system": spec["game_system"],
				"special_rules": spec["rules"], "weapons": []}}
	return out


## The door's answer and the envelope's for case `f`: [door, envelope] (door {} when the header or capture failed).
func _both(f: Dictionary) -> Array:
	var units := _units_of(f)
	var a: Dictionary = f["action"]
	var state := {"units": units, "round": int(f["round"]), "rounds_total": 4, "scoring": "end_of_round", "objectives": []}
	var profiles := {}
	for key in units:
		profiles[key] = units[key]["profile"]
	var epoch := AiActRecorder.rules_epoch
	if not bool(_core.set_game_header({"profiles": profiles, "terrain": f["terrain"], "knobs": {"rules_epoch": epoch}})):
		return [{"reason": "header: " + str(_core.last_error())}, {}]
	var h: int = _core.capture_plain(state)
	if h == 0:
		return [{"reason": "capture: " + str(_core.last_error())}, {}]
	var dest := Vector3(a["dest"][0], a["dest"][1], a["dest"][2])
	var door: Dictionary = _core.unit_move(h, str(a["unit"]), int(a["kind"]), dest, str(a["target"]), float(a["band_in"]),
		bool(f["fast_planner"]), int(f["fast_planner_guard"]), epoch, false)
	_core.release(h)
	var env: Dictionary = _core.plan_unit_step({"position_action": {"state": state, "terrain": f["terrain"],
		"band_in": a["band_in"], "rules_epoch": epoch,
		"action": {"unit": a["unit"], "kind": a["kind"], "dest": a["dest"], "charge": a["target"]}}},
		bool(f["fast_planner"]), int(f["fast_planner_guard"]))
	return [door, env]


## Largest distance (m) between the door's landing and the envelope's, model by model id; INF when they name other models.
static func _worst(door: Dictionary, env: Dictionary) -> float:
	var ids: Array = door.get("model_ids", [])
	if ids != Array(env.get("model_ids", [])) or (door.get("trails", []) as Array).size() != ids.size():
		return INF
	var worst := 0.0
	for i in ids.size():
		var id := str(ids[i]).rsplit(":", true, 1)
		worst = maxf(worst, ((door["units"][id[0]][int(id[1])] as Vector3) - (env["position_end"][i] as Vector3)).length())
	return worst


func test_the_door_lands_every_stage_a_case_as_the_envelope_and_finds_it_legal() -> void:
	assert_object(_core).override_failure_message("the core extension is not loaded").is_not_null()
	assert_bool(_core.has_method("unit_move")).override_failure_message("NmlCore.unit_move is missing").is_true()
	var cases: Array = JSON.parse_string(FileAccess.get_file_as_string(CASES))["cases"]
	var asked := 0
	var differ: Array = []
	var illegal: Array = []
	var closed_in := 0
	for f in cases:
		if int((f as Dictionary)["action"]["kind"]) == 0:
			continue   # a Hold moves nobody: the door is never asked for one
		var both := _both(f)
		var door: Dictionary = both[0]
		asked += 1
		if not door.has("trails"):
			differ.append("%s: %s" % [f["id"], door.get("reason", "no answer")])
			continue
		if int(door.get("close_in", 0)) > 0:
			closed_in += 1   # the door finished the charge with the core's close-in; the envelope stops at the snap
			if not bool(door["ok"]):
				differ.append("%s: a closed-in charge is refused" % f["id"])
		else:
			var worst := _worst(door, both[1])
			if worst > EPS_M:
				differ.append("%s: %f m" % [f["id"], worst])
		if not (door.get("illegal", []) as Array).is_empty():
			illegal.append(str(f["id"]))
			print("[door] illegal %s %s" % [f["id"], str((door["illegal"] as Array).map(func(e: Dictionary) -> String: return e["kind"]))])
			assert_bool(bool(door["ok"])).override_failure_message("%s: an illegal landing must be refused" % f["id"]).is_false()
	print("[door] stage A cases %d, differ %d, illegal %d, closed in %d" % [asked, differ.size(), illegal.size(), closed_in])
	assert_int(asked).is_greater(300)
	assert_array(differ).override_failure_message("the door differs from the envelope: %s" % str(differ.slice(0, 8))).is_empty()
	illegal.sort()
	assert_array(illegal).override_failure_message("the core's illegal landings changed: %s" % str(illegal)).is_equal(CORE_ILLEGAL)


## The answer carries what the table lands and logs; a refused question names its reason (the table then holds the unit).
func test_the_answer_carries_the_move_facts_and_a_refusal_its_reason() -> void:
	var cases: Array = JSON.parse_string(FileAccess.get_file_as_string(CASES))["cases"]
	var f: Dictionary = cases.filter(func(c: Dictionary) -> bool: return int(c["action"]["kind"]) == 2)[0]
	var door: Dictionary = _both(f)[0]
	for key in ["ok", "units", "trails", "model_ids", "budget_in", "arc_in", "climb_in", "snap_in", "sidestep_spent", "notes",
			"illegal", "reason"]:
		assert_bool(door.has(key)).override_failure_message("answer lacks %s: %s" % [key, str(door.keys())]).is_true()
	for key in ["dangerous_models", "dangerous_dice", "unstable", "stood", "debuff", "goal_in_danger", "goal_in_unstable",
			"stall_through", "flier_cut", "wall_kept", "container_cut", "charge_cut", "charge_torn"]:
		assert_bool((door["notes"] as Dictionary).has(key)).override_failure_message("notes lack " + key).is_true()
	assert_bool(bool(door["ok"])).is_true()
	assert_float(float(door["budget_in"])).is_less_equal(float(f["action"]["band_in"]))
	var h: int = _core.capture_plain({"units": _units_of(f), "round": 1, "rounds_total": 4, "scoring": "end_of_round",
		"objectives": []})
	var refused: Dictionary = _core.unit_move(h, "nobody", 1, Vector3.ZERO, "", 6.0, true, 0, AiActRecorder.rules_epoch, false)
	assert_bool(bool(refused["ok"])).is_false()
	assert_str(str(refused["reason"])).is_equal("unknown unit nobody")
	refused = _core.unit_move(h, str(f["action"]["unit"]), 3, Vector3.ZERO, "nobody", 6.0, true, 0, AiActRecorder.rules_epoch, false)
	assert_str(str(refused["reason"])).is_equal("unknown target nobody")
	_core.release(h)
