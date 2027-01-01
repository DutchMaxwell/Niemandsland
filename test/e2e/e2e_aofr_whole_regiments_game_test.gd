extends GdUnitTestSuite
## One whole Age of Fantasy: Regiments game between two computer seats, played from the real
## import and deployment through the live both-AI driver to the scored summary. After every
## activation the table's block pose and living models are held against the rules core's state.
## Every real mismatch is printed as one RESULT line; nothing in production is changed.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const Import := preload("res://test/support/army_import_flow.gd")
const PlaceMatch := preload("res://test/support/regiment_place_match.gd")
const INCH := 0.0254
const GRADE := "daemmerung"
const WATCHDOG_SEC := 600
const POS_TOL_M := 0.001
const ANCHOR_TOL_M := 0.001
const YAW_TOL_RAD := 0.002
const DIFF_MAX := 200
const DIFF_LINE_MAX := 400
const LOG_FLOOD_BYTES := 20 * 1024 * 1024
const CAMPAIGN_TERRAIN_FROM := 361025


## Captures error lines (push_error) with the round they were raised in, so a landing split is a fault row.
class ErrLogger extends Logger:
	var rows: Array = []
	var round_of: Callable = Callable()

	func _round_now() -> int:
		return int(round_of.call()) if round_of.is_valid() else 0

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String,
			_editor_notify: bool, _error_type: int, _script_backtrace: Array) -> void:
		rows.append({"line": rationale if not rationale.is_empty() else code, "round": _round_now()})

	func _log_message(message: String, error: bool) -> void:
		if error:
			rows.append({"line": message, "round": _round_now()})


## Records the core's answer to every move/step/release, so the table can be held against it.
class ProbeCore extends NmlCore:
	var done_snap := {}
	var done_unit := ""
	var move_snap := {}
	var move_unit := ""
	var release_snap := {}

	@warning_ignore("native_method_override")
	func step_activation(h: int, unit: String, transcript: Array, enforce: bool) -> Dictionary:
		var r: Dictionary = super.step_activation(h, unit, transcript, enforce)
		if str(r.get("step", "")) == "done":
			var nh := int(r.get("handle", 0))
			if nh != 0:
				done_snap = plain_of(nh).duplicate(true)
				done_unit = unit
		return r

	@warning_ignore("native_method_override")
	func unit_move(h: int, unit: String, kind: int, dest: Vector3, target: String, band_in: Variant, fast: bool,
			guard: int, rules_epoch: int, player: bool) -> Dictionary:
		var pre: Dictionary = plain_of(h)
		var r: Dictionary = super.unit_move(h, unit, kind, dest, target, band_in, fast, guard, rules_epoch, player)
		if bool(r.get("ok", false)) and not pre.is_empty():
			_overlay_move(pre, r)
			move_snap = pre.duplicate(true)
			move_unit = unit
		return r

	@warning_ignore("native_method_override")
	func release(h: int) -> void:
		if h != 0:
			var pre: Dictionary = plain_of(h)
			if not pre.is_empty():
				release_snap = pre.duplicate(true)
		super.release(h)

	func _overlay_move(pre: Dictionary, r: Dictionary) -> void:
		var units: Dictionary = pre.get("units", {})
		var answer_units: Variant = r.get("units", {})
		if answer_units is Dictionary:
			for key in (answer_units as Dictionary):
				var uid := str(key)
				if not units.has(uid):
					continue
				var row: Dictionary = units[uid]
				var positions: Array = []
				for p in (answer_units[key] as Array):
					positions.append([p.x, p.y, p.z])
				row["positions"] = positions
		var pose: Variant = r.get("pose", {})
		if pose is Dictionary and not (pose as Dictionary).is_empty():
			var pkey := str((pose as Dictionary).get("unit", ""))
			if units.has(pkey):
				var prow: Dictionary = units[pkey]
				prow["facing"] = float((pose as Dictionary).get("facing", 0.0))
				var a: Variant = (pose as Dictionary).get("anchor", null)
				if a is Vector3:
					prow["anchor"] = [(a as Vector3).x, (a as Vector3).y, (a as Vector3).z]

	## The state the core holds after the activation that just ended. Priority: a completed step,
	## then the landing of its move, then the state of its activation handle before release.
	func expected() -> Dictionary:
		var out := {}
		var source := ""
		var unit := ""
		if not done_snap.is_empty():
			out = done_snap
			source = "step"
			unit = done_unit
		elif not move_snap.is_empty():
			out = move_snap
			source = "move"
			unit = move_unit
		elif not release_snap.is_empty():
			out = release_snap
			source = "release"
		if not out.is_empty():
			out = out.duplicate(true)
			out["_probe_source"] = source
			out["_probe_unit"] = unit
		done_snap = {}
		done_unit = ""
		move_snap = {}
		move_unit = ""
		release_snap = {}
		return out


var _before: Array
var _runner: GdUnitSceneRunner
var _main: Node
var _armies: OPRArmyManager
var _solo: SoloController
var _probe: ProbeCore
var _epoch: int
var _tree: SceneTree

var _log: Array = []
var _dice_records: Array = []
var _activations_started := 0
var _activations_done := 0
var _charges := 0
var _pivots := 0
var _turns := 0
var _lost_models := 0
var _lost_ranks := 0
var _morale_rolls := 0
var _spell_morale_rolls := 0
var _prev_hosts := {}
var _diff_rows: Array = []
var _off_field_skipped: Dictionary = {}
var _refusals_before := 0
var _runs_before := 0
var _charges_before := 0
var _sides_activated := {}
var _actions := {}
var _watch_token := 0
var _finished := false
var _on_hang: Callable = func() -> void:
	_tree.quit(2)
var _hung := false
var _last_activation_ms := 0
var _campaign_meta: Dictionary = {}
var _campaign_points := 0
var _campaign_terrain: Dictionary = {}
var _terrain_rule_lines: Array = []
var _terrain_dangerous_tests := 0
var _terrain_difficult_slowed := 0
var _terrain_charge_wall_short := 0
var _terrain_wall_stops := 0
var _game_emitted := false
var _activation_rows: Array = []
var _seed := 20261228
var _melee_lines := 0
var _planting := false
var _head := ""
var _err_log = null
var _err_log_on := false
var _err_seen := 0
var _land_delta_lines := 0
var _diff_more := false
var _diff_keys: Dictionary = {}
var _log_flood := false
var _campaign_mode := false
var _campaign_ok := true
var _campaign_error := ""
var _casts := 0
var _brain_refusals := 0
var _script_errors: Array = []
var _landing_gaps: Array = []
var _game_done := false
var _start_ms := 0
var _last_activation := ""
var _act_actor_name := ""
var _act_verb := ""
var _act_moved := true
var _act_turn_only := false
var _act_member_names := {}


