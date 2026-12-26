class_name MoveLedger
extends RefCounted
## "Path painting" P1 — the movement ledger: every executed human move is recorded as a
## polyline + measured arc length (the proof-of-movement data layer; see docs/ROADMAP.md).
## The model IS the brush: during a drag the anchor's traversed path is sampled, and on
## drop each moved model's own polyline (the anchor path translated to its base, with the
## drop-resolved final position appended) is recorded here and painted by MoveTrails.
##
## This class is PURE data + rules (no nodes, no rendering) so the two behaviours the
## design makes binding are unit-testable:
##   1. MEASUREMENT — the arc length of the polyline that was actually dragged. The path
##      is never re-routed; simplify() only drops near-collinear sample noise.
##   2. ACTIVATION-END CLEARING — a unit's visible trails persist until the END OF THE
##      UNIT'S ACTIVATION (maintainer precision). An activation ends when (a) the same
##      owner commits a move for a DIFFERENT unit (the next activation began), (b) the
##      unit is marked Activated (bookkeeping done), or (c) the round advances. Multiple
##      drops of the SAME unit (moving a unit model by model) accumulate; a single drop
##      spanning several units (sandbox housekeeping) is ONE set — its units do not fade
##      each other (drop_id groups them, including across the per-unit MP messages).
##
## Ledger entries themselves OUTLIVE the visible trail (the design keeps the data for the
## round receipt / replay stages) — note_* only steers what is VISIBLE.

# ===== Constants =====

## Inches -> metres (CODING_STANDARDS §2.2; shared with SeparationChecker et al.).
const INCHES_TO_METERS := 0.0254

## Douglas-Peucker deviation bound (metres) for simplify(): ~2 mm keeps every deliberate
## bend (the taut path is binding geometry) and only drops sampling noise.
const SIMPLIFY_MAX_DEV_M := 0.002

## Consecutive samples closer than this (metres) collapse into one point.
const SIMPLIFY_MIN_DIST_M := 0.003

## Backtrack ("Rückwärtsmalen radiert") tolerance (metres): while the cursor retraces
## toward the start within this perpendicular band of the last recorded leg, the head is
## erased and the budget REFUNDED — so wiggling or repositioning can't inflate the
## measured travel. This 0.25" default is the FLOOR (sampling noise); the drag path widens
## it to the anchor's ribbon half-width (#191 — inside your own painted chalk = retracing,
## see ObjectManager._retrace_tolerance_m), so hand-walked corrections actually refund.
const RETRACE_TOLERANCE_M := 0.00635

## Min forward advance (metres) before a new committed vertex is laid down (~0.2"): keeps
## legs long enough for stable retrace geometry; the live head tracks the cursor between.
const PATH_SAMPLE_MIN_M := 0.005

## climb_report's sample spacing along the polyline (~0.25") — dense enough to catch a
## slab edge crossed mid-leg without missing it between two coarse samples.
const CLIMB_SAMPLE_M := 0.00635
## GF Advanced Rules v3.5.1 p.11: "short terrain up to 1” tall may be ignored for the
## purposes of movement" — a step at or below this is free.
const CLIMB_FREE_IN := 1.0
## GF p.11: terrain over 3" tall is elevated terrain and impassable (unless climbed floor
## by floor, D1a). climb_report only measures; climb_blocks applies this as a refusal.
const CLIMB_MAX_IN := 3.0

## An entry's `round` when it belongs to no activation that still counts: set up in deployment, or walked in an activation
## the unit has finished before it got one more this round.
const NO_ROUND := -1

# ===== State =====

## Every recorded move this session: {owner, unit, unit_name, model, points, inches,
## round, ts_ms}. Kept in memory (small: a few floats per move); round-tagged so later
## stages (receipt/replay) can slice per round.
var entries: Array[Dictionary] = []

## Per owner, "units" maps each current unit to its trail entries. Keep the previous
## set until this drop is complete because units in one drop arrive one at a time.
var _active: Dictionary = {}


# ===== Pure geometry (static) =====

