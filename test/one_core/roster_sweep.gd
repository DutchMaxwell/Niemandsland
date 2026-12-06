extends RefCounted
## One core C-7 (shadow-run slice, lane S2): the ROSTER SWEEP harness. Real army lists, every unit of every list fires one AI
## volley at a unit of an opposing list and is the target of one, per seed, on BOTH paths:
##   table = the old table, the AI body's own shooting (`main._run_ai_shooting`) with no core handle, kill switch OFF;
##   core  = the one-core door minus the slice gate: the live capture (`CoreActivation.capture`) and the step driver
##           (`CoreActivation.drive`) with the same transcript the AI door sends, so units with rules (which the shipped slice
##           refuses) go through it too.
## Same seed (`main.seed_tray_rng`) for both halves. Per volley the harness records the dice stream (the table's own dice tap,
## NML_DICE_DUMP, as test/parity/parity_table.gd) and the end state of both units (alive, wounds, Shaken, Fatigued and the ledger
## `AiActRecorder._ledger_of`). Rolls are compared by `tools/parity/parity_compare.py` (the established gate reading); state and
## ledger here. Output: one JSONL per half (the parity files), the per-volley verdict, and the COVERAGE table (rule name x shooter /
## target volleys), which is a gate: an uncovered rule name is red.
##
## Both seats are AI (the soak's setting): a human target's wound-allocation prompt is out of scope here (it stays on the table).
## Lists: any gf / aof list JSON (the importer's own format), e.g. assets/arena_lists, test/fixtures, or a fleet directory of
## per-faction lists (<faction>_<points>.json): pairings are a ring over the lists of one system.
## Loaded by test/one_core/roster_sweep_test.gd and by the CLI test/one_core/roster_sweep_cli.gd, after main.tscn is up.

const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const SEAT_SHOOTER := 2
const SEAT_TARGET := 1
## Centre-to-centre distance of the two unit blocks in inches: inside every weapon range a list carries, outside 9" (the rules
## that gate on it are exercised), before terrain exists.
const DISTANCE_IN := 14.0
const CHARGE_GAP_IN := 7.0
const CHARGE_STRUCTURAL := ["no_charge", "human_defender", "size", "no_statline", "dangerous", "cast"]
const ROW := 5


## The units of one list file: [{"unit": OPRUnit, "faction": "<registry key>", "system": "gf"|"aof"}] and the list's name.
static func load_list(path: String) -> Dictionary:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary:
		return {}
	var client := OPRApiClient.new()
	var army: OPRApiClient.OPRArmy = client.build_army_offline(data as Dictionary)
	client.free()
	if army == null:
		return {}
	var units: Array = []
	for u in army.units:
		units.append({"unit": u, "faction": army.faction_folder, "system": army.game_system_abbrev})
	return {"path": path, "name": str(data.get("name", path)), "system": army.game_system_abbrev, "units": units}


## The ring of pairings over `lists` (of one system each): list i against list i+1, so every list is in two pairings.
static func ring(lists: Array) -> Array:
	var out: Array = []
	if lists.size() < 2:
		return out
	for i in lists.size():
		var a: Dictionary = lists[i]
		var b: Dictionary = lists[(i + 1) % lists.size()]
		if str(a["system"]) == str(b["system"]) and (lists.size() > 2 or i == 0):
			out.append([a, b])
	return out


## Every rule name the registry map of `system` knows (the common rules and every faction's), sorted: what the coverage gate asks for.
static func rule_names(system: String) -> Array:
	var m := RulesRegistry.map_for(system)
	var seen := {}
	for n in (m.get("common", {}) as Dictionary):
		seen[n] = true
	for f in (m.get("factions", {}) as Dictionary):
		for n in (m["factions"][f] as Dictionary):
			seen[n] = true
	var out: Array = seen.keys()
	out.sort()
	return out


## The import's aura pass over every spawned unit (see `spawn`); a test may switch it off to prove what it fixes.
static var aura_pass := true


## One real unit on the table: the importer's own `create_from_opr_unit` over fresh model nodes in `ROW`-wide ranks, centred on
## (`x_in`, 0), registered with the table. Rules, weapons and loadouts are the list's; only the position is the harness's.
static func spawn(main: Node, entry: Dictionary, seat: int, x_in: float) -> GameUnit:
	var ou: OPRApiClient.OPRUnit = entry["unit"]
	var nodes: Array[Node3D] = []
	var step := maxf(1.4, float(maxf(ou.base_size_round, ou.base_width_mm)) / 25.4 + 0.2)
	var n := maxi(ou.size, 1)
	for i in n:
		var nd := Node3D.new()
		main.add_child(nd)
		nd.global_position = Vector3((x_in + float(i / ROW) * step * (1.0 if seat == SEAT_TARGET else -1.0)) * INCH, 0.0,
			(float(i % ROW) - float(mini(n, ROW) - 1) / 2.0) * step * INCH)
		nodes.append(nd)
	var gu := EquipmentDistributor.create_from_opr_unit(ou, nodes, seat)
	if aura_pass:
		# The game's import runs this pass (`OPRArmyManager._expand_auras`, opr_army_manager.gd:403): a carried "X Aura" adds the base rule X to the
		# unit, which the table reads (it has no Aura Channel handling of its own) and the core reads through its registry. Without it a
		# sweep unit that carries "Relentless Aura" / "Fortified Aura" / "Unpredictable Shooter Aura" differs on the dice for a reason no
		# real game has (Plan H, H-10: the G3 / G5 / G14 groups). A joined hero is not attached here, so only the unit's own aura applies.
		OPRArmyManager.expand_auras_of([ou], {ou: gu})
	gu.unit_properties["faction_folder"] = str(entry["faction"])
	gu.unit_properties["network_id"] = gu.unit_id
	main.opr_army_manager.game_units[gu.unit_id] = gu
	return gu


static func free_units(main: Node, units: Array) -> void:
	for u in units:
		main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
		for m in (u as GameUnit).models:
			var nd: Node = (m as ModelInstance).node
			if nd != null and is_instance_valid(nd):
				nd.free()
	main.solo_controller._peeked_unit = null


## The rule names `gu` carries, parameters stripped: unit rules, then the weapon rules of its source (what the census labels are).
static func labels_of(gu: GameUnit) -> Array:
	var out: Array = []
	for r in gu.get_special_rules():
		out.append(_rule_name(r))
	var src := gu.source_data as OPRApiClient.OPRUnit
	for w in src.weapons if src != null else []:
		for r in w.special_rules:
			out.append(_rule_name(r))
	return out


static func _rule_name(r: Variant) -> String:
	return (str((r as Dictionary).get("name", "")) if r is Dictionary else str(r)).get_slice("(", 0).strip_edges()