static func _case_rows() -> Array:
	var f := OS.get_environment("NML_GAMES_FILE").strip_edges()
	if f.is_empty():
		return [[20261228], [20261229], [20261230]]
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(f))
	var out: Array = []
	if parsed is Array:
		for row in (parsed as Array):
			if row is Dictionary and (row as Dictionary).has("seed"):
				out.append([int((row as Dictionary)["seed"])])
	return out


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	_log.clear()
	_dice_records.clear()
	_activations_started = 0
	_activations_done = 0
	_charges = 0
	_pivots = 0
	_turns = 0
	_lost_models = 0
	_lost_ranks = 0
	_morale_rolls = 0
	_spell_morale_rolls = 0
	_melee_lines = 0
	_land_delta_lines = 0
	_diff_more = false
	_diff_keys.clear()
	_log_flood = false
	_err_log = null
	_err_log_on = false
	_err_seen = 0
	_campaign_mode = false
	_campaign_ok = true
	_campaign_error = ""
	_casts = 0
	_brain_refusals = 0
	_script_errors.clear()
	_landing_gaps.clear()
	_game_done = false
	_start_ms = 0
	_last_activation = ""
	_act_actor_name = ""
	_act_verb = ""
	_act_moved = true
	_act_turn_only = false
	_act_member_names = {}
	_prev_hosts = {}
	_diff_rows.clear()
	_off_field_skipped.clear()
	_activation_rows.clear()
	_sides_activated = {}
	_actions = {}
	_finished = false
	_hung = false
	_last_activation_ms = 0
	_campaign_meta = {}
	_campaign_points = 0
	_campaign_terrain = {}
	_terrain_rule_lines.clear()
	_terrain_dangerous_tests = 0
	_terrain_difficult_slowed = 0
	_terrain_charge_wall_short = 0
	_terrain_wall_stops = 0
	_game_emitted = false
	var env_epoch := OS.get_environment("NML_REGIMENTS_GAME_EPOCH").strip_edges()
	AiActRecorder.rules_epoch = int(env_epoch) if env_epoch.is_valid_int() else 265
	_tree = get_tree()
	Boot.arm_harness_mode()
	_before = Boot.root_children(_tree)
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await Boot.settle(_tree, 6)
	_armies = _main.opr_army_manager


func after_test() -> void:
	_watch_token += 1
	if _err_log_on and _err_log != null:
		OS.remove_logger(_err_log)
		_err_log_on = false
	if _solo != null:
		_solo.decision_sink = Callable()
	CoreActivation.reset_all(_main)
	SoloController.mission_reset("end", {})
	Boot.free_stray_root_nodes(_tree, _before)
	AiActRecorder.rules_epoch = _epoch


func _unit_rows(path: String, names: Array) -> Array:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_object(data).override_failure_message("fixture missing: %s" % path).is_not_null()
	var wanted := {}
	for n in names:
		wanted[str(n)] = true
	var out: Array = []
	for u in (data as Dictionary).get("units", []):
		if wanted.has(str((u as Dictionary).get("name", ""))):
			out.append((u as Dictionary).duplicate(true))
	return out


func _list(id: String, title: String, rows: Array) -> OPRApiClient.OPRArmy:
	var army := _armies.api_client.build_army_offline({
		"id": id, "name": title, "gameSystem": "aofr", "units": rows,
	})
	assert_object(army).override_failure_message("import produced no army for %s" % title).is_not_null()
	army.player_id = 1 if id == "regiments_p1" else 2
	return army


func _wait_regiments() -> bool:
	var until := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < until:
		if _armies.settle_regiment_drops():
			_armies.settle_spawn_drop()
			if _armies.regiments.size() >= 5:
				return true
		await _tree.process_frame
	return false


func _install_probe() -> void:
	_probe = ProbeCore.new()
	_probe.set_repo_root(CoreAssets.root())
	_probe.set_seams(BattleSim.spacing_enabled(), BattleSim.cast_phase_enabled())
	var brain := "res://" + CoreAssets.FILES[CoreAssets.FILES.size() - 2]
	var brain_loaded := false
	if _probe.has_method("set_brain_onnx") and FileAccess.file_exists(brain):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(brain.get_basename() + ".json"))
		var meta: Dictionary = parsed if parsed is Dictionary else {}
		if bool(_probe.set_brain_onnx(FileAccess.get_file_as_bytes(brain), str(meta.get("sha256", "")))):
			_solo.shipped_brain_sha = str(meta.get("sha256", ""))
			brain_loaded = true
	if not brain_loaded:
		print("BRAIN: no evaluator in this core; the game plays on with plain picks")
	_solo._core_node = _probe


func _arm_watchdog(label: String, seconds: int) -> void:
	_watch_token += 1
	var token := _watch_token
	var tree := _tree
	(func() -> void:
		await tree.create_timer(float(seconds)).timeout
		if token != _watch_token or _finished:
			return
		var base_ms := _last_activation_ms if _last_activation_ms > 0 else _start_ms
		var since := maxf(0.0, (Time.get_ticks_msec() - base_ms) / 1000.0)
		printerr("RESULT timeout seed=%d round=%d last_activation=%s seconds=%.1f" % [
			_seed, _round(), _last_activation, since])
		_hung = true
		if _campaign_mode:
			_campaign_ok = false
			_campaign_error = "hung at %s" % _last_activation
		_campaign_emit(_campaign_meta, _campaign_points, _campaign_error if _campaign_mode else "hung")
		_on_hang.call()).call()


func _round() -> int:
	return int(_main.opr_army_manager.current_round) if _main != null else 0


func _on_log_entry(entry: Dictionary) -> void:
	var text := str(entry.get("text", ""))
	_log.append(text)
	if text.contains("Melee result"):
		_melee_lines += 1
	if _terrain_rule_lines.size() < 8 and (text.contains("Dangerous terrain") or text.contains("stops short")
			or text.contains("own side of a wall") or text.contains("Difficult Terrain:") or text.contains("Unstable ruins")
			or text.contains("charge ends") or text.contains("may not cross a wall")):
		_terrain_rule_lines.append(text)
	if _campaign_terrain_wanted(_seed):
		var low := text.to_lower()
		if low.contains("dangerous terrain test") or (low.contains("dangerous terrain") and low.contains("takes") and low.contains("test")):
			_terrain_dangerous_tests += 1
		if text.contains("Difficult Terrain:") and text.contains("moves at most"):
			_terrain_difficult_slowed += 1
		if text.contains("the charge ends short of") or text.contains("charge ends square on"):
			_terrain_charge_wall_short += 1
		if low.contains("wall") and (low.contains("stops short") or low.contains("may not cross")
				or low.contains("stand on impassable terrain or on a wall")):
			_terrain_wall_stops += 1


func _on_ai_unit_activated(unit: GameUnit) -> void:
	_activations_started += 1
	_diff_keys.clear()
	if unit == null:
		return
	var slot := int(unit.unit_properties.get("player_id", 0))
	_sides_activated[slot] = true
	var report: Dictionary = _solo.last_report
	var action := int(report.get("action", -1)) if report.get("unit") == unit else -1
	_actions[unit.unit_id] = action
	if action == int(AiDecision.Action.CHARGE):
		_charges += 1
	_act_actor_name = unit.get_name()
	_act_verb = AiDecision.action_name(action) if action >= 0 else "?"
	_act_moved = bool(report.get("moved", true))
	_act_turn_only = false
	_act_member_names = {}
	var host: GameUnit = unit
	if host.is_attached():
		host = host.get_attached_to() as GameUnit
	if host != null:
		_act_member_names[host.get_name()] = true
		for h in host.get_attached_heroes():
			var hg := h as GameUnit
			if hg != null:
				_act_member_names[hg.get_name()] = true
		var reg: Variant = _armies.regiments.get(host.unit_id)
		if reg is Regiment and is_instance_valid((reg as Regiment).tray) and _prev_hosts.has(host.unit_id):
			var prev: Dictionary = _prev_hosts[host.unit_id]
			var tray: RegimentTray = (reg as Regiment).tray
			var now := Vector2(tray.global_position.x, tray.global_position.z)
			var was: Variant = prev.get("center", null)
			var yaw_now := float(tray.core_pose().get("facing", 0.0))
			if was is Vector2:
				var drift: float = now.distance_to(was as Vector2)
				var turned: bool = absf(angle_difference(float(prev.get("facing", yaw_now)), yaw_now)) > YAW_TOL_RAD
				_act_turn_only = turned and drift <= 0.1 * INCH + 0.0005
				if _act_turn_only:
					_turns += 1
	_last_activation = "seq=%d round=%d unit=%s action=%s" % [
		_activations_started, _round(), _act_actor_name, _act_verb]
	_last_activation_ms = Time.get_ticks_msec()
	_arm_watchdog("activation", WATCHDOG_SEC)