## Arc length of a world-XZ polyline (metres in) in INCHES — the measured truth stamped
## onto every trail. 0.0 for fewer than 2 points.
static func length_inches(points: PackedVector2Array) -> float:
	return length_meters(points) / INCHES_TO_METERS


## Arc length of a world-XZ polyline in METRES — the movement-budget currency for the cap.
static func length_meters(points: PackedVector2Array) -> float:
	var metres := 0.0
	for i in range(1, points.size()):
		metres += points[i - 1].distance_to(points[i])
	return metres


## RETRACE-only pass — the erase half of a drag update: pop every trailing leg the cursor
## `c` has walked back along (within `retrace_tol` of the leg's line, projecting before the
## leg's end). This is the design's "Rückwärtsmalen radiert, Budget kommt zurück" — it
## SHORTENS the net path (refunding the budget) and never appends. Cascades back leg by
## leg, so a full there-and-back collapses to ~0 net; a genuine parallel detour (offset
## beyond the tolerance) is preserved. Returns the shortened path (>=1 point when non-empty).
static func retrace(points: PackedVector2Array, c: Vector2,
		retrace_tol: float = RETRACE_TOLERANCE_M) -> PackedVector2Array:
	var pts := points.duplicate()
	if pts.is_empty():
		return pts
	while pts.size() >= 2:
		var head: Vector2 = pts[pts.size() - 1]
		var prev: Vector2 = pts[pts.size() - 2]
		var seg := head - prev
		var seg_len := seg.length()
		if seg_len < 0.000001:
			pts.remove_at(pts.size() - 1)   # degenerate leg — drop it
			continue
		var dir := seg / seg_len
		var proj := (c - prev).dot(dir)                       # distance along prev -> head
		var perp := (c - (prev + dir * proj)).length()        # offset from the leg's line
		# Retracing = the cursor sits before the head along this leg (proj < seg_len) and
		# close to its line. Pop the head; the next iteration re-checks the shorter path.
		if perp <= retrace_tol and proj < seg_len - 0.000001:
			pts.remove_at(pts.size() - 1)
			continue
		break
	return pts


## Extend the recorded drag polyline toward the current cursor `c`: RETRACE (erase what the
## cursor walked back over — budget refunded) then EXTEND (append `c` as the new head once it
## has advanced at least `sample_min`, so legs stay long enough for stable geometry). The one
## drag-sampler behind the free-drag path (the movement-cap path composes retrace() itself so
## it can clamp the head before appending). Pure + deterministic.
static func extend_path(points: PackedVector2Array, c: Vector2,
		retrace_tol: float = RETRACE_TOLERANCE_M,
		sample_min: float = PATH_SAMPLE_MIN_M) -> PackedVector2Array:
	if points.is_empty():
		return PackedVector2Array([c])
	var pts := retrace(points, c, retrace_tol)
	if pts.is_empty() or pts[pts.size() - 1].distance_to(c) >= sample_min:
		pts.append(c)
	return pts


## Points along `points` spaced at most `step_m` apart (arc length); every original vertex
## is kept exactly (a slab edge that lands on a vertex is never skipped between samples).
static func _sample_polyline(points: PackedVector2Array, step_m: float) -> PackedVector2Array:
	var out := PackedVector2Array([points[0]])
	for i in range(1, points.size()):
		var a: Vector2 = points[i - 1]
		var b: Vector2 = points[i]
		var n := int(ceil(a.distance_to(b) / step_m))
		for k in range(1, maxi(n, 1) + 1):
			out.append(a.lerp(b, float(k) / float(maxi(n, 1))))
	return out


