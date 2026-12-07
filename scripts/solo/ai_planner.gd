class_name AiPlanner
extends RefCounted
## Core search adapter statics and intent formatter for the Rust planner.
## The GDScript search is retired (one-core-move MV-12);
## this file holds the knob statics read by `AiActRecorder._header_line` / `SoloController._core_plan` and the
## intent-sentence helpers that format the core's pick for the decision log.


const ROLLOUT_TOP_K := 6
static var _tk := 0
static var menu_holders := false
static var _mh_env := -1
static var menu_wide := true
static var _mw_env := -1
static var menu_advance_k := 1
static var _mak_env := -2
static var playout_rush_k := 1
static var _prk_env := -2
static var clock_knob_stamp := {}
static var _ck_env := false


## Pin the search budget for the shipped grade. An explicit NML_TOP_K / NML_HORIZON still wins.
static func set_search_budget(top_k: int, horizon_rounds: int) -> void:
	if OS.get_environment("NML_TOP_K").is_empty():
		_tk = clampi(top_k, 1, 32)
	if OS.get_environment("NML_HORIZON").is_empty():
		_hz = clampi(horizon_rounds, 1, 3)


static func top_k_default() -> int:
	if _tk <= 0:
		var e := OS.get_environment("NML_TOP_K")
		_tk = clampi(int(e), 1, 32) if e != "" else ROLLOUT_TOP_K
	return _tk


static var playout_search := false
static var _po_rich := -1
static func playout_rich() -> bool:
	if _po_rich == -1:
		_po_rich = 0 if OS.get_environment("NML_PLAYOUT_RICH") == "0" else 1
	return _po_rich == 1


static var playout_close_margin := 0.02
static var _po_margin_env := -1.0
static func close_margin() -> float:
	if _po_margin_env == -1.0:
		var e := OS.get_environment("NML_PLAYOUT_MARGIN")
		_po_margin_env = float(e) if e.is_valid_float() else -2.0
	return _po_margin_env if _po_margin_env >= 0.0 else playout_close_margin


const policy_mode := "off"
static var trace: Dictionary = {}
static var trace_enabled := false


## Formats the core pick's intent sentence for the decision log.
static func intent_line(state: Dictionary, best: Dictionary, runner: Dictionary,
		base: float, waits: int, playout_note: String) -> String:
	return _intent(state, best, runner, base) \
		+ " (round played out; %d own kept back)" % waits + playout_note


const ROLLOUT_HORIZON_ROUNDS := 2
static var _hz := 0


static func horizon() -> int:
	if _hz <= 0:
		var e := OS.get_environment("NML_HORIZON")
		_hz = clampi(int(e), 1, 3) if e != "" else ROLLOUT_HORIZON_ROUNDS
	return _hz


static var _tail_cap_env := {}


static func _tail_cap_for(me: int) -> int:
	if not _tail_cap_env.has(me):
		var e := OS.get_environment("NML_PLAYOUT_TAIL_CAP_P%d" % me)
		if e == "":
			e = OS.get_environment("NML_PLAYOUT_TAIL_CAP")
		_tail_cap_env[me] = maxi(int(e), 0) if e != "" else 0
	return int(_tail_cap_env[me])


static var _ire_env := -1


static func imagined_round_end_enabled() -> bool:
	if _ire_env < 0:
		_ire_env = 0 if OS.get_environment("NML_IMAGINED_ROUND_END") == "off" else 1
	return _ire_env == 1


const DEPTH_DISCOUNT := 0.5
static var _dd_env := -1.0


static func depth_discount() -> float:
	if _dd_env < 0.0:
		var raw := OS.get_environment("NML_DEPTH_DISCOUNT")
		_dd_env = DEPTH_DISCOUNT
		if raw.is_valid_float():
			var f := raw.to_float()
			if f > 0.0 and f <= 1.0:
				_dd_env = f
	return _dd_env


static var opener_seat := false
static var opener_by_finish := false
static var brain_knobs := false
static var leaf_opener := false


static func leaf_opener_stamp() -> Dictionary:
	return {"leaf_opener_only": true} if leaf_opener else {}


static var brain_breadth := 0


static func brain_breadth_stamp() -> Dictionary:
	if brain_breadth <= 0:
		return {}
	return {"brain_breadth": brain_breadth, "top_k": brain_breadth}


static var points_strength := false


static func points_knob_stamp() -> Dictionary:
	if not points_strength:
		return {}
	return {"strength_by_points": true}


static var table_fidelity := false


static func table_fidelity_stamp() -> Dictionary:
	if not table_fidelity:
		return {}
	return {"table_fidelity": true}


static var _seat_env := -1