func _on_decision(rec: Dictionary) -> void:
	var kind_rec := str(rec.get("kind", ""))
	if kind_rec == "cast":
		_casts += 1
	elif kind_rec == "action":
		var d: Variant = rec.get("data", {})
		if d is Dictionary and (d as Dictionary).has("declined"):
			_brain_refusals += 1
	if kind_rec != "dice":
		return
	var kind := str(rec.get("roll_kind", ""))
	if kind.contains("morale"):
		_dice_records.append(rec.duplicate(true))
		if kind == "spell_morale":
			_spell_morale_rolls += 1
		else:
			_morale_rolls += 1


func _vec2s(arr: Variant) -> Array:
	var out: Array = []
	if arr is Array:
		for p in (arr as Array):
			if p is Array and (p as Array).size() >= 3:
				out.append(Vector2(float(p[0]), float(p[2])))
			elif p is Vector3:
				out.append(Vector2(p.x, p.z))
	return out


func _arr3(v: Variant) -> Variant:
	if v is Vector3:
		return [v.x, v.y, v.z]
	if v is Array and (v as Array).size() >= 3:
		return [float(v[0]), float(v[1]), float(v[2])]
	return null


func _table_positions(gu: GameUnit) -> Array:
	var out: Array = []
	for m in gu.get_alive_models():
		var mi := m as ModelInstance
		if mi != null and mi.node != null and is_instance_valid(mi.node):
			out.append(Vector2(mi.node.global_position.x, mi.node.global_position.z))
	return out


## Every CoreActivation.land_delta push_error is a fault row, even when the pose audit itself agrees.
func _consume_err_rows() -> void:
	if _err_log == null:
		return
	var rows: Array = _err_log.rows
	while _err_seen < rows.size():
		var row: Dictionary = rows[_err_seen] as Dictionary
		_err_seen += 1
		var line := str(row.get("line", ""))
		if line.contains("LANDING-GAP"):
			if not _landing_gaps.has(line):
				_landing_gaps.append(line)
			continue
		if line.contains("SCRIPT ERROR") or line.contains("Parse Error"):
			if not _script_errors.has(line):
				_script_errors.append(line)
			continue
		_land_delta_diffs([row])


## Only real engine errors (`push_error`'s message starts with the rule prefix), never our own
## RESULT line, and one difference per activation for the same unit/field/values/action/round.
static func collect_land_deltas(rows: Array, seq: int, action_name: String, seen: Dictionary) -> Array:
	var out: Array = []
	for r in rows:
		if not r is Dictionary:
			continue
		var row: Dictionary = r as Dictionary
		var line := str(row.get("line", "")).strip_edges()
		if line.begins_with("ERROR: "):
			line = line.substr(7)
		if not line.begins_with("CoreActivation.land_delta:"):
			continue
		var body := line.substr("CoreActivation.land_delta:".length()).strip_edges()
		var unit := body
		var field := "land_delta"
		if body.contains(" differs "):
			var head := body.get_slice(" differs ", 0)
			var dot := head.rfind(".")
			if dot > 0:
				unit = head.substr(0, dot)
				field = head.substr(dot + 1)
			else:
				unit = head
		var tv := line
		var cv := "differs"
		if body.contains("table ") and body.contains("core "):
			tv = body.get_slice("table ", 1).get_slice(",", 0).strip_edges().trim_suffix(")")
			cv = body.get_slice("core ", 1).strip_edges().trim_suffix(")").trim_suffix(",")
		var key := "%d|%d|%s|%s|%s|%s|%s" % [seq, int(row.get("round", 0)), unit, field, action_name, tv, cv]
		if seen.has(key):
			continue
		seen[key] = true
		out.append({"round": int(row.get("round", 0)), "unit": unit, "field": "land_delta:" + field,
			"table": tv, "core": cv})
	return out


func _land_delta_diffs(rows: Array) -> void:
	for d in collect_land_deltas(rows, _activations_started, _act_verb, _diff_keys):
		var row: Dictionary = d as Dictionary
		_land_delta_lines += 1
		_diff(int(row["round"]), str(row["unit"]), str(row["field"]), "activation", row["table"], row["core"])


func _diff(round_no: int, unit_name: String, field: String, action: String, table_v: Variant, core_v: Variant) -> void:
	if _diff_rows.size() >= DIFF_MAX:
		if not _diff_more:
			_diff_more = true
			if not _planting:
				printerr("more differences not listed")
		return
	var row := {"round": round_no, "unit": unit_name, "field": field, "action": action,
		"table": str(table_v), "core": str(core_v), "seq": _activations_done,
		"actor": _act_actor_name, "verb": _act_verb, "moved": _act_moved,
		"turn_only": _act_turn_only, "belongs": _act_member_names.has(unit_name)}
	_diff_rows.append(row)
	if _planting:
		return
	var line := "RESULT seed=%d round=%d unit=%s action=%s field=%s table=%s core=%s" % [
		_seed, round_no, unit_name, action, field, str(table_v), str(core_v)]
	if line.length() > DIFF_LINE_MAX:
		line = line.substr(0, DIFF_LINE_MAX)
	printerr(line)


static func _core_off_field(core_row: Dictionary) -> bool:
	if bool(core_row.get("dormant", false)):
		return true
	var alive := int(core_row.get("alive", -1))
	var positions: Variant = core_row.get("positions", [])
	return alive > 0 and positions is Array and (positions as Array).is_empty()