## Climbed distance along a world-XZ polyline (GF p.11): samples every CLIMB_SAMPLE_M and
## reads `surface_fn(xz_m) -> y_m`, folding each step's height into `climb_in` when it is
## over CLIMB_FREE_IN (the FULL height, both up and down — D4a), or free at/below it.
## `max_step_in` is the single biggest |Δy| step seen (free or not) — climb_blocks' own
## >3" impassable check reads it. Returns {"climb_in": float, "max_step_in": float} in
## inches. Pure; 0/0 for fewer than 2 points.
static func climb_report(points: PackedVector2Array, surface_fn: Callable, skirmish: bool = false) -> Dictionary:
	var out := {"climb_in": 0.0, "max_step_in": 0.0}
	if points.size() < 2:
		return out
	var samples := _sample_polyline(points, CLIMB_SAMPLE_M)
	var prev_y: float = surface_fn.call(samples[0])
	for i in range(1, samples.size()):
		var y: float = surface_fn.call(samples[i])
		var step_in: float = absf(y - prev_y) / INCHES_TO_METERS
		if skirmish and y < prev_y and step_in > CLIMB_MAX_IN + 0.00001 and step_in <= 6.00001:
			step_in = 0.0  # GFF p.14 / AoFS p.15: jumps (>3"..6") are free of movement cost; <=3" drops count.
		out["max_step_in"] = maxf(out["max_step_in"], step_in)
		if step_in > CLIMB_FREE_IN:
			out["climb_in"] += step_in
		prev_y = y
	return out


## The STRICT "dry brush" cap's climb verdict for a candidate `report` (climb_report's
## return), given the inch budget `remaining_in` left over after the candidate path's own
## flat cost (so the check is flat + climb together, GF p.11). "" = clear, "over budget" =
## the climb alone would blow what is left, or the impassable message when the single
## biggest step is over CLIMB_MAX_IN — GF p.11 "over 3” tall... impassable". The impassable
## hard stop is opt-in (D5a): only `strict` enforces it here; the drop-time battle log
## flags an over-3" step regardless (step 11). Pure.
static func climb_blocks(report: Dictionary, remaining_in: float, strict: bool) -> String:
	if not strict:
		return ""
	var max_step_in: float = float(report.get("max_step_in", 0.0))
	if max_step_in > CLIMB_MAX_IN:
		return "%.1f\" step — over 3\", impassable" % max_step_in
	if float(report.get("climb_in", 0.0)) > remaining_in:
		return "over budget"
	return ""


## Truncate a world-XZ polyline to a maximum arc length (metres), interpolating the final
## leg so the result is EXACTLY `max_len_m` long — the "dry brush" boundary: the path can't
## represent more travel than the budget. Returns the head-only path for a non-positive
## budget, and the input unchanged when it is already within budget.
static func truncate_to_length(points: PackedVector2Array, max_len_m: float) -> PackedVector2Array:
	if points.is_empty():
		return points.duplicate()
	if max_len_m <= 0.0:
		return PackedVector2Array([points[0]])
	var out := PackedVector2Array([points[0]])
	var acc := 0.0
	for i in range(1, points.size()):
		var a: Vector2 = points[i - 1]
		var b: Vector2 = points[i]
		var seg := a.distance_to(b)
		if acc + seg <= max_len_m + 0.000000001:
			out.append(b)
			acc += seg
		else:
			var remaining := max_len_m - acc
			if remaining > 0.0 and seg > 0.000001:
				out.append(a + (b - a).normalized() * remaining)
			return out
	return out


## Simplify a sampled drag polyline WITHOUT re-routing it: collapse near-duplicate
## samples, then Douglas-Peucker with a millimetre-scale deviation bound so collinear
## sample noise goes away while every deliberate bend stays. Endpoints are always kept
## exactly (the final position is the binding drop-resolved spot).
static func simplify(points: PackedVector2Array,
		max_dev_m: float = SIMPLIFY_MAX_DEV_M,
		min_dist_m: float = SIMPLIFY_MIN_DIST_M) -> PackedVector2Array:
	if points.size() < 2:
		return points.duplicate()
	# Pass 1: drop consecutive near-duplicates, but always keep the exact last point.
	var pts := PackedVector2Array()
	pts.append(points[0])
	for i in range(1, points.size()):
		if pts[pts.size() - 1].distance_to(points[i]) >= min_dist_m:
			pts.append(points[i])
	var last := points[points.size() - 1]
	if pts[pts.size() - 1] != last:
		if pts.size() >= 2 and pts[pts.size() - 1].distance_to(last) < min_dist_m:
			pts[pts.size() - 1] = last   # snap the kept tail onto the true endpoint
		else:
			pts.append(last)
	if pts.size() < 3:
		return pts
	# Pass 2: Douglas-Peucker keep-marking (deviation above the bound = a real bend).
	var keep := PackedByteArray()
	keep.resize(pts.size())
	keep[0] = 1
	keep[pts.size() - 1] = 1
	_dp_mark(pts, 0, pts.size() - 1, max_dev_m, keep)
	var out := PackedVector2Array()
	for i in range(pts.size()):
		if keep[i] == 1:
			out.append(pts[i])
	return out