static func seat_mode() -> int:
	if _seat_env < 0:
		var raw := OS.get_environment("NML_SEAT_DEPTH")
		_seat_env = 1 if raw == "on" else (2 if raw == "inv" else 0)
	return _seat_env


static var no_end_threat := false


static func _intent(state: Dictionary, best: Dictionary, runner: Dictionary,
		base: float) -> String:
	var txt := "%s: %s — win %.2f → %.2f" % [_name_of(state, str(best["unit_key"])),
		_describe(state, best["action"]), base, float(best["score"])]
	if not runner.is_empty():
		txt += "; over %s: %s (%.2f)" % [_name_of(state, str(runner["unit_key"])),
			_describe(state, runner["action"]), float(runner["score"])]
	return txt


static func _describe(state: Dictionary, action: Dictionary) -> String:
	var kind := int(action.get("kind", AiDecision.Action.HOLD))
	if kind == AiDecision.Action.CHARGE:
		return "charge %s" % _name_of(state, str(action["charge"]))
	if kind == AiDecision.Action.RUSH:
		var obs: Array = state["objectives"]
		for i in range(obs.size()):
			if (obs[i] as Dictionary)["pos"] == action.get("dest"):
				return "rush objective %d" % (i + 1)
		return "rush"
	if kind == AiDecision.Action.ADVANCE:
		return _advance_label(state, action)
	if action.has("shoot"):
		return "hold and shoot %s" % _name_of(state, str(action["shoot"]))
	return "hold"


static func _advance_label(state: Dictionary, action: Dictionary) -> String:
	var key := str(action.get("unit", ""))
	var dest = action.get("dest")
	var threat := _nearest_enemy(state, key) if state["units"].has(key) else ""
	if threat == "" or not (dest is Vector3):
		return "advance"
	var from: Vector3 = _centre(state["units"][key])
	var foe: Vector3 = _centre(state["units"][threat])
	if (dest as Vector3).distance_to(foe) < from.distance_to(foe):
		return "advance and shoot %s" % _name_of(state, str(action["shoot"])) if action.has("shoot") else "advance"
	return "fall back"


static func _name_of(state: Dictionary, key: String) -> String:
	return ((state["units"][key] as Dictionary)["unit"] as GameUnit).get_name()


static func menu_wide_on() -> bool:
	if _mw_env < 0:
		var e := OS.get_environment("NML_MENU_WIDE")
		_mw_env = 1 if e == "1" else (0 if e == "0" else 2)
		if _mw_env == 1:
			menu_wide = true
		elif _mw_env == 0:
			menu_wide = false
	return menu_wide


static func menu_advance_k_on() -> int:
	if _mak_env == -2:
		var e := OS.get_environment("NML_MENU_ADVANCE_K")
		if e.is_valid_int():
			menu_advance_k = clampi(int(e), 1, 8)
		_mak_env = 0
	return menu_advance_k


static func clock_knobs() -> Dictionary:
	if not _ck_env:
		_ck_env = true
		var e := OS.get_environment("NML_POOL_WALL_MS")
		if e.is_valid_int():
			clock_knob_stamp["pool_wall_ms"] = clampi(int(e), 0, 60000)
	return clock_knob_stamp


static func playout_rush_k_on() -> int:
	if _prk_env == -2:
		var e := OS.get_environment("NML_PLAYOUT_RUSH_K")
		if e.is_valid_int():
			playout_rush_k = clampi(int(e), 1, 4)
		_prk_env = 0
	return playout_rush_k


static func _menu_holders_on() -> bool:
	if _mh_env < 0:
		_mh_env = 1 if OS.get_environment("NML_MENU_HOLDERS") == "1" else 0
		if _mh_env == 1:
			menu_holders = true
	return menu_holders


static func _centre(su: Dictionary) -> Vector3:
	var c := Vector3.ZERO
	var ps: Array = su["positions"]
	for p in ps:
		c += p as Vector3
	return c / maxi(ps.size(), 1)


static func _enemy_keys(state: Dictionary, key: String) -> Array:
	var player: int = int((state["units"][key] as Dictionary)["player"])
	var out: Array = []
	for k in state["units"]:
		var su: Dictionary = state["units"][k]
		if int(su["player"]) != player and int(su["alive"]) > 0:
			out.append(k)
	return out


static func _nearest_enemy(state: Dictionary, key: String) -> String:
	var su: Dictionary = state["units"][key]
	var best := ""
	var best_d := INF
	for ek in _enemy_keys(state, key):
		var d := BattleSim.dist_in(su["positions"], (state["units"][ek] as Dictionary)["positions"])
		if d < best_d:
			best_d = d
			best = str(ek)
	return best