func _audit(expected: Dictionary, round_no: int) -> void:
	var action := "activation"
	for u in _armies.get_all_game_units():
		var host := u as GameUnit
		if host == null or host.is_attached():
			continue
		var members: Array = [host]
		members.append_array(host.get_attached_heroes())
		var tray: RegimentTray = null
		var reg: Variant = _armies.regiments.get(host.unit_id)
		if reg is Regiment and is_instance_valid((reg as Regiment).tray):
			tray = (reg as Regiment).tray
		for m in members:
			var gu := m as GameUnit
			if gu == null:
				continue
			var table_alive := gu.get_alive_models().size()
			var core_row: Dictionary = {}
			var core_units: Dictionary = expected.get("units", {})
			if core_units.has(gu.unit_id) and core_units[gu.unit_id] is Dictionary:
				core_row = core_units[gu.unit_id]
			if not core_row.is_empty() and SoloController.off_field(gu) and _core_off_field(core_row) \
					and (table_alive > 0 or int(core_row.get("alive", 0)) > 0):
				_off_field_skipped[gu.unit_id] = gu.get_name()
				continue
			if table_alive == 0 and core_row.is_empty():
				continue
			if core_row.is_empty():
				_diff(round_no, gu.get_name(), "missing_row", action, "alive=%d" % table_alive, "absent")
				continue
			var core_alive := int(core_row.get("alive", -1))
			if core_alive >= 0 and core_alive != table_alive:
				_diff(round_no, gu.get_name(), "alive", action, table_alive, core_alive)
			var tp := _table_positions(gu)
			var cp := _vec2s(core_row.get("positions", []))
			if tp.size() != cp.size():
				_diff(round_no, gu.get_name(), "positions.count", action, tp.size(), cp.size())
			else:
				var places := PlaceMatch.compare(tp, cp, POS_TOL_M)
				if not bool(places["ok"]):
					var worst: Dictionary = places["worst"]
					var dist_mm := float(worst.get("distance", INF)) * 1000.0
					_diff(round_no, gu.get_name(), "positions[dist=%.3fmm]" % dist_mm, action,
						worst.get("table"), worst.get("core"))
			if m == host and table_alive > 0:
				if tray == null:
					_diff(round_no, gu.get_name(), "tray", action, "none", "present")
				else:
					var pose: Dictionary = tray.core_pose()
					if pose.is_empty():
						_diff(round_no, gu.get_name(), "pose", action, "empty", "present")
					else:
						if not core_row.has("facing"):
							_diff(round_no, gu.get_name(), "facing", action, pose.get("facing", 0.0), "absent")
						else:
							var tf := float(pose.get("facing", 0.0))
							var cf := float(core_row.get("facing", 0.0))
							if absf(angle_difference(tf, cf)) > YAW_TOL_RAD:
								_diff(round_no, gu.get_name(), "facing", action, tf, cf)
						if not core_row.has("anchor"):
							_diff(round_no, gu.get_name(), "anchor", action, pose.get("anchor", Vector3.ZERO), "absent")
						else:
							var ta: Vector3 = pose.get("anchor", Vector3.ZERO)
							var ca: Variant = _arr3(core_row.get("anchor", null))
							if ca == null:
								_diff(round_no, gu.get_name(), "anchor", action, ta, core_row.get("anchor"))
							else:
								var tv := Vector3(ta.x, ta.y, ta.z)
								var cv := Vector3(float(ca[0]), float(ca[1]), float(ca[2]))
								if tv.distance_to(cv) > ANCHOR_TOL_M:
									_diff(round_no, gu.get_name(), "anchor", action, tv, cv)
						if not core_row.has("frontage"):
							_diff(round_no, gu.get_name(), "frontage", action, int(pose.get("frontage", 0)), "absent")
						elif int(pose.get("frontage", 0)) != int(core_row.get("frontage", -1)):
							_diff(round_no, gu.get_name(), "frontage", action, int(pose.get("frontage", 0)), int(core_row.get("frontage", -1)))
						if not core_row.has("start_models"):
							_diff(round_no, gu.get_name(), "start_models", action, int(pose.get("start_models", 0)), "absent")
						elif int(pose.get("start_models", 0)) != int(core_row.get("start_models", -1)):
							_diff(round_no, gu.get_name(), "start_models", action, int(pose.get("start_models", 0)), int(core_row.get("start_models", -1)))
		# pivot and rank bookkeeping on the host itself
		if tray != null:
			var alive := host.get_alive_models().size()
			var front := maxi(tray.frontage, 1)
			var ranks := int(ceil(float(alive) / float(front)))
			var pose_now: Dictionary = tray.core_pose()
			var yaw := float(pose_now.get("facing", 0.0))
			if _prev_hosts.has(host.unit_id):
				var prev: Dictionary = _prev_hosts[host.unit_id]
				if alive < int(prev.get("alive", alive)):
					_lost_models += int(prev["alive"]) - alive
				if ranks < int(prev.get("ranks", ranks)):
					_lost_ranks += int(prev["ranks"]) - ranks
				if absf(angle_difference(float(prev.get("facing", yaw)), yaw)) > 0.01:
					_pivots += 1
			_prev_hosts[host.unit_id] = {"alive": alive, "ranks": ranks, "facing": yaw,
				"center": Vector2(tray.global_position.x, tray.global_position.z)}


func _pose_values(pose: Dictionary) -> Dictionary:
	var out := {}
	if pose.has("facing"):
		out["facing"] = snappedf(float(pose["facing"]), 0.0001)
	if pose.has("anchor"):
		var a: Variant = pose["anchor"]
		if a is Vector3:
			out["anchor"] = [snappedf((a as Vector3).x, 0.0001), snappedf((a as Vector3).y, 0.0001), snappedf((a as Vector3).z, 0.0001)]
		elif a is Array and (a as Array).size() >= 3:
			out["anchor"] = [snappedf(float(a[0]), 0.0001), snappedf(float(a[1]), 0.0001), snappedf(float(a[2]), 0.0001)]
	if pose.has("frontage"):
		out["frontage"] = int(pose["frontage"])
	if pose.has("start_models"):
		out["start_models"] = int(pose["start_models"])
	return out


func _state_values(unit: GameUnit, expected: Dictionary) -> Dictionary:
	var host := unit
	if host != null and host.is_attached():
		host = host.get_attached_to() as GameUnit
	if host == null:
		return {}
	var members: Array = [host]
	members.append_array(host.get_attached_heroes())
	var table := {}
	var core := {}
	var rows: Dictionary = expected.get("units", {})
	for m in members:
		var gu := m as GameUnit
		if gu == null:
			continue
		var tid := gu.unit_id
		var trow := {"alive": gu.get_alive_models().size()}
		if gu == host:
			var r: Variant = _armies.regiments.get(host.unit_id)
			if r is Regiment and is_instance_valid((r as Regiment).tray):
				trow.merge(_pose_values((r as Regiment).tray.core_pose()))
		table[tid] = trow
		if rows.has(tid) and rows[tid] is Dictionary:
			var crow: Dictionary = rows[tid]
			var vals := {"alive": int(crow.get("alive", -1)),
				"positions": (crow.get("positions", []) as Array).size()}
			vals.merge(_pose_values(crow))
			core[tid] = vals
		else:
			core[tid] = "absent"
	return {"table": table, "core": core}


func _on_activation_done(unit: GameUnit) -> void:
	_activations_done += 1
	_consume_err_rows()
	var expected: Dictionary = _probe.expected()
	var before_diffs := _diff_rows.size()
	if expected.is_empty():
		_diff(_round(), unit.get_name() if unit != null else "?", "snapshot", "activation", "table", "absent")
	else:
		_audit(expected, _round())
	var action_id := int(_actions.get(unit.unit_id, -1)) if unit != null else -1
	var action := AiDecision.action_name(action_id) if action_id >= 0 else "?"
	var vals := _state_values(unit, expected)
	var row := {"seq": _activations_done, "unit": unit.unit_id if unit != null else "",
		"name": unit.get_name() if unit != null else "?", "round": _round(),
		"side": int(unit.unit_properties.get("player_id", 0)) if unit != null else 0,
		"action": action, "has_snapshot": not expected.is_empty(),
		"refusals": CoreActivation.ai_refusals - _refusals_before,
		"diffs": _diff_rows.size() - before_diffs,
		"table": vals.get("table", {}), "core": vals.get("core", {})}
	_activation_rows.append(row)
	printerr("RESULT_ACT seed=%d seq=%d round=%d side=%d unit=%s action=%s table=%s core=%s refusals=%d diffs=%d" % [
		_seed, int(row["seq"]), int(row["round"]), int(row["side"]), str(row["name"]), action,
		JSON.stringify(row["table"]), JSON.stringify(row["core"]), int(row["refusals"]), int(row["diffs"])])


func _validate_rows(rows: Array, started: int) -> String:
	if rows.size() != started:
		return "activation rows=%d, starts=%d" % [rows.size(), started]
	for i in rows.size():
		var row: Dictionary = rows[i]
		if int(row.get("seq", -1)) != i + 1:
			return "row %d has seq %s (gap or duplicate)" % [i, str(row.get("seq", "?"))]
		if str(row.get("unit", "")).is_empty():
			return "row %d has no unit" % i
		if not bool(row.get("has_snapshot", false)):
			return "row %d (%s) has no core snapshot" % [i, str(row.get("name", "?"))]
		if int(row.get("refusals", 0)) != 0:
			return "row %d (%s) saw a refusal" % [i, str(row.get("name", "?"))]
	return ""


func _refusal_ok(refusals: int) -> bool:
	return refusals == 0


func _turn_in_place_ok(turns: int) -> bool:
	return turns > 0


func _bounded_wait(condition: Callable, seconds: float) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		if bool(condition.call()):
			return true
		await _tree.process_frame
	return bool(condition.call())