## What the comparison reads off the two units after the volley.
static func state_of(att: GameUnit, tgt: GameUnit) -> Dictionary:
	var out := {}
	for pair in [["att", att], ["tgt", tgt]]:
		var gu: GameUnit = pair[1]
		var wounds: Array = gu.get_alive_models().map(func(m: ModelInstance) -> int: return m.wounds_current)
		wounds.sort()
		out[pair[0]] = {"alive": gu.get_alive_count(), "wounds": wounds, "shaken": gu.is_shaken, "fatigued": gu.is_fatigued,
			"ledger": JSON.parse_string(JSON.stringify(AiActRecorder._ledger_of(gu), "", true, true))}
	return out


## The first part in which two `state_of` readings differ ("" = equal); a ledger difference names its keys ("att.ledger:limited_used").
static func first_state_diff(t: Dictionary, c: Dictionary) -> String:
	for who in ["tgt", "att"]:
		for k in ["alive", "wounds", "shaken", "fatigued"]:
			if t[who][k] != c[who][k]:
				return "%s.%s" % [who, k]
		var keys: Array = (t[who]["ledger"] as Dictionary).keys().filter(func(x: String) -> bool: return t[who]["ledger"][x] != c[who]["ledger"].get(x))
		for x in (c[who]["ledger"] as Dictionary).keys():
			if not (t[who]["ledger"] as Dictionary).has(x) and not keys.has(x):
				keys.append(x)
		if not keys.is_empty():
			keys.sort()
			return "%s.ledger:%s" % [who, ",".join(keys)]
	return ""


## One volley on one path. `core` false = the table's AI body, true = capture + step driver. Returns {"rolls", "state", ...}.
## `opts` plants a state or a fault: "ledger" {"att"|"tgt": {property: value}} is written on both halves (a fact the table keeps);
## the core half alone can drop properties before the capture ("core_drop": {"att"|"tgt": [property]}), edit one weapon rule of the
## shooter for the volley ("core_edit_rule": {"from", "to"}) or swap one face of the roll stream it recorded ("core_swap_face": roll
## index); "distance_in" puts the target that far (centre to centre, inches) from the shooter instead of `DISTANCE_IN` on both halves. Nothing is planted unless asked: the sweep itself never touches either half.
## PLAN_COVER_36 9c: "blocker" (an entry) stands as a third unit of the SHOOTER's seat (never a target) at "blocker_in" inches on both halves;
## "core_epoch" runs the core half at that rules epoch (a planted fault: the table at the test's epoch, the door at another).
static func volley(main: Node, entry_a: Dictionary, entry_b: Dictionary, seed_n: int, core: bool, dump_dir: String, opts := {}) -> Dictionary:
	var att := spawn(main, entry_a, SEAT_SHOOTER, 0.0)
	var tgt := spawn(main, entry_b, SEAT_TARGET, float(opts.get("distance_in", DISTANCE_IN)))
	var by := {"att": att, "tgt": tgt}
	var blocker: GameUnit = spawn(main, opts["blocker"], SEAT_SHOOTER, float(opts.get("blocker_in", 12.0))) if opts.has("blocker") else null
	var epoch_was := AiActRecorder.rules_epoch
	if core and opts.has("core_epoch"):
		AiActRecorder.rules_epoch = int(opts["core_epoch"])
	for who in opts.get("ledger", {}):
		for prop in opts["ledger"][who]:
			(by[who] as GameUnit).unit_properties[prop] = opts["ledger"][who][prop]
	var edited: Array = []
	if core:
		for who in opts.get("core_drop", {}):
			for prop in opts["core_drop"][who]:
				(by[who] as GameUnit).unit_properties.erase(prop)
		if opts.has("core_edit_rule"):
			for w in (att.source_data as OPRApiClient.OPRUnit).weapons:
				var i: int = (w.special_rules as Array).find(opts["core_edit_rule"]["from"])
				if i >= 0:
					w.special_rules[i] = opts["core_edit_rule"]["to"]
					edited.append([w, i])
	main.seed_tray_rng(seed_n)
	var lines: Array = []   # the battle-log lines the volley wrote, "<CATEGORY>|<text>", in log order
	var on_entry := func(e: Dictionary) -> void:
		lines.append("%s|%s" % [BattleLog.Category.keys()[int(e["category"])], str(e["text"])])
	main.battle_log.entry_added.connect(on_entry)
	var illegal: Array = []   # 3d: the core's done list (core half), the checker on the table's end board (table half)
	if core:
		CoreActivation.reset_all(main)   # a new game per volley: the header carries the profiles of THESE two units
		var h := CoreActivation.capture(main)
		var at: Array = att.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
		var trails: Array = att.get_alive_models().map(func(_m: ModelInstance) -> Array: return [])   # the AI door's own transcript (run_ai)
		var t: Array = [{"t": "begin"}, {"t": "placed", "positions": at, "trails": trails},
			{"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": tgt.unit_id}]
		var r: Dictionary = await CoreActivation.drive(main, h, att, t, true)
		illegal = r.get("illegal", [])
		if str(r["step"]) != "done":
			push_warning("roster sweep: the core answered %s (%s) for %s" % [r["step"], r.get("reason", ""), att.get_name()])
			if h != 0:
				main.solo_controller._core_node_ready().release(h)
		for e in edited:
			(e[0].special_rules as Array)[e[1]] = opts["core_edit_rule"]["from"]
	else:
		main._solo_core_ai_h = 0
		await main._run_ai_shooting({"unit": att, "moved": false, "action": AiDecision.Action.HOLD})
		main.solo_controller.hit_and_run_move(att, true)   # DS-HR1: the body's post-shot tail (main.gd:1347-1349)
		illegal = CoreShadow.table_illegal(main, [att, tgt])
	main.battle_log.entry_added.disconnect(on_entry)
	AiActRecorder.rules_epoch = epoch_was
	AiDiceRecorder.close()
	var rolls: Array = ParityTable._read_dice(dump_dir)
	if core and opts.has("core_swap_face") and int(opts["core_swap_face"]) < rolls.size():
		var faces: Array = rolls[int(opts["core_swap_face"])]["faces"]
		if not faces.is_empty():
			faces[0] = int(faces[0]) % 6 + 1
	var out := {"rolls": rolls, "state": state_of(att, tgt), "lines": lines, "illegal": illegal,
		"labels": {"att": labels_of(att), "tgt": labels_of(tgt)}, "names": [att.get_name(), tgt.get_name()],
		# What the deny-mode slice (NML_CORE_SLICE=deny) would refuse here, as the shadow record says it: [] = taken.
		"deny": CoreSlice.refusals_in(CoreSlice.DENY_PATH, att) \
			+ CoreSlice.refusals_in(CoreSlice.DENY_PATH, tgt, true).map(func(x: String) -> String: return "target_" + x) \
			+ CoreSlice.pair_refusals_in(CoreSlice.DENY_PATH, att, tgt)}
	free_units(main, [att, tgt] + ([blocker] if blocker != null else []))
	await main.get_tree().process_frame
	return out


