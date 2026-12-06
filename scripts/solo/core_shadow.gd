class_name CoreShadow
extends RefCounted
## C-3 (shadow run): env NML_CORE_SHADOW=1 (test soaks only, default OFF). The core keeps a board for EVERY OPR AI
## activation, not only for a plain one, and an in-memory tap holds the table's tray rolls of that activation. Counting only: the
## table resolves as always, the capture draws no die and writes no line. Flag off: no capture, no tap entry - byte-identical play.
## The volley and cast compares are gone (the core resolves both); the melee shadow below replays the table's AI charges.

static var _env := -1
## The table's tray rolls since this activation's shadow capture, in order: {kind, count, target, faces, owner, leg}.
static var tap: Array = []
## True while a shadow board is open (the tray's tap appends only then).
static var tapping := false
## The first difference in words (which roll, which unit), for the report's diagnosis; set by `melee_compare`/`_state_diff`.
static var _detail := {}
## The replay gates' reading (tools/parity/parity_compare.py): these kinds fold to "attack", a defense target clamps to 2..6.
const FOLD := ["morale", "fearless", "no_retreat", "regeneration", "ravage", "battleborn", "dangerous"]
## Gate 10 (game 12): the units already wiped when this activation's board was captured. A joined hero whose host
## was gone before the activation fights on alone (p.14) and owns its Shaken; a stale host flag is not mirrored.
static var _wiped_at_capture: Dictionary = {}


## EPOCH_94_PARITY_BATCH: env NML_CORE_SHADOW_SLOTS=1|on (soaks only, default OFF) compares WHICH models survived, below the
## epoch too: the core's old f64 casualty order parts mirror models of a symmetric formation the other way than the table, so a
## compare below 94 reads "positions" on such boards (a soak that wants the prevalence of that gap turns it on). From epoch 94 the
## compare is always on: the epoch claims the table's order.
static var _slots_env := -1


static func slots_enabled() -> bool:
	if _slots_env < 0:
		var raw := OS.get_environment("NML_CORE_SHADOW_SLOTS").to_lower()
		_slots_env = 1 if (raw == "1" or raw == "on") else 0
	return _slots_env == 1 or AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_94_PARITY_BATCH


## The flag, read once: ON only for "1" / "on".
static func enabled() -> bool:
	if _env < 0:
		var raw := OS.get_environment("NML_CORE_SHADOW").to_lower()
		_env = 1 if (raw == "1" or raw == "on") else 0
	return _env == 1


## The shadow board of the AI activation about to start (`peek`, before its move): a core handle, 0 with the flag off,
## no core at this table or a non-OPR unit. Opens the tap on a handle, empties it either way.
static func capture(main, peek: GameUnit) -> int:
	tap.clear()
	tapping = false
	if not (enabled() or melee_enabled()) or peek == null or not CoreActivation.applies(main) or not peek.source_data is OPRApiClient.OPRUnit:
		return 0
	var h := CoreActivation.capture(main)
	tapping = h != 0
	note_wiped(main.opr_army_manager)
	return h


## The units with no living model at this activation's capture (`_wiped_at_capture`, read by `_state_diff`).
static func note_wiped(army: OPRArmyManager) -> void:
	_wiped_at_capture = {}
	for gu in army.get_all_game_units():
		if gu is GameUnit and (gu as GameUnit).get_alive_count() <= 0:
			_wiped_at_capture[(gu as GameUnit).unit_id] = true


## One table tray roll, kept while a shadow board is open (main.gd's `_solo_tray_roll` calls it with `faces` known).
static func note_roll(kind: String, count: int, target: int, faces: Array, owner: String, leg: String) -> void:
	if tapping:
		tap.append({"kind": kind, "count": count, "target": target, "faces": faces.duplicate(), "owner": owner, "leg": leg})


## Two gate keys are one roll: equal, or equal but for a core owner that is a joined hero of the table's owner.
static func same_roll(core_key: Array, table_key: Array, host_of: Dictionary) -> bool:
	return core_key == table_key or (core_key.slice(0, 3) == table_key.slice(0, 3) and host_of.get(core_key[3], "") == table_key[3])