func _planted_faults() -> void:
	# Capture the settled table as the expected state, then break one thing at a time.
	_planting = true
	var h := CoreActivation.capture_sc(_solo)
	assert_int(h).override_failure_message("fixture: no capture for planted faults").is_not_zero()
	var expected: Dictionary = _probe.plain_of(h).duplicate(true)
	_probe.release(h)
	_probe.release_snap = {}
	_probe.done_snap = {}
	_probe.move_snap = {}

	var host: GameUnit = null
	var tray: RegimentTray = null
	for u in _armies.get_all_game_units():
		var gu := u as GameUnit
		if gu == null or gu.is_attached() or gu.get_alive_models().is_empty():
			continue
		var r: Variant = _armies.regiments.get(gu.unit_id)
		if r is Regiment and is_instance_valid((r as Regiment).tray):
			host = gu
			tray = (r as Regiment).tray
			break
	assert_object(host).override_failure_message("fixture: no living block for planted faults").is_not_null()
	if host == null:
		return

	var saved_pos := tray.global_position
	var saved_yaw := tray.global_rotation.y
	var saved_frontage := tray.frontage
	var member: Node3D = (host.get_alive_models()[0] as ModelInstance).node
	var saved_member := member.global_position

	_prev_hosts = {}
	_diff_rows.clear()
	tray.global_position = saved_pos + Vector3(0.05, 0.0, 0.0)
	_audit(expected, 0)
	assert_int(_diff_rows.size()).override_failure_message("planted anchor fault was not caught").is_greater(0)
	tray.global_position = saved_pos
	_diff_rows.clear(); _prev_hosts = {}
	_audit(expected, 0)
	assert_int(_diff_rows.size()).override_failure_message("restored anchor stayed red").is_equal(0)

	tray.global_rotation.y = saved_yaw + 0.2
	_audit(expected, 0)
	assert_int(_diff_rows.size()).override_failure_message("planted yaw fault was not caught").is_greater(0)
	tray.global_rotation.y = saved_yaw
	_diff_rows.clear(); _prev_hosts = {}
	_audit(expected, 0)
	assert_int(_diff_rows.size()).override_failure_message("restored yaw stayed red").is_equal(0)

	# A whole turn between table and core is the same direction, and half a degree either side
	# of the +-pi seam is still found.
	var table_yaw := float(tray.core_pose().get("facing", 0.0))
	var whole_turn: Dictionary = expected.duplicate(true)
	((whole_turn.get("units", {}) as Dictionary)[host.unit_id] as Dictionary)["facing"] = table_yaw - TAU
	_diff_rows.clear(); _prev_hosts = {}
	_audit(whole_turn, 0)
	assert_int(_diff_rows.size()).override_failure_message("a whole-turn facing was counted as a difference").is_equal(0)
	for side in [1.0, -1.0]:
		var seam_case: Dictionary = expected.duplicate(true)
		((seam_case.get("units", {}) as Dictionary)[host.unit_id] as Dictionary)["facing"] = \
			table_yaw - TAU + float(side) * deg_to_rad(0.5)
		_diff_rows.clear(); _prev_hosts = {}
		_audit(seam_case, 0)
		assert_int(_diff_rows.size()).override_failure_message(
			"half a degree on side %s of the seam was not caught" % str(side)).is_greater(0)
	_diff_rows.clear(); _prev_hosts = {}

	tray.frontage = saved_frontage + 1
	_audit(expected, 0)
	assert_int(_diff_rows.size()).override_failure_message("planted frontage fault was not caught").is_greater(0)
	tray.frontage = saved_frontage
	_diff_rows.clear(); _prev_hosts = {}
	_audit(expected, 0)
	assert_int(_diff_rows.size()).override_failure_message("restored frontage stayed red").is_equal(0)

	member.global_position = saved_member + Vector3(0.05, 0.0, 0.0)
	_audit(expected, 0)
	assert_int(_diff_rows.size()).override_failure_message("planted member fault was not caught").is_greater(0)
	member.global_position = saved_member
	_diff_rows.clear(); _prev_hosts = {}
	_audit(expected, 0)
	assert_int(_diff_rows.size()).override_failure_message("restored member stayed red").is_equal(0)

	# A joined Hero moved on its own.
	var hero_host: GameUnit = null
	var hero: GameUnit = null
	for u in _armies.get_all_game_units():
		var gu := u as GameUnit
		if gu == null or gu.is_attached() or gu.get_alive_models().is_empty():
			continue
		var hs: Array = gu.get_attached_heroes()
		if not hs.is_empty() and (hs[0] as GameUnit).get_alive_models().size() > 0:
			hero_host = gu
			hero = hs[0] as GameUnit
			break
	assert_object(hero).override_failure_message("fixture: no joined Hero for planted faults").is_not_null()
	if hero != null:
		var hm: Node3D = (hero.get_alive_models()[0] as ModelInstance).node
		var saved_hero := hm.global_position
		hm.global_position = saved_hero + Vector3(0.05, 0.0, 0.0)
		_audit(expected, 0)
		assert_int(_diff_rows.size()).override_failure_message("planted Hero fault was not caught").is_greater(0)
		hm.global_position = saved_hero
		_diff_rows.clear(); _prev_hosts = {}
		_audit(expected, 0)
		assert_int(_diff_rows.size()).override_failure_message("restored Hero stayed red").is_equal(0)
	assert_object(hero_host).is_not_null()

	# Off the field at BOTH sides is skipped and counted per game; a unit that is off the field
	# at only one side is still audited, so a planted missing-side fault must show.
	var had_reserve: bool = host.unit_properties.has("ambush_reserve")
	var old_reserve: Variant = host.unit_properties.get("ambush_reserve", null)
	var host_members: Array = [host]
	host_members.append_array(host.get_attached_heroes())
	var off_core: Dictionary = expected.duplicate(true)
	var off_units: Dictionary = off_core.get("units", {})
	for m in host_members:
		var member_unit := m as GameUnit
		if member_unit == null or not off_units.has(member_unit.unit_id):
			continue
		var row: Dictionary = off_units[member_unit.unit_id]
		row["dormant"] = true
		row["alive"] = 0
		row["positions"] = []
		for pose_key in ["facing", "anchor", "frontage", "start_models"]:
			row.erase(pose_key)
		off_units[member_unit.unit_id] = row
	off_core["units"] = off_units
	host.unit_properties["ambush_reserve"] = true
	_diff_rows.clear(); _prev_hosts = {}; _off_field_skipped.clear()
	_audit(off_core, 0)
	assert_int(_diff_rows.size()).override_failure_message("both-sides off-field unit was audited").is_equal(0)
	assert_bool(_off_field_skipped.has(host.unit_id)).override_failure_message(
		"both-sides off-field unit was not counted as skipped").is_true()
	host.unit_properties.erase("ambush_reserve")
	_diff_rows.clear(); _prev_hosts = {}; _off_field_skipped.clear()
	_audit(off_core, 0)
	assert_int(_diff_rows.size()).override_failure_message(
		"a unit off the field only at the core side was skipped").is_greater(0)
	var wrong_core: Dictionary = expected.duplicate(true)
	var wrong_units: Dictionary = wrong_core.get("units", {})
	if wrong_units.has(host.unit_id):
		var wrong_row: Dictionary = wrong_units[host.unit_id]
		var wrong_positions: Array = (wrong_row.get("positions", []) as Array).duplicate(true)
		if not wrong_positions.is_empty():
			var first: Variant = wrong_positions[0]
			if first is Array and (first as Array).size() >= 3:
				var first_arr: Array = (first as Array).duplicate(true)
				first_arr[0] = float(first_arr[0]) + 0.05
				wrong_positions[0] = first_arr
		wrong_row["positions"] = wrong_positions
		wrong_units[host.unit_id] = wrong_row
	wrong_core["units"] = wrong_units
	host.unit_properties["ambush_reserve"] = true
	_diff_rows.clear(); _prev_hosts = {}; _off_field_skipped.clear()
	_audit(wrong_core, 0)
	assert_int(_diff_rows.size()).override_failure_message(
		"a unit off the field only at the table side was skipped").is_greater(0)
	if had_reserve:
		host.unit_properties["ambush_reserve"] = old_reserve
	else:
		host.unit_properties.erase("ambush_reserve")
	_diff_rows.clear(); _prev_hosts = {}; _off_field_skipped.clear()
	_audit(expected, 0)
	assert_int(_diff_rows.size()).override_failure_message("restored off-field fixture stayed red").is_equal(0)

	_prev_hosts = {}
	_diff_rows.clear()
	_off_field_skipped.clear()
	_pivots = 0
	_turns = 0
	_lost_models = 0
	_lost_ranks = 0
	_charges = 0
	_planting = false