## The same polyline translated by a constant XZ offset — a formation drag applies ONE
## shared delta to every model, so each model's true path is the anchor path shifted to
## its own base.
static func translated(points: PackedVector2Array, offset: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(points.size())
	for i in range(points.size()):
		out[i] = points[i] + offset
	return out


## The polyline with the drop-RESOLVED final position appended (anti-stacking push-back /
## charge magnet-snap may nudge a base after the last drag sample): a real nudge becomes
## a final leg; a sub-millimetre difference just snaps the endpoint exactly onto it.
static func with_final(points: PackedVector2Array, final: Vector2,
		min_dist_m: float = 0.001) -> PackedVector2Array:
	var out := points.duplicate()
	if out.is_empty():
		out.append(final)
		return out
	if out[out.size() - 1].distance_to(final) >= min_dist_m:
		out.append(final)
	else:
		out[out.size() - 1] = final
	return out


## Min distance (metres) from a point to a polyline — the click-proof hit test (a click
## within the trail's half-width + margin selects it).
static func distance_to_polyline_m(p: Vector2, points: PackedVector2Array) -> float:
	if points.is_empty():
		return INF
	if points.size() == 1:
		return p.distance_to(points[0])
	var best := INF
	for i in range(1, points.size()):
		var a := points[i - 1]
		var ab := points[i] - a
		var len2 := ab.length_squared()
		var d: float
		if len2 < 0.000000001:
			d = p.distance_to(a)
		else:
			var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0)
			d = p.distance_to(a + ab * t)
		best = minf(best, d)
	return best


# ===== Recording (P1) =====

## Record one executed move: unit, model, polyline, measured arc length, round and
## timestamp. Returns the appended entry (the caller stamps entry["inches"] onto the
## visible trail). `points` is duplicated — the entry owns its data. `drop_id` is the
## physical drop's identity (shared with the trail visuals + the MP messages) so a
## take-back can erase exactly this drop's proof (#162).
func record(owner: int, unit_key: String, unit_name: String, model_id: int,
		points: PackedVector2Array, round_num: int, drop_id: int = -1, climb_in: float = 0.0) -> Dictionary:
	var climb := maxf(0.0, climb_in)
	var entry := {
		"owner": owner,
		"unit": unit_key,
		"unit_name": unit_name,
		"model": model_id,
		"points": points.duplicate(),
		"inches": length_inches(points) + climb,
		"climb_in": climb,
		"round": round_num,
		"ts_ms": Time.get_ticks_msec(),
		"drop_id": drop_id,
	}
	entries.append(entry)
	var units: Dictionary = _active.get(owner, {}).get("units", {})
	if units.has(unit_key):
		units[unit_key].append(entry)
	return entry


## Only the current trail counts. The historical ledger also contains earlier moves. A drag that belongs to no round (a move after a
## melee, a placing) is no part of the unit's own move.
func travel_inches(owner: int, unit_key: String, model_id: int) -> float:
	var units: Dictionary = _active.get(owner, {}).get("units", {})
	var total := 0.0
	for entry in units.get(unit_key, []):
		if entry["model"] == model_id and entry["round"] != NO_ROUND:
			total += float(entry["inches"])
	return total


## Take-back (#162): erase every entry of ONE physical drop — the proof must reflect
## reality. Earlier pickups in a continuing trail still count.
func remove_drop(owner: int, unit_key: String, drop_id: int) -> void:
	var units: Dictionary = _active.get(owner, {}).get("units", {})
	var trail: Array = units.get(unit_key, [])
	for i in range(entries.size() - 1, -1, -1):
		var e := entries[i]
		if int(e.get("owner", -1)) == owner and str(e.get("unit", "")) == unit_key \
				and int(e.get("drop_id", -2)) == drop_id:
			trail.erase(e)
			entries.remove_at(i)
	if trail.is_empty():
		units.erase(unit_key)