## The game's table-fidelity setting before `arm()` stamped it, so `disarm()` leaves the process as it found it.
static var _fidelity_was := false


## The AI seats, the batch tray and the dice tap, exactly as the parity gate and the soak set them.
static func arm(main: Node, dump_dir: String) -> void:
	SoloHarness.start(main, [1, 2], SEAT_TARGET)
	# DS-RG: the shipped presets (planner_v0/V0S/V0_pool1) all carry `table_fidelity`, and _apply_aifix —
	# which _ensure_solo_controller runs — stamps AiPlanner.table_fidelity from it, so the header carries
	# `range_by_base_edge` and the six sibling fidelity knobs the LIVE core reads. The sweep arms no preset,
	# so without this line the core measured range centre to centre while the table measures base edge to
	# base edge: every 12 in weapon at the fixed 14 in distance was a false G1. AFTER the controller, because
	# the difficulty application overwrites the static.
	_fidelity_was = AiPlanner.table_fidelity
	AiPlanner.table_fidelity = true
	main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	main.opr_army_manager.current_round = 1
	SoloHarness.instant(main)
	SoloHarness.auto_saves(main)
	SoloHarness.fast(main)
	main._autosave_controller.set_lesson_paused(true)
	DirAccess.make_dir_recursive_absolute(dump_dir)
	OS.set_environment("NML_DICE_DUMP", dump_dir)
	AiDiceRecorder._checked = false
	AiDiceRecorder._stream = null
	AiDiceRecorder._count = 0
	CoreActivation._env = 0   # the table half: kill switch OFF; the core half calls the driver directly


## The lock directory one sweep process holds on its dice directory (`claim`).
const LOCK_DIR := "sweep.lock"


## One sweep process per dice directory. Two processes with the same `--out` (the gate script started twice on 18.11.) share
## `dice.jsonl`: each truncates, appends to and deletes the other's file, so a volley reads another row's dice, a torn line or
## none at all, and the sweep reports misaligned "rolls" differences the rules never made. `mkdir` is atomic, so the first
## process wins; a lock whose holder is gone (a killed run) is taken over. Returns "" when this process holds it, else why not.
static func claim(dump_dir: String) -> String:
	DirAccess.make_dir_recursive_absolute(dump_dir)
	var lock := dump_dir.path_join(LOCK_DIR)
	for _attempt in 2:
		if DirAccess.make_dir_absolute(lock) == OK:
			var f := FileAccess.open(lock.path_join("pid"), FileAccess.WRITE)
			f.store_string(str(OS.get_process_id()))
			f.close()
			return ""
		var holder := int(FileAccess.get_file_as_string(lock.path_join("pid")))
		if holder == OS.get_process_id():
			return ""
		if holder <= 0 or _alive(holder):   # no pid yet = another process is between mkdir and write
			return "%s is held by sweep process %d (remove %s if no sweep runs)" % [dump_dir, holder, lock]
		release(dump_dir, holder)
	return "%s: the lock %s could not be taken" % [dump_dir, lock]


## Whether process `pid` runs. `OS.is_process_running` knows only this process's own children (a waitpid), so another sweep
## would always read as gone; Linux answers for any process through /proc.
static func _alive(pid: int) -> bool:
	if DirAccess.dir_exists_absolute("/proc/self"):
		return DirAccess.dir_exists_absolute("/proc/%d" % pid)
	return OS.is_process_running(pid)


## Drops the lock `claim` took, if `holder` (default: this process) holds it.
static func release(dump_dir: String, holder := -1) -> void:
	var pid_path := dump_dir.path_join(LOCK_DIR).path_join("pid")
	if int(FileAccess.get_file_as_string(pid_path)) != (OS.get_process_id() if holder < 0 else holder):
		return
	DirAccess.remove_absolute(pid_path)
	DirAccess.remove_absolute(dump_dir.path_join(LOCK_DIR))


static func disarm(main: Node) -> void:
	AiDiceRecorder.close()
	OS.set_environment("NML_DICE_DUMP", "")
	AiPlanner.table_fidelity = _fidelity_was
	CoreActivation._charge_landing = false
	CoreActivation.reset_all(main)
	CoreActivation._env = -1
	CoreActivation._charge_env = -1


## One pairing (`a` shoots at `b` and `b` at `a`, unit i of one against unit i of the other, round robin over the longer list), each
## `seeds` times. Rows: {"id", "pair", "dir", "seed", "att", "tgt", "table", "core"}; the ids are unique ints (the parity files' seed).
static func sweep_pair(main: Node, a: Dictionary, b: Dictionary, seeds: int, dump_dir: String, first_id := 0, opts := {}) -> Array:
	var rows: Array = []
	var id := first_id
	var n: int = maxi((a["units"] as Array).size(), (b["units"] as Array).size())
	for dir in 2:
		var shooters: Array = a["units"] if dir == 0 else b["units"]
		var targets: Array = b["units"] if dir == 0 else a["units"]
		for i in n:
			for s in seeds:
				var sh: Dictionary = shooters[i % shooters.size()]
				var tg: Dictionary = targets[i % targets.size()]
				var table := await volley(main, sh, tg, s, false, dump_dir, opts)
				var core := await volley(main, sh, tg, s, true, dump_dir, opts)
				rows.append({"id": id, "pair": "%s | %s" % [a["name"], b["name"]], "dir": dir, "seed": s,
					"att": (table["names"] as Array)[0], "tgt": (table["names"] as Array)[1], "table": table, "core": core})
				id += 1
	return rows


## The two parity files of `rows` (the format of test/parity: {"seed","epoch","def_alive","rolls"}), owner names normalised on both
## halves ("AI (x)" -> "x") so the comparison reads kind, count, target and faces.
static func write_parity(rows: Array, table_path: String, core_path: String) -> void:
	for half in ["table", "core"]:
		var f := FileAccess.open(table_path if half == "table" else core_path, FileAccess.WRITE)
		for r in rows:
			var v: Dictionary = r[half]
			var rolls: Array = (v["rolls"] as Array).map(func(x: Dictionary) -> Dictionary:
				var o := str(x["owner"])
				return x.merged({"owner": o.substr(4, o.length() - 5) if o.begins_with("AI (") and o.ends_with(")") else o}, true))
			var def_alive: int = int((v["alive"] as Array)[1]) if v.has("alive") else int((v["state"]["tgt"] as Dictionary)["alive"])
			f.store_line(JSON.stringify({"seed": r["id"], "epoch": AiActRecorder.rules_epoch,
				"def_alive": def_alive, "rolls": rolls}, "", true, true))
		f.close()