func _planted_bookkeeping_checks() -> void:
	# The row check, the refusal count and the bounded wait each go red on a planted fault.
	var rows_bad := _activation_rows.duplicate(true)
	rows_bad.pop_back()
	assert_str(_validate_rows(rows_bad, _activations_started)).override_failure_message("a dropped activation row stayed green").is_not_empty()
	assert_str(_validate_rows(_activation_rows, _activations_started)).override_failure_message("the real activation rows are not green").is_empty()
	var rows_refused := _activation_rows.duplicate(true)
	rows_refused[0]["refusals"] = 1
	assert_str(_validate_rows(rows_refused, _activations_started)).override_failure_message("a refused row stayed green").is_not_empty()
	assert_bool(_refusal_ok(1)).override_failure_message("a refusal stayed green").is_false()
	assert_bool(_refusal_ok(0)).is_true()
	assert_bool(_turn_in_place_ok(0)).override_failure_message("a game without a turn in place stayed green").is_false()
	if _seed == 20261229:
		assert_bool(_turn_in_place_ok(_turns)).override_failure_message("the real turn in place is not green").is_true()
	assert_bool(await _bounded_wait(func() -> bool: return false, 0.05)).override_failure_message("a stalled condition did not time out").is_false()
	assert_bool(await _bounded_wait(func() -> bool: return true, 0.05)).override_failure_message("a met condition did not pass").is_true()


func _summary_text() -> String:
	for c in _main.get_children():
		if c is CanvasLayer and c.name == "GameOverLayer":
			var label := c.find_child("Summary", true, false) as Label
			if label != null:
				return label.text
	return ""


func _prepare_list(id: String, title: String, rows: Array) -> void:
	var army := _list(id, title, rows)
	await Import.accept(_main, army)
	await Boot.settle(_tree, 2)



func _campaign_row_for(seed_value: int) -> Dictionary:
	var f := OS.get_environment("NML_GAMES_FILE").strip_edges()
	if f.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(f))
	if parsed is Array:
		for row in (parsed as Array):
			if row is Dictionary and int((row as Dictionary).get("seed", -1)) == seed_value:
				return (row as Dictionary).duplicate(true)
	return {}


func _campaign_import(file: String, slot: int) -> OPRApiClient.OPRArmy:
	if file.is_empty():
		return null
	var text: String = await Import.list_text(_main, file)
	if text.is_empty():
		return null
	var army = await _armies.api_client._parse_tts_api_response(text)
	if army == null or (army as OPRApiClient.OPRArmy).units.is_empty():
		return null
	var a := army as OPRApiClient.OPRArmy
	a.player_id = slot
	a.name = AiLists.display_army_name(a.name)
	await Import.accept_ai(_main, a, slot)
	await Boot.settle(_tree, 2)
	return a


func _wait_regiments_any() -> bool:
	var until := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < until:
		if _armies.settle_regiment_drops():
			_armies.settle_spawn_drop()
			if _armies.regiments.size() > 0:
				return true
		await _tree.process_frame
	return false


func _campaign_play_async(opener: int) -> void:
	await SoloHarness.both_ai_game(_main, opener)
	_game_done = true


func _campaign_terrain_wanted(seed_value: int) -> bool:
	return seed_value >= CAMPAIGN_TERRAIN_FROM and (seed_value - CAMPAIGN_TERRAIN_FROM) % 2 == 0


func _campaign_terrain_type_name(type_id: int) -> String:
	match type_id:
		TerrainPrefabs.TYPE_RUINS:
			return "ruins"
		TerrainPrefabs.TYPE_FOREST:
			return "forest"
		TerrainPrefabs.TYPE_CONTAINER:
			return "container"
		TerrainPrefabs.TYPE_DANGEROUS:
			return "dangerous"
	return "other"


func _campaign_terrain_counts(layout_editor: Control) -> Dictionary:
	var counts := {"ruins": 0, "forest": 0, "container": 0, "dangerous": 0}
	var pieces: Variant = layout_editor.get("placed_pieces")
	if not pieces is Array:
		return counts
	for piece in (pieces as Array):
		if not piece is Dictionary:
			continue
		var key := str((piece as Dictionary).get("prefab_key", ""))
		var type_name := _campaign_terrain_type_name(TerrainPrefabs.terrain_type(key))
		counts[type_name] = int(counts.get(type_name, 0)) + 1
	return counts


func _campaign_emit(meta: Dictionary, points: int, error: String) -> void:
	if _game_emitted:
		return
	_game_emitted = true
	var refusals := 0
	var runs := 0
	var charges_core := 0
	if _solo != null:
		refusals = CoreActivation.ai_refusals - _refusals_before
		runs = CoreActivation.ai_runs - _runs_before
		charges_core = CoreActivation.ai_charges - _charges_before
	var diffs: Array = []
	for d in _diff_rows:
		diffs.append((d as Dictionary).duplicate(true))
	var row_error := ""
	if _solo != null:
		row_error = _validate_rows(_activation_rows, _activations_started)
		if _activations_done != _activations_started:
			row_error = "activation callbacks done=%d started=%d" % [_activations_done, _activations_started]
	var out := {
		"seed": _seed,
		"head": _head,
		"a": str(meta.get("a", "")),
		"b": str(meta.get("b", "")),
		"epoch": AiActRecorder.rules_epoch,
		"points": points,
		"rounds": _round() if _main != null else 0,
		"activations": _activations_done,
		"activations_started": _activations_started,
		"charges": _charges,
		"charges_core": charges_core,
		"turns": _pivots,
		"turns_in_place": _turns,
		"casts": _casts,
		"morale_tests": _morale_rolls + _spell_morale_rolls,
		"morale_rolls": _morale_rolls,
		"spell_morale_tests": _spell_morale_rolls,
		"melee": _melee_lines,
		"terrain": _campaign_terrain.duplicate(true),
		"terrain_events": {
			"dangerous_tests": _terrain_dangerous_tests,
			"difficult_slowed": _terrain_difficult_slowed,
			"charge_wall_short": _terrain_charge_wall_short,
			"wall_stops": _terrain_wall_stops,
		},
		"differences": diffs,
		"off_field_skipped": _off_field_skipped.size(),
		"refused_doors": refusals,
		"brain_refusals": _brain_refusals,
		"landing_gaps": _landing_gaps.duplicate(),
		"script_errors": _script_errors.duplicate(),
		"hung": _hung,
		"log_flood": _log_flood,
		"last_activation": _last_activation,
		"seconds": snappedf((Time.get_ticks_msec() - _start_ms) / 1000.0, 0.1),
		"core_runs": runs,
		"open_prompt": str(CoreActivation.result_pending(_main)) if _main != null else "",
		"row_error": row_error,
	}
	if not error.is_empty():
		out["error"] = error
	printerr("GAME %s" % JSON.stringify(out))
	if not _terrain_rule_lines.is_empty():
		printerr("TERRAIN_RULES seed=%d lines=%s" % [_seed, JSON.stringify(_terrain_rule_lines)])


