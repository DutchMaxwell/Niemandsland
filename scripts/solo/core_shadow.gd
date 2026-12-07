class_name CoreShadow
extends RefCounted
## C-3 (shadow run): env NML_CORE_SHADOW=1 (test soaks only, default OFF). The core keeps a board for EVERY OPR AI
## activation, not only for a plain one, and an in-memory tap holds the table's tray rolls of that activation. Counting only: the
## table resolves as always, the capture draws no die and writes no line. Flag off: no capture, no tap entry - byte-identical play.
## The volley, cast and melee shadow compares are gone (the core resolves all three); the tap and legality helpers remain.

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
	if not enabled() or peek == null or not CoreActivation.applies(main) or not peek.source_data is OPRApiClient.OPRUnit:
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
	tap.clear()
	tapping = false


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