## The per-volley (or per-charge, Plan E step 4b) verdict: roll mismatches (ids from parity_compare.py) and the first state / charge diff.
static func verdicts(rows: Array, mismatching_ids: Array) -> Array:
	var out: Array = []
	for r in rows:
		var melee: bool = r.has("charge_first_diff")
		var first := "rolls" if mismatching_ids.has(r["id"]) else (str(r["charge_first_diff"]) if melee else first_state_diff(r["table"]["state"], r["core"]["state"]))
		if first == "" and not (r["core"].get("illegal", []) as Array).is_empty():
			first = "core_illegal"   # PLAN_FIRST_DELETION 3d: an illegal core end is a mismatch; the table's is reported
		var deny: Array = r.get("deny", r["table"].get("deny", []))
		var row := {"id": r["id"], "pair": r["pair"], "att": r["att"], "tgt": r["tgt"], "seed": r["seed"], "first_diff": first,
			"fired": not (r["table"]["rolls"] as Array).is_empty() or not (r["core"]["rolls"] as Array).is_empty(),
			"labels": r["table"]["labels"], "deny": deny, "table_illegal": r["table"].get("illegal", []),
			"free_position": r.get("free_position", [])}
		if melee:
			row["taken"] = deny.is_empty()
			row["equal"] = first == ""
		out.append(row)
	return out


## The deny-mode share (C-19's gate): the fired volleys the deny-mode slice would take (`deny` empty), how many of those are equal,
## and every taken volley that is not.
static func deny_share(verdict_rows: Array) -> Dictionary:
	var fired := verdict_rows.filter(func(v: Dictionary) -> bool: return bool(v["fired"]))
	var taken := fired.filter(func(v: Dictionary) -> bool: return (v.get("deny", ["?"]) as Array).is_empty())
	var unequal := taken.filter(func(v: Dictionary) -> bool: return str(v["first_diff"]) != "")
	return {"fired": fired.size(), "taken": taken.size(), "equal": taken.size() - unequal.size(), "unequal": unequal}


## The coverage table: per rule name, the volleys that FIRED with it on the shooter and the volleys that had it on the target.
static func coverage(verdict_rows: Array) -> Dictionary:
	var out := {}
	for v in verdict_rows:
		if not bool(v["fired"]):
			continue
		for side in ["att", "tgt"]:
			var seen := {}
			for l in (v["labels"][side] as Array):
				seen[l] = true
			for l in seen:
				var e: Dictionary = out.get(l, {"att": 0, "tgt": 0})
				e[side] = int(e[side]) + 1
				out[l] = e
	return out


## The rule names `required` (the registry's, minus the "cannot occur in a volley" list) a coverage table leaves under `min_volleys`
## on either side. Empty = covered.
static func uncovered(cov: Dictionary, required: Array, min_volleys: int) -> Array:
	return required.filter(func(n: String) -> bool:
		var e: Dictionary = cov.get(n, {"att": 0, "tgt": 0})
		return int(e["att"]) < min_volleys or int(e["tgt"]) < min_volleys)


## The python of the parity gate (`NML_PARITY_PYTHON` / `NML_DOCTRINE_PYO3_PYTHON`), else `python3`: parity_compare.py needs only the
## standard library.
static func python() -> String:
	for k in ["NML_PARITY_PYTHON", "NML_DOCTRINE_PYO3_PYTHON"]:
		if OS.get_environment(k) != "":
			return OS.get_environment(k)
	return "python3"


## Rolls and survivors through tools/parity/parity_compare.py (gate reading), then the state / ledger reading here. Returns
## {"verdicts": [...], "roll_mismatches": n, "rc": int, "problems": [...]}; the files are left in `out_dir`.
static func compare(rows: Array, out_dir: String) -> Dictionary:
	DirAccess.make_dir_recursive_absolute(out_dir)
	var table := ProjectSettings.globalize_path(out_dir.path_join("sweep_table.jsonl"))
	var core := ProjectSettings.globalize_path(out_dir.path_join("sweep_core.jsonl"))
	var exc := ProjectSettings.globalize_path(out_dir.path_join("sweep_exceptions.json"))
	var res := ProjectSettings.globalize_path(out_dir.path_join("sweep_result.json"))
	write_parity(rows, table, core)
	var f := FileAccess.open(exc, FileAccess.WRITE)
	f.store_string("[]")
	f.close()
	var rc := OS.execute(python(), [ProjectSettings.globalize_path("res://tools/parity/parity_compare.py"), "--table", table, "--core", core,
		"--scenario", "roster_sweep", "--exceptions", exc, "--out", res], [])
	var result: Variant = JSON.parse_string(FileAccess.get_file_as_string(res)) if FileAccess.file_exists(res) else null
	if not result is Dictionary:
		return {"verdicts": [], "roll_mismatches": -1, "rc": rc, "problems": ["parity_compare.py wrote no result (exit %d)" % rc]}
	var bad: Array = (result["mismatching_seeds"] as Array).map(func(x: Variant) -> int: return int(x))
	return {"verdicts": verdicts(rows, bad), "roll_mismatches": bad.size(), "rc": rc, "problems": result["problems"]}


## The gate on a compare result: every mismatching volley must carry a rule name of the deny list (`deny`: rule name -> why). Returns
## {"mismatches", "explained", "unexplained": [verdicts]}. The deny list only shrinks (a ceiling test of its own belongs with it).
static func gate(verdict_rows: Array, deny: Dictionary) -> Dictionary:
	var explained := 0
	var unexplained: Array = []
	for v in verdict_rows:
		if str(v["first_diff"]) == "":
			continue
		var names: Array = (v["labels"]["att"] as Array) + (v["labels"]["tgt"] as Array)
		if names.any(func(n: String) -> bool: return deny.has(n)):
			explained += 1
		else:
			unexplained.append(v)
	return {"mismatches": explained + unexplained.size(), "explained": explained, "unexplained": unexplained}


static func _pos(u: GameUnit) -> Array:
	var a: Array = u.get_alive_models().map(func(m: ModelInstance) -> Vector2: return Vector2(m.node.global_position.x, m.node.global_position.z) / INCH)
	a.sort()
	return a