## All recorded entries for one unit (proof lookup / later receipt stages).
func entries_for_unit(unit_key: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry in entries:
		if str(entry.get("unit", "")) == unit_key:
			out.append(entry)
	return out


## FAB-B4 (rules 3.6): model id -> where that model stood BEFORE its first recorded move of `round_num` (the first
## point of its first polyline, world XZ metres). A take-back erased its entry, so an undone drag never counts; a
## model with no entry this round did not move. These are its activation's starts (`close_moves` retires older ones).
func round_starts_for_unit(unit_key: String, round_num: int) -> Dictionary:
	var out := {}
	for entry in entries_for_unit(unit_key):
		var model_id := int(entry.get("model", 0))
		if int(entry.get("round", -1)) == round_num and not out.has(model_id):
			out[model_id] = (entry["points"] as PackedVector2Array)[0]
	return out


## `unit_key` starts one more activation this round (Second Wind): its moves so far are no part of the new one, the proof stays.
func close_moves(unit_key: String) -> void:
	for entry in entries_for_unit(unit_key):
		entry["round"] = NO_ROUND


# ===== Activation-end clearing (the visible-trail rules) =====

## A move for `unit_key` (owned by `owner`) was committed as part of drop `drop_id`.
## Returns the unit keys whose ACTIVATION JUST ENDED — the caller fades their trails.
## Same drop_id = the same physical drop (possibly spanning units, and re-used verbatim
## by the MP messages so both sides fade identically); a NEW drop by the same owner ends
## the previous activation of every unit not part of it.
func note_commit(owner: int, unit_key: String, drop_id: int) -> PackedStringArray:
	var fade := PackedStringArray()
	var cur: Dictionary = _active.get(owner, {})
	if cur.is_empty() or cur["drop"] != drop_id:
		var previous: Dictionary = cur.get("units", {})
		for k in previous:
			if k != unit_key:
				fade.append(k)
		cur = {"drop": drop_id, "units": {}, "previous": previous}
		_active[owner] = cur
	if not cur["units"].has(unit_key):
		cur["units"][unit_key] = cur["previous"].get(unit_key, [])
	return fade


## The unit was marked Activated (locally or via MP sync) — its activation is DONE, the
## trail's caller-side fade follows. Removes the unit from every owner's active set so a
## later commit doesn't try to fade it again.
func note_activation_done(unit_key: String) -> void:
	for cur in _active.values():
		cur["units"].erase(unit_key)
		cur["previous"].erase(unit_key)


## Round advance clears every activation (OPR bookkeeping) — all visible trails end.
## Ledger ENTRIES persist (round-tagged) for the later receipt/replay stages.
func note_round_advance() -> void:
	clear_active()


## End every owner's active trail tracking (round advance / table reset).
func clear_active() -> void:
	_active.clear()


# ===== Internals =====

## Douglas-Peucker keep-marking between kept indices i0..i1: the sample furthest from
## the chord is a real bend when beyond eps — keep it and recurse both halves.
static func _dp_mark(pts: PackedVector2Array, i0: int, i1: int, eps: float,
		keep: PackedByteArray) -> void:
	if i1 <= i0 + 1:
		return
	var a := pts[i0]
	var ab := pts[i1] - a
	var len2 := ab.length_squared()
	var worst := -1.0
	var worst_i := -1
	for i in range(i0 + 1, i1):
		var d: float
		if len2 < 0.000000001:
			d = pts[i].distance_to(a)
		else:
			var t := clampf((pts[i] - a).dot(ab) / len2, 0.0, 1.0)
			d = pts[i].distance_to(a + ab * t)
		if d > worst:
			worst = d
			worst_i = i
	if worst > eps and worst_i > 0:
		keep[worst_i] = 1
		_dp_mark(pts, i0, worst_i, eps, keep)
		_dp_mark(pts, worst_i, i1, eps, keep)