## A roll by the replay gates' reading: (kind, count, target, owner); the table's owner "AI (<name>)" reads "<name>".
static func gate_key(r: Dictionary, table: bool) -> Array:
	var kind := str(r["kind"])
	kind = "attack" if FOLD.has(kind) else kind
	var target := clampi(int(r["target"]), 2, 6) if kind == "defense" else int(r["target"])
	var owner := str(r["owner"])
	if table and owner.begins_with("AI (") and owner.ends_with(")"):
		owner = owner.substr(4, owner.length() - 5)
	return [kind, int(r["count"]), target, owner]


## The first unit field where the core's end state differs from the table's board now: "" = equal, else "<field>".
static func _state_diff(main, core_plain: Dictionary) -> String:
	var table: Dictionary = BattleSim.capture(main.opr_army_manager)   # the four fields need no objective, cover or LOS read
	var core_units: Dictionary = core_plain.get("units", {})
	var none := {"alive": 0, "wounds": []}
	for uid in core_units.keys() + (table["units"] as Dictionary).keys():
		var a: Dictionary = table["units"].get(uid, none)
		var b: Dictionary = core_units.get(uid, none)
		for k in ["alive", "wounds", "shaken", "fatigued"]:
			var core_v: Variant = _field(b, k)
			# The core shakes the host only; landing its delta mirrors that onto the joined hero (`land_delta` ->
			# `_solo_mirror_shaken`, as the table's own morale does), so a hero reads its host's core Shaken here.
			var host := str(a.get("attached_to", ""))
			if k == "shaken" and host != "" and core_units.has(host) and not _wiped_at_capture.has(host):
				core_v = maxi(int(core_v), _field(core_units[host], k))
			if _field(a, k) != core_v:
				_detail = {"unit": str(uid), "table": _field(a, k), "core": core_v}
				return k
	return ""


## A table roll as the record shows it: its own kind (unfolded), count, target, owner and leg.
static func _raw(r: Dictionary) -> Array:
	return [str(r["kind"]), int(r["count"]), int(r["target"]), str(r["owner"]), str(r["leg"])]


## One compared field: ints, and the living models' wounds as a sorted multiset (which of equal models fell is a tie).
static func _field(u: Dictionary, k: String) -> Variant:
	if k == "wounds":
		var w: Array = (u.get(k, []) as Array).map(func(x: Variant) -> int: return int(x))
		w.sort()
		return w
	return int(u.get(k, 0))


## Closes the activation's shadow board (every exit of the AI body, and a game reset): the handle is released, the tap
## emptied.
static func release(main) -> void:
	if int(main._solo_core_shadow_h) != 0 and is_instance_valid(main.solo_controller):
		var core: Object = main.solo_controller._core_node_ready()
		if core != null:
			core.release(int(main._solo_core_shadow_h))
	main._solo_core_shadow_h = 0
	melee_end(main)
	_melee = {}
	_core_rolls = []
	tap.clear()
	tapping = false


## The melee shadow: env NML_CORE_SHADOW_MELEE=1|on|deny (soaks only, default OFF). With the charge door off
## the table fights every AI charge; for each one the active view's slice WOULD take (`1`/`on`: live allow file; `deny`:
## the melee deny file) the shadow board replays it through the core's step path with the table's own faces and compares
## rolls, end state, positions (XZ, within 0.01") and lines. Counting only; the charge door is untouched.
static var _melee_env := -1   # -1 unread, 0 off, 1 allow view (1/on), 2 deny view (deny)
## One record per AI charge seen: {charger, target, taken, why, deny, rules, equal, first_diff, detail, core_rolls}.
static var melee_records: Array = []
## The charge in flight: {why, deny, charger, target, rules, lines}; {} = none. `_line_fn` taps the battle log while the table fights it.
static var _melee: Dictionary = {}
static var _line_fn: Callable
## Full core `need_roll` stream emitted during the last `_melee_diff` replay, in order (up through any diverging roll).
static var _core_rolls: Array = []


static func _read_melee_env() -> int:
	if _melee_env < 0:
		var raw := OS.get_environment("NML_CORE_SHADOW_MELEE").to_lower()
		_melee_env = 2 if raw == "deny" else (1 if raw in ["1", "on"] else 0)
	return _melee_env


static func melee_enabled() -> bool:
	return _read_melee_env() > 0


static func melee_deny_view() -> bool:
	return _read_melee_env() == 2