func _chunk_log_flooded() -> bool:
	var path := OS.get_environment("NML_CHUNK_LOG").strip_edges()
	if path.is_empty():
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var size := f.get_length()
	f.close()
	return size > LOG_FLOOD_BYTES


func _campaign_game(seed_value: int) -> void:
	_diff_more = false
	_diff_keys.clear()
	_off_field_skipped.clear()
	_log_flood = false
	_hung = false
	_game_emitted = false
	_campaign_terrain = {}
	_terrain_rule_lines.clear()
	_terrain_dangerous_tests = 0
	_terrain_difficult_slowed = 0
	_terrain_charge_wall_short = 0
	_terrain_wall_stops = 0
	_campaign_mode = true
	_start_ms = Time.get_ticks_msec()
	var row := _campaign_row_for(seed_value)
	var a_file := str(row.get("a", ""))
	var b_file := str(row.get("b", ""))
	var meta := {"a": a_file, "b": b_file}
	_campaign_meta = meta
	printerr("GAME_START seed=%d a=%s b=%s" % [seed_value, a_file, b_file])
	if row.is_empty():
		_campaign_ok = false
		_campaign_error = "missing row for seed %d" % seed_value
		_campaign_emit(meta, 0, _campaign_error)
		assert_bool(_campaign_ok).override_failure_message(_campaign_error).is_true()
		return
	AiActRecorder.rules_epoch = int(row.get("epoch", AiActRecorder.rules_epoch))
	var git_out: Array = []
	OS.execute("git", ["rev-parse", "HEAD"], git_out, true)
	_head = str(git_out[0]).strip_edges() if not git_out.is_empty() else "?"
	_main.set_table_system("aofr", "whole regiments game")
	var army_a = await _campaign_import(a_file, 1)
	var army_b = await _campaign_import(b_file, 2)
	if army_a == null or army_b == null:
		_campaign_ok = false
		_campaign_error = "import failed a=%s b=%s" % [a_file, b_file]
		_campaign_emit(meta, 0, _campaign_error)
		assert_bool(_campaign_ok).override_failure_message(_campaign_error).is_true()
		return
	var points := maxi(int((army_a as OPRApiClient.OPRArmy).points), int((army_b as OPRApiClient.OPRArmy).points))
	_campaign_points = points
	await Boot.settle(_tree, 4)
	if not await _wait_regiments_any():
		_campaign_ok = false
		_campaign_error = "regiments did not settle"
		_campaign_emit(meta, points, _campaign_error)
		assert_bool(_campaign_ok).override_failure_message(_campaign_error).is_true()
		return

	SoloHarness.fast(_main)
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	_main.set_both_ai(true, GRADE, GRADE, seed_value)
	_solo = SoloHarness.controller(_main)
	if _solo == null:
		_campaign_ok = false
		_campaign_error = "no SoloController"
		_campaign_emit(meta, points, _campaign_error)
		assert_bool(_campaign_ok).override_failure_message(_campaign_error).is_true()
		return
	_solo._rng.seed = seed_value
	_solo.game_rounds = Import.mission_rounds(_main, "")
	_install_probe()

	if _campaign_terrain_wanted(seed_value):
		var layout_editor: Control = _main.map_layout_editor
		if layout_editor == null:
			_campaign_ok = false
			_campaign_error = "terrain: no layout editor"
			_campaign_emit(meta, points, _campaign_error)
			assert_bool(_campaign_ok).override_failure_message(_campaign_error).is_true()
			return
		layout_editor.call("set_game_system", "aofr", "")
		seed(seed_value)
		layout_editor.call("_generate_terrain_layout")
		layout_editor.set("deployment_type", 1)
		layout_editor.call("_rebuild_derived")
		layout_editor.call("_emit_layout_update")
		layout_editor.emit_signal("deployment_type_changed", 1)
		await _tree.process_frame
		_campaign_terrain = _campaign_terrain_counts(layout_editor)
		var terrain_line: Dictionary = AiActRecorder.terrain_line_of(_main.terrain_overlay)
		var cells := (terrain_line.get("cells", []) as Array).size()
		var walls := (terrain_line.get("walls", []) as Array).size()
		printerr("TERRAIN seed=%d pieces=%s cells=%d walls=%d" % [seed_value, JSON.stringify(_campaign_terrain), cells, walls])

	var obj_world: Array = []
	for x in [-16.0, 0.0, 16.0]:
		obj_world.append(Vector3(x * INCH, 0.0, 0.0))
	SoloController.mission_reset("end", {})
	_main.terrain_overlay.update_objectives(obj_world)
	await _tree.process_frame
	var objectives: Array = []
	for o in _main.terrain_overlay.get_objectives():
		var p := o as Vector3
		objectives.append(Vector2(p.x, p.z))

	_solo.ai_slot = 1
	_solo.human_slot = 2
	var opener := _solo.roll_off()
	var deploy_first := opener
	var deploy_order := [1, 2] if deploy_first == 1 else [2, 1]
	for slot in deploy_order:
		_solo.ai_slot = int(slot)
		_solo.human_slot = 3 - int(slot)
		var setup: Dictionary = SoloController.deploy_side_setup("", int(slot) == 1, int(slot), _solo.human_slot,
			float(_main.table.table_size.x) * 0.3048, float(_main.table.table_size.y) * 0.3048)
		if setup.is_empty():
			_campaign_ok = false
			_campaign_error = "no deployment strip for P%d" % int(slot)
			break
		var z: PackedFloat64Array = setup["zone"]
		var zone := Rect2(Vector2(z[0], z[1]), Vector2(z[2], z[3]))
		var res: Dictionary = _solo.deploy_army(zone, objectives, Callable(), Callable(), _seed + int(slot))
		if int(res.get("deployed", 0)) <= 0:
			_campaign_ok = false
			_campaign_error = "P%d deployed no unit" % int(slot)
			break
		for u in _solo.ambush_reserve:
			Import.set_unit_visible(_main, u, false)
	if not _campaign_ok:
		_campaign_emit(meta, points, _campaign_error)
		assert_bool(_campaign_ok).override_failure_message(_campaign_error).is_true()
		return
	await Boot.settle(_tree, 4)

	seed(_seed)
	_main.seed_tray_rng(_seed)
	_main.battle_log.entry_added.connect(_on_log_entry)
	_main.solo_activation_done = _on_activation_done
	_solo.ai_unit_activated.connect(_on_ai_unit_activated)
	var prior_sink: Callable = _solo.decision_sink
	_solo.decision_sink = func(rec: Dictionary) -> void:
		_on_decision(rec)
		if prior_sink.is_valid():
			prior_sink.call(rec)
	_refusals_before = CoreActivation.ai_refusals
	_runs_before = CoreActivation.ai_runs
	_charges_before = CoreActivation.ai_charges

	_err_log = ErrLogger.new()
	_err_log.round_of = func() -> int: return _round()
	OS.add_logger(_err_log)
	_err_log_on = true
	_game_done = false
	if _last_activation.is_empty():
		_last_activation = "before first activation"
	_last_activation_ms = Time.get_ticks_msec()
	_arm_watchdog("whole_game", WATCHDOG_SEC)
	_campaign_play_async(opener)
	while not _game_done:
		if _chunk_log_flooded():
			_log_flood = true
			break
		await _tree.process_frame
	_finished = true
	if _err_log_on and _err_log != null:
		OS.remove_logger(_err_log)
		_err_log_on = false
	if not _log_flood:
		await Boot.settle(_tree, 4)
	_consume_err_rows()
	if _log_flood:
		_campaign_ok = false
		_campaign_error = "log flood"
	_campaign_emit(meta, points, _campaign_error)
	assert_bool(_campaign_ok).override_failure_message(_campaign_error).is_true()