## Whether two position lists agree within 0.01" per model, in whatever order the models are listed: each model of `a` takes the nearest model of
## `b` not taken yet. (`_pos` sorts by x, so two mirror models of a formation, equal in x up to float noise, swapped places between the halves and a
## sorted compare paired the wrong two: a false 2.5" difference for models 0.00004" apart.)
static func positions_near(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	var free: Array = b.duplicate()
	for p in a:
		var best := -1
		var best_d := INF
		for j in free.size():
			var d: float = (p as Vector2).distance_to(free[j])
			if d < best_d:
				best_d = d
				best = j
		if best < 0 or best_d > 0.01:
			return false
		free.remove_at(best)
	return true


static func _spawn_side(main: Node, spec: Variant, seat: int, x_in: float) -> GameUnit:
	return (spec as Callable).call() if spec is Callable else spawn(main, spec as Dictionary, seat, x_in)


## One half of a charge comparison (`core_run` false = table's `_run_ai_melee`, true = board capture before the move + AI charge
## door). `att_spec` and `foe_spec` are either `load_list` entries (spawned at 0" and `gap_in`) or `Callable` factories.
static func _charge_half(main: Node, att_spec: Variant, foe_spec: Variant, seed_n: int, core_run: bool, opts := {}) -> Dictionary:
	var att := _spawn_side(main, att_spec, SEAT_SHOOTER, 0.0)
	var foe := _spawn_side(main, foe_spec, SEAT_TARGET, float(opts.get("gap_in", CHARGE_GAP_IN)))
	# "extra_spec": a Callable returning more units (a nearer enemy for the closest-target legs), on both halves' boards.
	var extra: Array = (opts["extra_spec"] as Callable).call() if opts.has("extra_spec") else []
	var labels := {"att": labels_of(att), "tgt": labels_of(foe)}
	var names := [att.get_name(), foe.get_name()]
	var size := [main._solo_combined_alive(att), main._solo_combined_alive(foe)]
	var lines: Array = []
	var tap := func(e: Dictionary) -> void:
		lines.append("%s|%s" % [BattleLog.Category.keys()[int(e["category"])], str(e["text"])])
	main.battle_log.entry_added.connect(tap)
	main.seed_tray_rng(seed_n)
	var charges := CoreActivation.ai_charges
	var sc: SoloController = main.solo_controller
	var h := 0
	if core_run:
		CoreActivation.reset_all(main)
		h = CoreActivation.capture(main)
	main._solo_core_ai_h = h
	var from_in: float = sc.charge_from_in(att, foe, MoveIntent.distance_inches(sc.unit_centre(att), sc.unit_centre(foe)))
	# The charger's own band (Fast, Slow, Quick, ...), cut by a Melee Shrouding target, as the AI's charge move reads it (the matrix CLI's `_half`):
	# a fixed 12 in moved Slow and Fast chargers further or shorter on the table half than the door's own `charge_move`.
	var band := float(opts["band_in"]) if opts.has("band_in") else float(MovementRangeController.move_bands_for_props(att.unit_properties).get("charge", 12.0))
	if bool(opts.get("body_move", false)):
		_ledger_ids(([att, foe] + extra))
	sc._charge_move(att, foe, sc.melee_shroud_charge_in(band, foe))
	att.unit_properties["moved_round"] = 1
	if bool(opts.get("body_move", false)):
		_ledger_charge_move(main, att)
	var report := {"unit": att, "target": foe, "action": AiDecision.Action.CHARGE, "charge_from_in": from_in, "moved": true}
	var refusals: Array = CoreActivation.charge_refusals(main, att, report)
	var deny: Array = melee_deny_refusals(att, foe, refusals)
	# The body's hand-over (`_solo_activate_one_ai_body`): the door when it takes the charge (or forced by `bypass_slice`), else table.
	if core_run and bool(opts.get("bypass_slice", false)):
		if h != 0:
			await CoreActivation.run_ai_charge(main, att, report)
	elif not (CoreActivation.takes_ai_charge(main, att, report) and await CoreActivation.run_ai_charge(main, att, report)):
		await main._run_ai_melee(report)
	if core_run and opts.has("core_fault"):
		(opts["core_fault"] as Callable).call(att, foe)
	if not core_run and opts.has("table_fault"):
		(opts["table_fault"] as Callable).call(att, foe)
	main._solo_core_ai_h = 0
	if h != 0:
		sc._core_node_ready().release(h)
	main.battle_log.entry_added.disconnect(tap)
	var rolls: Array = []
	var dump_dir := str(opts.get("dump_dir", ""))
	if dump_dir != "":
		AiDiceRecorder.close()
		rolls = ParityTable._read_dice(dump_dir)
		if core_run and opts.has("core_swap_face") and int(opts["core_swap_face"]) < rolls.size():
			var faces: Array = rolls[int(opts["core_swap_face"])]["faces"]
			if not faces.is_empty():
				faces[0] = int(faces[0]) % 6 + 1
	var out := {"att": _pos(att), "foe": _pos(foe), "wounds": [main._solo_unit_wounds_now(att), main._solo_unit_wounds_now(foe)],
		"alive": [att.get_alive_count(), foe.get_alive_count()], "shaken": [att.is_shaken, foe.is_shaken],
		"fatigued": [att.is_fatigued, foe.is_fatigued], "rng": main._tray_rng.state, "lines": lines, "rolls": rolls,
		"core": CoreActivation.ai_charges - charges, "refusals": refusals, "deny": deny, "labels": labels, "names": names,
		"illegal": CoreShadow.table_illegal(main, [att, foe]),
		# What `compare_charge_dpar1` reads besides: whether the dice tap read this half, the names each side's rolls are owned by,
		# and every name the two units' rules may be named by in a line.
		"tapped": dump_dir != "", "owners": {"att": _chain_names(att), "foe": _chain_names(foe)},
		"rule_names": rule_name_universe([att, foe]), "size": size, "start_slot": start_slot(att),
		# #4285 review (item-2 gaps): the rest of the rule-determined state a charge writes - activation flags and the step ledger stamps.
		"activated": [att.is_activated, foe.is_activated],
		"ledger": [CoreActivation.step_ledger_of(att), CoreActivation.step_ledger_of(foe)]}
	if bool(opts.get("body_move", false)):
		var keys: Array = ([att, foe] + extra).map(func(u: GameUnit) -> String: return u.unit_id)
		var ledger_entries: Array = main.move_trails.ledger.entries
		for i in range(ledger_entries.size() - 1, -1, -1):
			if keys.has(str(ledger_entries[i]["unit"])):
				ledger_entries.remove_at(i)
	free_units(main, [att, foe] + extra)
	await main.get_tree().process_frame
	return out


## "body_move": a model the harness spawned carries no `network_id` meta (a real model does), so the movement ledger would key every model 0.
static var _next_ledger_id := 900000


static func _ledger_ids(units: Array) -> void:
	for u in units:
		for m in (u as GameUnit).models:
			var nd: Node = (m as ModelInstance).node
			if nd != null and not nd.has_meta("network_id"):
				nd.set_meta("network_id", _next_ledger_id)
				_next_ledger_id += 1


## "body_move": the AI body's own record of the charge move (`_solo_animate_move` commits every model's route to the movement ledger,
## main.gd `_on_trails_dropped` -> `MoveLedger.record`), without the glide. The table's 3.6.1 closest-target test judges a charge from
## where the ledger says the charger began (`_human_charge_starts`); with no record it judged the board after the move.
static func _ledger_charge_move(main: Node, att: GameUnit) -> void:
	for p in main.solo_controller.last_move_paths:
		var mi := (p as Dictionary).get("model") as ModelInstance
		var path: Array = (p as Dictionary).get("path", [])
		if mi == null or mi.node == null or path.size() < 2 or mi.unit != att:
			continue
		var pts := PackedVector2Array()
		for v in path:
			pts.append(Vector2((v as Vector3).x, (v as Vector3).z))
		main.move_trails.ledger.record(int(att.unit_properties.get("player_id", SEAT_SHOOTER)), att.unit_id, att.get_name(),
			int(mi.node.get_meta("network_id", 0)), pts, main.opr_army_manager.current_round)


## Compares a `table` and a `core` half from `_charge_half`: wounds, alive, Shaken, Fatigue, RNG, lines. 3d: positions (0.01") are a free
## choice under the parity ruling - a difference is reported in `free`, not a mismatch; an illegal core end (the checker on the core
## half's board) is one, after any dice or state difference; the table half's is reported (`table.illegal`).
static func compare_charge(table: Dictionary, core: Dictionary) -> Dictionary:
	var diffs: Array = []
	var first := ""
	var free: Array = []
	for k in ["att", "foe"]:
		if not positions_near(table[k], core[k]):
			free.append("%s positions: table %s, core %s" % [k, table[k], core[k]])
	for k in ["wounds", "alive", "shaken", "fatigued", "rng", "lines"]:
		if table[k] != core[k]:
			first = k if first == "" else first
			diffs.append("%s: table %s, core %s" % [k, table[k], core[k]])
	if first == "" and not (core.get("illegal", []) as Array).is_empty():
		first = "core_illegal"
	return {"first_diff": first, "diffs": diffs, "free": free}


## The D-PAR1 classes of `compare_charge_dpar1`, most severe first, in the ruling's class-table order (LEGALITY-PENDING does not arise:
## the checker reads both halves' end boards). EQUAL when none applies; FREE-CHOICE differences are reported in `free`.
const DPAR1_ORDER := ["RULE-UNEQUAL", "ILLEGAL-CHOICE", "LOG-MISSING", "INSTRUMENT", "UNKNOWN"]
## The one illegal kind an end the table shares (as often or more) does not make ILLEGAL-CHOICE: the 1" step back after a melee both
## sides survive ends short of 1" on both sides alike (ticket SEPARATE-1IN, a checker question for the lead: the step is 1", not
## "to 1" away"). Reported in `pending`. Every other illegal kind at the core's end is ILLEGAL-CHOICE whatever the table's end shows.
const DPAR1_PENDING_ILLEGAL := ["enemy_within_1in"]


## A charge compared by the parity ruling D-PAR1 (docs/one_core/PARITY_RULING.md), a mode BESIDE the strict `compare_charge` (which stays
## what the strict door tests read). Compared:
## - dice: per side (charger "att", target "foe"; a roll's owner names the side) the rolls in order, each by dice count, faces and each
##   die's success against the target it was rolled against, read as the effective one bounded to [2, 6] (a natural 1 always fails, a
##   natural 6 always succeeds: AiCombatMath). The printed target itself is a roll label (D-PAR1 item 5): a to-hit 4+ vs 3+ with the same
##   faces is unequal only when some die's success differs. Which side rolled first is free; the roll kind is a label.
## - state: wounds, alive, Shaken, Fatigue; the melee's outcome (no melee / a draw / which side lost) and which sides rolled a morale test.
## - rule names: over every name the two units' rules may be named by (`rule_name_universe`), a name a table line carries and no core
##   line does is LOG-MISSING; one only the core names is wording (free). The units' own names and every longer rule name are cut out of
##   the lines first (`_named_in`). Wording and line order are not compared.
## - legality: an illegal core end is ILLEGAL-CHOICE whatever the table's end, but for DPAR1_PENDING_ILLEGAL shared with the table.
## - the tray RNG after: dice equal but the RNG elsewhere is UNKNOWN (a draw no roll record shows), never equal.
## Free (reported, never unequal): positions, wording, line order, roll labels and kinds, roll order across the two sides.
## Returns {"verdict": the first class of DPAR1_ORDER present or "EQUAL", "classes": {class: [why]}, "free": [what differs freely],
## "pending": {DPAR1_PENDING_ILLEGAL kind: count} both ends share}, "table_illegal": {kind: count the table's end shows beyond the core's}
## (TABLE-ILLEGAL, reported only), "ledger": [table, core] step ledger stamps when they differ (reported only).
static func compare_charge_dpar1(table: Dictionary, core: Dictionary) -> Dictionary:
	var classes := {}
	var add := func(c: String, why: String) -> void:
		if not classes.has(c):
			classes[c] = []
		(classes[c] as Array).append(why)
	var free: Array = []
	if not bool(table.get("tapped", false)) or not bool(core.get("tapped", false)):
		add.call("INSTRUMENT", "no dice tap on a half (`dump_dir` unset): the rolls cannot be compared")
	var t_rolls := _side_rolls(table)
	var c_rolls := _side_rolls(core)
	for side in _union(t_rolls.keys(), c_rolls.keys()):
		var a: Array = t_rolls.get(side, [])
		var b: Array = c_rolls.get(side, [])
		for i in maxi(a.size(), b.size()):
			var ra: Variant = a[i]["roll"] if i < a.size() else null
			var rb: Variant = b[i]["roll"] if i < b.size() else null
			if ra != rb:
				add.call("RULE-UNEQUAL", "%s roll %d [count, faces, per-die success]: table %s, core %s" % [side, i, ra, rb])
				break
			if a[i]["target"] != b[i]["target"]:
				free.append("%s roll %d label: table %d+, core %d+" % [side, i, a[i]["target"], b[i]["target"]])
			if a[i]["kind"] != b[i]["kind"]:
				free.append("%s roll %d kind: table %s, core %s" % [side, i, a[i]["kind"], b[i]["kind"]])
	for k in ["wounds", "alive", "shaken", "fatigued", "activated"]:
		if table.get(k) != core.get(k):
			add.call("RULE-UNEQUAL", "%s: table %s, core %s" % [k, table.get(k), core.get(k)])
	# The step ledger stamps: reported, not classed - the table never stamps `act_moved_round` on an AI charger (sweep113: 64 rows, the
	# table's defect, OD-M2 (a) ruled), so a difference here is read by hand, never silently dropped.
	var ledger_diff: Array = []
	if table.get("ledger") != core.get("ledger"):
		ledger_diff = [table.get("ledger"), core.get("ledger")]
	var t_out := melee_outcome(table)
	var c_out := melee_outcome(core)
	for k in ["melee", "morale"]:
		if t_out[k] != c_out[k]:
			add.call("RULE-UNEQUAL", "%s: table %s, core %s" % [k, t_out[k], c_out[k]])
	var universe: Array = _union(table.get("rule_names", []), core.get("rule_names", []))
	var strip: Array = _union(_union(_unit_names(table), _unit_names(core)), universe)
	for n in universe:
		var in_t := _named_in(table["lines"], n, strip)
		var in_c := _named_in(core["lines"], n, strip)
		if in_t and not in_c:
			add.call("LOG-MISSING", n)
		elif in_c and not in_t:
			free.append("core-only name: %s" % n)
	var t_kinds := _illegal_kinds(table)
	var c_kinds := _illegal_kinds(core)
	var pending := {}
	for kind in c_kinds:
		if DPAR1_PENDING_ILLEGAL.has(kind) and int(c_kinds[kind]) <= int(t_kinds.get(kind, 0)):
			pending[kind] = c_kinds[kind]
		else:
			add.call("ILLEGAL-CHOICE", "core end: %s x%d, table x%d" % [kind, c_kinds[kind], t_kinds.get(kind, 0)])
	# TABLE-ILLEGAL (#4285 review): an illegal kind the TABLE's end shows more often than the core's is reported (`table_illegal`), never
	# a class of the core's verdict (D-PAR1: the table side is reported, the core's end is what is gated).
	var table_only := {}
	for kind in t_kinds:
		if int(t_kinds[kind]) > int(c_kinds.get(kind, 0)):
			table_only[kind] = int(t_kinds[kind]) - int(c_kinds.get(kind, 0))
	if table.get("rng") != core.get("rng") and not classes.has("RULE-UNEQUAL"):
		add.call("UNKNOWN", "the tray RNG ends elsewhere with the dice equal")
	for k in ["att", "foe"]:
		if not positions_near(table[k], core[k]):
			free.append("%s positions" % k)
	if table["lines"] != core["lines"]:
		free.append("lines (wording / order)")
	var verdict := "EQUAL"
	for c in DPAR1_ORDER:
		if classes.has(c):
			verdict = c
			break
	return {"verdict": verdict, "classes": classes, "free": free, "pending": pending, "table_illegal": table_only, "ledger": ledger_diff}


## The rolls of one half by side ("att", "foe", or "other:<owner>"), in roll order: {"roll": [count, faces, each die's success against
## the effective target], "target": the printed target (a label), "kind"}.
static func _side_rolls(half: Dictionary) -> Dictionary:
	var out := {}
	for r in half.get("rolls", []):
		var side := _side_of(half, str(r["owner"]))
		if not out.has(side):
			out[side] = []
		var t := clampi(int(r["target"]), 2, 6)
		var hits: Array = (r["faces"] as Array).map(func(f: Variant) -> bool: return int(f) >= t)
		(out[side] as Array).append({"roll": [int(r["count"]), r["faces"], hits], "target": int(r["target"]), "kind": str(r["kind"])})
	return out


## The names of a half's two units and their joined heroes (the roll owners).
static func _unit_names(half: Dictionary) -> Array:
	var owners: Dictionary = half.get("owners", {"att": [half["names"][0]], "foe": [half["names"][1]]})
	return (owners.get("att", []) as Array) + (owners.get("foe", []) as Array)


## The side a roll's owner belongs to. The table names an owner prompt's roll "AI (<unit>)".
static func _side_of(half: Dictionary, owner: String) -> String:
	var o := owner.trim_prefix("AI (").trim_suffix(")") if owner.begins_with("AI (") else owner
	var owners: Dictionary = half.get("owners", {"att": [half["names"][0]], "foe": [half["names"][1]]})
	for side in ["att", "foe"]:
		if (owners.get(side, []) as Array).has(o):
			return side
	return "other:" + o


## The rule-determined outcome of the melee in one half's lines: "melee" = "none" (no melee result: the charge fell short), "draw",
## "both destroyed", "att lost" or "foe lost" (the result line both resolvers print, read for its verdict, not its wording); "morale" =
## the sides that rolled a morale test (a roll of kind "morale"), sorted.
static func melee_outcome(half: Dictionary) -> Dictionary:
	var melee := "none"
	for l in half["lines"]:
		var s := str(l)
		if not s.contains("Melee result:"):
			continue
		melee = "draw" if s.contains("a draw") else "both destroyed" if s.contains("both destroyed") else "?"
		var at := s.find(" loses the melee")
		if at >= 0:
			var head := s.substr(0, at)
			var names: Array = half["names"]
			# The verdict names the loser after the last " — "; a unit name equal on both sides cannot say which (reported as the name).
			var loser := head.substr(head.rfind(" — ") + 3) if head.rfind(" — ") >= 0 else head
			melee = "lost: " + loser
			if str(names[0]) != str(names[1]):
				melee = "att lost" if loser == str(names[0]) else "foe lost" if loser == str(names[1]) else melee
	var morale: Array = []
	for r in half.get("rolls", []):
		var side := _side_of(half, str(r["owner"]))
		if str(r["kind"]) == "morale" and not morale.has(side):
			morale.append(side)
	morale.sort()
	return {"melee": melee, "morale": morale}


static func _illegal_kinds(half: Dictionary) -> Dictionary:
	var out := {}
	for x in half.get("illegal", []):
		var k := str((x as Dictionary).get("kind", "?"))
		out[k] = int(out.get(k, 0)) + 1
	return out


static func _union(a: Array, b: Array) -> Array:
	var out: Array = a.duplicate()
	for x in b:
		if not out.has(x):
			out.append(x)
	out.sort()
	return out


## Whether a line names `n` as a word (no letter right before or after it: "Brutal" is not named by "Brutality"), with every longer
## name of `strip` (the units' own names, the other rule names) cut out first, longest first: a unit "Brutal Boyz" or a line naming
## "Enhanced Havocbound" does not name "Brutal" or "Havocbound".
static func _named_in(lines: Array, n: String, strip: Array = []) -> bool:
	var cut: Array = strip.map(func(x: Variant) -> String: return str(x)).filter(func(x: String) -> bool: return x != n and x.contains(n))
	cut.sort_custom(func(x: String, y: String) -> bool: return x.length() > y.length())
	for l in lines:
		var s := str(l)
		for x in cut:
			s = s.replace(x, "|")
		var at := s.find(n)
		while at >= 0:
			var end := at + n.length()
			if (at == 0 or not _is_letter(s.unicode_at(at - 1))) and (end >= s.length() or not _is_letter(s.unicode_at(end))):
				return true
			at = s.find(n, at + 1)
	return false


static func _is_letter(c: int) -> bool:
	return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)