## Rule labels carried by `gu` (unit rules, weapon rules, joined heroes' rules), base names deduplicated in order.
static func _rule_labels(gu: GameUnit) -> Array:
	var out: Array = []
	if gu == null:
		return out
	var add := func(r: Variant) -> void:
		var l := CoreSlice.rule_label(r)
		if l != "" and not out.has(l):
			out.append(l)
	for r in gu.get_special_rules():
		add.call(r)
	if gu.source_data is OPRApiClient.OPRUnit:
		for w in (gu.source_data as OPRApiClient.OPRUnit).weapons:
			for r in w.special_rules:
				add.call(r)
	for hero in gu.get_attached_heroes():
		for l in _rule_labels(hero as GameUnit):
			if not out.has(l):
				out.append(l)
	return out


## One core `need_roll` step as the melee shadow record keeps it: unfolded kind, count, target, owner, expected face count.
static func _core_roll(r: Dictionary) -> Dictionary:
	return {"kind": str(r["kind"]), "count": int(r["count"]), "target": int(r["target"]), "owner": str(r["owner"]), "faces": int(r["faces"])}


## Before the table fights the charge: the slice's reading (start sizes), both names/rules, and the battle-log tap.
static func melee_begin(main, unit: GameUnit, report: Dictionary) -> void:
	melee_end(main)
	if not melee_enabled() or int(main._solo_core_shadow_h) == 0:
		return
	var target: GameUnit = report.get("target") as GameUnit
	var deny: Array = CoreActivation.charge_refusals(main, unit, report, true)
	var why: Array = deny.duplicate() if melee_deny_view() else CoreActivation.charge_refusals(main, unit, report, false)
	_melee = {"why": why, "deny": deny, "charger": unit.get_name() if unit != null else "", "target": target.get_name() if target != null else "",
		"rules": {"charger": _rule_labels(unit), "target": _rule_labels(target)}, "lines": []}
	var lines: Array = _melee["lines"]
	_line_fn = func(e: Dictionary) -> void: lines.append("%s|%s" % [BattleLog.Category.keys()[int(e["category"])], str(e["text"])])
	main.battle_log.entry_added.connect(_line_fn)


## The tap closes (every exit, `release`).
static func melee_end(main) -> void:
	if _line_fn.is_valid() and main.battle_log != null and main.battle_log.entry_added.is_connected(_line_fn):
		main.battle_log.entry_added.disconnect(_line_fn)
	_line_fn = Callable()


## After the table fought the charge: one record; a charge the active view takes is replayed and compared.
static func melee_compare(main, unit: GameUnit, report: Dictionary) -> void:
	if _melee.is_empty():
		return
	melee_end(main)
	var m := _melee
	_melee = {}
	var rec := {"charger": m["charger"], "target": m["target"], "taken": (m["why"] as Array).is_empty(),
		"why": m["why"], "deny": m["deny"], "rules": m["rules"], "equal": false, "first_diff": "", "detail": {}, "core_rolls": []}
	if rec["taken"]:
		rec["first_diff"] = _melee_diff(main, unit, report, m["lines"])
		rec["equal"] = rec["first_diff"] == ""
		rec["detail"] = _detail
		rec["core_rolls"] = _core_rolls
		rec.merge(_legal)
	melee_records.append(rec)


static func _melee_diff(main, unit: GameUnit, report: Dictionary, table_lines: Array) -> String:
	var core: Object = main.solo_controller._core_node_ready()
	var h := int(main._solo_core_shadow_h)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": (report["target"] as GameUnit).unit_id}]
	var rolls: Array = tap.filter(func(r: Dictionary) -> bool: return not ["cast", "spell"].has(str(r["leg"])))
	var r: Dictionary = core.step_activation(h, unit.unit_id, t, false)
	_detail = {}
	_core_rolls = []
	var i := 0
	while str(r["step"]) == "need_roll":
		_core_rolls.append(_core_roll(r))
		if i >= rolls.size() or not same_roll(gate_key(r, false), gate_key(rolls[i], true), {}) or (rolls[i]["faces"] as Array).size() != int(r["faces"]):
			_detail = {"core": gate_key(r, false), "table": _raw(rolls[i]) if i < rolls.size() else []}
			return "rolls"
		t.append({"t": "faces", "faces": rolls[i]["faces"]})
		i += 1
		r = core.step_activation(h, unit.unit_id, t, false)
	if str(r["step"]) != "done":
		_detail = {"reason": str(r.get("reason", r.get("id", "")))}
		return str(r["step"])
	if i < rolls.size():
		_detail = {"table": rolls.slice(i, i + 4).map(_raw)}
		return "table_rolled_more"
	var plain: Dictionary = core.plain_of(int(r["handle"]))
	core.release(int(r["handle"]))
	var diff := _state_diff(main, plain)
	if diff == "":
		diff = _positions_diff(main, plain)
	diff = _legality(main, r, diff, [unit, report["target"]])
	if diff == "":
		var cite := OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))
		var core_lines: Array = (r.get("lines", []) as Array).map(func(l: Dictionary) -> String:
			return "%s|%s" % [BattleLog.Category.keys()[int(l["category"])], str(l["text"]).replace("{cite}", cite)])
		var said: Array = table_lines.filter(func(l: String) -> bool: return not is_roll_line(l))   # the tray's roll lines are the table's
		if said != core_lines:
			_detail = {"table": said, "core": core_lines}
			diff = "lines"
	return diff