func test_the_whole_aofr_regiments_game_holds_the_core_state(seed_value: int, test_parameters := _case_rows()) -> void:
	_seed = seed_value
	var games_file := OS.get_environment("NML_GAMES_FILE").strip_edges()
	if not games_file.is_empty():
		await _campaign_game(seed_value)
		return
	_main.set_table_system("aofr", "whole regiments game")
	await _prepare_list("regiments_p1", "Regiments P1", _unit_rows("res://test/fixtures/regiment_reavers.json", ["Reaver Cavalry"])
		+ _unit_rows("res://test/fixtures/regiment_base_text.json", ["Mounted Peasants", "Saurian Veteran"]))
	await _prepare_list("regiments_p2", "Regiments P2", _unit_rows("res://test/fixtures/regiment_geckos.json", ["Gecko Champion", "Geckos"])
		+ _unit_rows("res://test/fixtures/regiment_saurians.json", ["Saurian Warriors"]))
	assert_bool(await _wait_regiments()).override_failure_message("regiments did not settle").is_true()
	assert_int(_armies.regiments.size()).override_failure_message("not every host formed a regiment").is_equal(5)

	SoloHarness.fast(_main)
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	_main.set_both_ai(true, GRADE, GRADE, _seed)
	_solo = SoloHarness.controller(_main)
	assert_object(_solo).override_failure_message("no SoloController").is_not_null()
	_solo._rng.seed = _seed
	_solo.game_rounds = Import.mission_rounds(_main, "")
	_install_probe()

	# Centre-line markers in world metres, the same placement the arena uses.
	var obj_world: Array = []
	for x in [-16.0, 0.0, 16.0]:
		obj_world.append(Vector3(x * INCH, 0.0, 0.0))
	SoloController.mission_reset("end", {})
	_main.terrain_overlay.update_objectives(obj_world)
	await _tree.process_frame
	var objectives: Array = []
	for o in _main.terrain_overlay.get_objectives():
		var p := o as Vector3
		objectives.append(Vector2(p.x, p.z))

	var git_out: Array = []
	OS.execute("git", ["rev-parse", "HEAD"], git_out, true)
	_head = str(git_out[0]).strip_edges() if not git_out.is_empty() else "?"
	_solo.ai_slot = 1
	_solo.human_slot = 2
	var opener := _solo.roll_off()
	var deploy_first := opener
	var deploy_order := [1, 2] if deploy_first == 1 else [2, 1]
	for slot in deploy_order:
		_solo.ai_slot = int(slot)
		_solo.human_slot = 3 - int(slot)
		var setup: Dictionary = SoloController.deploy_side_setup("", int(slot) == 1, int(slot), _solo.human_slot,
			float(_main.table.table_size.x) * 0.3048, float(_main.table.table_size.y) * 0.3048)
		assert_dict(setup).override_failure_message("no deployment strip for P%d" % int(slot)).is_not_empty()
		var z: PackedFloat64Array = setup["zone"]
		var zone := Rect2(Vector2(z[0], z[1]), Vector2(z[2], z[3]))
		var res: Dictionary = _solo.deploy_army(zone, objectives, Callable(), Callable(), _seed + int(slot))
		assert_int(int(res.get("deployed", 0))).override_failure_message("P%d deployed no unit" % int(slot)).is_greater(0)
		for u in _solo.ambush_reserve:
			Import.set_unit_visible(_main, u, false)
	await Boot.settle(_tree, 4)

	seed(_seed)
	_main.seed_tray_rng(_seed)
	_main.battle_log.entry_added.connect(_on_log_entry)
	_main.solo_activation_done = _on_activation_done
	_solo.ai_unit_activated.connect(_on_ai_unit_activated)
	var prior_sink: Callable = _solo.decision_sink
	_solo.decision_sink = func(rec: Dictionary) -> void:
		_on_decision(rec)
		if prior_sink.is_valid():
			prior_sink.call(rec)
	_refusals_before = CoreActivation.ai_refusals
	_runs_before = CoreActivation.ai_runs
	_charges_before = CoreActivation.ai_charges

	_err_log = ErrLogger.new()
	_err_log.round_of = func() -> int: return _round()
	OS.add_logger(_err_log)
	_err_log_on = true
	if _last_activation.is_empty():
		_last_activation = "before first activation"
	_last_activation_ms = Time.get_ticks_msec()
	_arm_watchdog("whole_game", WATCHDOG_SEC)
	await SoloHarness.both_ai_game(_main, opener)
	_finished = true
	if _err_log_on and _err_log != null:
		OS.remove_logger(_err_log)
		_err_log_on = false
	await Boot.settle(_tree, 4)
	_consume_err_rows()

	var summary := _summary_text()
	var refusals := CoreActivation.ai_refusals - _refusals_before
	var runs := CoreActivation.ai_runs - _runs_before
	var charges_core := CoreActivation.ai_charges - _charges_before
	printerr("RESULT head=%s seed=%d epoch=%d rounds=%d activations_started=%d activations_done=%d turns_or_pivots=%d turns_in_place=%d charges=%d charges_core=%d lost_models=%d lost_ranks=%d morale_tests=%d spell_morale_tests=%d morale_log_lines=%d melee_lines=%d land_delta_lines=%d differences=%d refusals=%d core_runs=%d opener=%d open_prompt=%s summary=%s" % [
		_head, _seed, AiActRecorder.rules_epoch, _round(), _activations_started, _activations_done,
		_pivots, _turns, _charges, charges_core, _lost_models, _lost_ranks, _morale_rolls,
		_spell_morale_rolls, _log.filter(func(t: String) -> bool: return t.to_lower().contains("morale")).size(), _melee_lines,
		_land_delta_lines, _diff_rows.size(), refusals, runs, opener, str(CoreActivation.result_pending(_main)), summary.replace("\n", " | ")])
	if not _diff_rows.is_empty():
		for row in _diff_rows:
			printerr("RESULT_DIFF %s" % str(row))
	assert_bool(Import.game_finished(_main)).override_failure_message("the game did not finish").is_true()
	assert_int(_activations_started).override_failure_message("no activation ran").is_greater(0)
	assert_str(_validate_rows(_activation_rows, _activations_started)).override_failure_message("activation rows incomplete").is_empty()
	assert_int(_activations_done).override_failure_message("activation callbacks skipped a unit").is_equal(_activations_started)
	assert_int(_diff_rows.size()).override_failure_message("table and core state differ:\n%s" % str(_diff_rows)).is_equal(0)
	assert_bool(_refusal_ok(refusals)).override_failure_message("the core refused an AI activation").is_true()
	assert_str(summary).override_failure_message("no scored summary appeared").is_not_empty()
	assert_int(_sides_activated.size()).override_failure_message("both seats did not activate").is_equal(2)
	assert_int(_pivots).override_failure_message("no pivot occurred").is_greater(0)
	if _seed == 20261229:
		assert_int(_turns).override_failure_message("no turn in place occurred on the fixed seed").is_greater(0)
	assert_int(_charges).override_failure_message("no charge occurred").is_greater(0)
	assert_int(_melee_lines).override_failure_message("no melee occurred").is_greater(0)
	assert_bool(CoreActivation.result_pending(_main)).override_failure_message("a prompt was left open").is_false()
	await _planted_bookkeeping_checks()
	await _planted_faults()