## The names a unit's own rolls carry: the unit's and its joined heroes'.
static func _chain_names(gu: GameUnit) -> Array:
	var out: Array = [gu.get_name()]
	for h in gu.get_attached_heroes():
		out.append((h as GameUnit).get_name())
	return out


## Every name the rules of `units` (and their joined heroes) may be named by in a battle-log line: each carried rule, its primitive and
## every rule of the unit's book (its faction's rows and the common rows) on the same primitive (a Knightborn unit's 6+ is said as
## "Warding", Valiant's share as "Banner").
static func rule_name_universe(units: Array) -> Array:
	var seen := {}
	for u in units:
		for gu in [u] + (u as GameUnit).get_attached_heroes():
			var system := RulesRegistry.system_of_unit(gu)
			var faction := RulesRegistry.faction_of_unit(gu)
			var book: Array = []
			var m := RulesRegistry.map_for(system)
			var factions: Dictionary = m.get("factions", {})
			var key := faction if factions.has(faction) else SpellsRegistry.book_key(system, faction)
			book.append_array((factions.get(key, {}) as Dictionary).keys())
			book.append_array((m.get("common", {}) as Dictionary).keys())
			for n in labels_of(gu):
				seen[n] = true
				var p := _primitive_of(system, faction, n)
				if p == "":
					continue
				seen[p] = true
				for other in book:
					if _primitive_of(system, faction, str(other)) == p:
						seen[str(other)] = true
	var out: Array = seen.keys()
	out.sort()
	return out