## A table log line that is one of the tray's DICE lines ("COMBAT|AI (Unit): 6 4 → 2 hits (4+)", "... defends: ..."): the core's lines never carry
## those (the tray does), so the compare drops them from the table's side. A rule line that merely contains an arrow ("Blast(3): 1 hit ×3 → 3 hits") is
## not one: the old `contains(" → ")` filter dropped it from the table's side only and read it as a core-only line (melee soak 21.11., Wardens).
static func is_roll_line(line: String) -> bool:
	var text: String = line.get_slice("|", 1) if line.contains("|") else line
	return text.begins_with("AI (") and text.contains(" → ")


## PARITY_RULING (docs/one_core/PARITY_RULING.md, item 4): the legality of both ends, read by the core's one checker.
## `_legal` = {"core_illegal": the done step's own list (the units the core moved), "table_illegal": the checker on the TABLE's
## board now for `units`, "free_position": a `positions` difference}. Where the models stand is a free choice: a `positions` diff
## is reported there and is no mismatch; an illegal core end is ("core_illegal"); the table's is reported, not a mismatch.
static var _legal := {}

static func _legality(main, r: Dictionary, diff: String, units: Array) -> String:
	_legal = {"core_illegal": r.get("illegal", []), "table_illegal": table_illegal(main, units), "free_position": {}}
	if diff == "positions":
		_legal["free_position"] = _detail
		_detail = {}
		diff = ""
	if diff == "" and not (_legal["core_illegal"] as Array).is_empty():
		_detail = {"illegal": _legal["core_illegal"]}
		diff = "core_illegal"
	return diff


## The checker over `units` on the board as the table holds it now. A board that cannot be captured reads one "unchecked" entry,
## never an empty (legal-looking) list. Also read by the roster sweep's table half. A named unit's joined heroes are read with it: the
## core's own list names every unit that moved, a joined hero included (a joined hero's forbidden rest stood on both boards but read as
## core-only, because the table half checked only the host and the target).
static func table_illegal(main, units: Array) -> Array:
	var core: Object = main.solo_controller._core_node_ready()
	var h := CoreActivation.capture(main) if core != null else 0
	if h == 0:
		return [{"kind": "unchecked"}]
	var named: Array = []
	for u in units:
		for w in [u] + (u as GameUnit).get_attached_heroes():
			if not named.has(w):
				named.append(w)
	var keys := PackedStringArray(named.map(func(u: GameUnit) -> String: return u.unit_id))
	var out: Array = core.check_rest(h, keys).get("illegal", [{"kind": "unchecked"}])
	core.release(h)
	return out


## The first unit whose living models stand elsewhere in the core (XZ, sorted, 0.01"): "" = none, else "positions". Models of
## one unit are told apart by where they stand, so this is the reading of WHICH models survived (counts and wounds are `_state_diff`'s).
static func _positions_diff(main, core_plain: Dictionary) -> String:
	var table: Dictionary = BattleSim.capture(main.opr_army_manager)
	for uid in table["units"]:
		var xz := func(ps: Array) -> Array:
			var out: Array = ps.map(func(p: Variant) -> Vector2: return Vector2(p[0], p[2]) / 0.0254)   # Vector3 (table) or [x, y, z] (core)
			out.sort()
			return out
		var a: Array = xz.call(table["units"][uid].get("positions", []))
		var b: Array = xz.call((core_plain.get("units", {}) as Dictionary).get(uid, {}).get("positions", []))
		if a.size() != b.size() or range(a.size()).any(func(i: int) -> bool: return (a[i] as Vector2).distance_to(b[i]) > 0.01):
			_detail = {"unit": str(uid), "table": a, "core": b}
			return "positions"
	return ""