static func _primitive_of(system: String, faction: String, n: String) -> String:
	var p: Variant = RulesRegistry.lookup(system, faction, n).get("primitive")
	return str(p) if p is String else ""


## Plan E (step 4a): one AI charge compared door-vs-table (`table` = `_run_ai_melee`, `core` = capture before the move + door). "dpar1"
## is the same pair read by `compare_charge_dpar1` (meaningful only with a dice tap, `dump_dir`; else its verdict is INSTRUMENT).
static func charge(main: Node, att: Variant, foe: Variant, seed_n: int, opts := {}) -> Dictionary:
	var table := frozen_half(str(opts.get("key", "")))
	if table.is_empty():
		table = await _charge_half(main, att, foe, seed_n, false, opts)
		freeze_half(str(opts.get("key", "")), table)
	var core := await _charge_half(main, att, foe, seed_n, true, opts)
	var cmp := compare_charge(table, core)
	return {"table": table, "core": core, "taken": int(core["core"]) == 1 and int(table["core"]) == 0,
		"refusals": table["refusals"], "deny": table["deny"], "labels": table["labels"], "names": table["names"],
		"equal": cmp["first_diff"] == "", "first_diff": cmp["first_diff"], "diffs": cmp["diffs"], "free_position": cmp["free"],
		"dpar1": compare_charge_dpar1(table, core)}


## M1 (one-core-melee): the table's AI melee (`_run_ai_melee`) is deleted, so a charge's TABLE half is its frozen record: every half a
## test names by `opts["key"]` was captured from `_run_ai_melee` at rules epoch 114 on the last commit that still had it
## (NML_FREEZE_CHARGE=<file> appends each table half the run computes; `tools`-free, `var_to_str` keeps positions and the RNG state
## exact). `FROZEN_PATH` holds them; a key it lacks runs the table half (only where the table still exists).
const FROZEN_PATH := "res://test/fixtures/one_core/charge_table_halves_114.txt"
static var _frozen: Dictionary = {}
static var _frozen_read := false


static func frozen_half(key: String) -> Dictionary:
	if key == "":
		return {}
	if not _frozen_read:
		_frozen_read = true
		if FileAccess.file_exists(FROZEN_PATH):
			for line in FileAccess.get_file_as_string(FROZEN_PATH).split("\n", false):
				var row: Variant = str_to_var(line)
				if row is Array and (row as Array).size() == 2:
					_frozen[str(row[0])] = row[1]
	return (_frozen.get(key, {}) as Dictionary).duplicate(true)


## Capture mode (NML_FREEZE_CHARGE=<absolute file>): one `var_to_str` line [key, table half] per keyed charge, appended.
static func freeze_half(key: String, half: Dictionary) -> void:
	var path := OS.get_environment("NML_FREEZE_CHARGE")
	if key == "" or path == "":
		return
	var f := FileAccess.open(path, FileAccess.READ_WRITE if FileAccess.file_exists(path) else FileAccess.WRITE)
	if f == null:
		return
	f.seek_end()
	var keep := half.duplicate(true)
	keep.erase("rule_names")   # the core half carries the same universe (the same two units)
	f.store_line(var_to_str([key, keep]).replace("\n", " "))
	f.close()


## The activation-start triggers the charger's chain carries, which the sweep never fires (no `begin_activation`, no AI body):
## "beat" (a `CAST_BEAT_PRIMITIVES` rule), "surprise", "caster", "reanimation", "spawn". A row with one compares the charge
## WITHOUT its start; its equality says nothing about the trigger.
static func start_slot(u: GameUnit) -> Array:
	var out: Array = []
	if not CoreActivation.cast_chain_clear(u):
		out.append("beat")
	if CoreActivation._surprise_chain(u):
		out.append("surprise")
	for p in ["Caster", "Reanimation", "Spawn"]:
		if ([u] + u.get_attached_heroes()).any(func(x) -> bool: return x is GameUnit and CoreSlice.carries(x as GameUnit, [p])):
			out.append(p.to_lower())
	return out


## Plan E (step 4b): whether a `load_list` entry carries at least one melee weapon (`range_value <= 0`, `attacks > 0`).
static func has_melee(entry: Dictionary) -> bool:
	var ou: OPRApiClient.OPRUnit = entry["unit"]
	return ou.weapons.any(func(w: OPRApiClient.OPRWeapon) -> bool: return w.range_value <= 0 and w.attacks > 0 and w.count > 0)


## Plan E (step 4b): what `MELEE_DENY_PATH` plus `charge_refusals`'s structural gates would refuse for this charge.
static func melee_deny_refusals(att: GameUnit, foe: GameUnit, refusals: Array) -> Array:
	var out: Array = CoreSlice.melee_refusals(att, false, true) + CoreSlice.melee_refusals(foe, true, true).map(func(r: String) -> String: return "target_" + r)
	return out + refusals.filter(func(r: String) -> bool: return CHARGE_STRUCTURAL.has(r) and not out.has(r))


## Plan E (step 4b): melee sweep over one ring pairing: every melee unit of one list charges every enemy unit of the other, `seeds` times.
static func sweep_melee_pair(main: Node, a: Dictionary, b: Dictionary, seeds: int, dump_dir: String, first_id := 0, opts := {}) -> Array:
	var rows: Array = []
	var id := first_id
	var call_opts: Dictionary = opts.merged({"bypass_slice": true, "dump_dir": dump_dir})
	for dir in 2:
		var chargers: Array = ((a["units"] if dir == 0 else b["units"]) as Array).filter(has_melee)
		var foes: Array = b["units"] if dir == 0 else a["units"]
		for att in chargers:
			for foe in foes:
				for s in seeds:
					var r: Dictionary = await charge(main, att, foe, s, call_opts)
					rows.append({"id": id, "pair": "%s | %s" % [a["name"], b["name"]], "dir": dir, "seed": s,
						"att": (r["names"] as Array)[0], "tgt": (r["names"] as Array)[1], "table": r["table"], "core": r["core"],
						"deny": r["deny"], "charge_first_diff": r["first_diff"], "diffs": r["diffs"], "free_position": r["free_position"],
						"dpar1": r["dpar1"]})
					id += 1
	return rows
