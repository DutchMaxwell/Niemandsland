class_name RegimentFormation
extends RefCounted
## Pure ranks-and-files layout for Age of Fantasy: Regiments. Given the per-model
## base footprints and a frontage (models per rank), returns the LOCAL positions of
## each model in a regiment block — tight base-to-base contact, front rank toward
## +Z (the unit's facing, matching the oval/square base "depth = north" convention).
##
## Static and side-effect-free so it is trivially testable; the RegimentTray applies
## these offsets to model nodes and owns the world transform. Re-ranking after a
## casualty passes the remaining footprints and the unit's starting model count —
## the rear rank empties first and the front rank keeps its starting depth.

# === Constants ===

static var _core: Object = null


## Default models-per-rank by unit size, following the AoF:R convention (5-wide for
## 5/10-model units, 3-wide for 3/6, single models stand alone).
static func default_frontage(model_count: int) -> int:
	if model_count <= 1:
		return 1
	if model_count % 5 == 0:
		return 5
	if model_count % 3 == 0:
		return 3
	return min(5, model_count)


## The next frontage in the cycle used by the Regiments frontage-cycle hotkey.
## AoF:R v3.5.1 p.6 "Unit Formations" defines the default (5-wide for 5/10, 3-wide
## for 3/6), but a player may reform to any width 1..N. The cycle walks the common
## widths from widest to narrowest, then wraps: 5 -> 4 -> 3 -> 2 -> 1 -> 5.
## Widths wider than the live model count are skipped (a 3-model remnant can't form
## 5-wide). Returns `current` unchanged if no other option exists (single model).
static func next_frontage(current: int, live_model_count: int) -> int:
	# Candidate widths in cycle order, widest first; AoF:R p.6 sets 5 and 3 as the
	# canonical defaults, the others are valid player reforms (local_offsets clamps).
	const CYCLE := [5, 4, 3, 2, 1]
	var max_width := mini(5, maxi(live_model_count, 1))
	# Build the effective cycle (widths that fit the live model count).
	var effective: Array[int] = []
	for w in CYCLE:
		if w <= max_width and not effective.has(w):
			effective.append(w)
	if effective.size() <= 1:
		return current
	# Find the current width and advance; wrap from the last to the first.
	var idx := effective.find(current)
	if idx == -1:
		# Current width is outside the cycle (e.g. 6-wide custom) -> start at the widest.
		return effective[0]
	return effective[(idx + 1) % effective.size()]


static func _rules_core() -> Object:
	if _core == null and ClassDB.class_exists("NmlCore"):
		_core = ClassDB.instantiate("NmlCore")
	return _core


## Number of ranks (rows) a regiment of `model_count` forms at `frontage`.
static func rank_count(model_count: int, frontage: int) -> int:
	var f := maxi(frontage, 1)
	return int(ceil(float(maxi(model_count, 0)) / float(f)))


## Local positions (Vector3, y = 0) for `footprints.size()` live models arranged in
## ranks of `frontage`. `footprints` are per-model Vector2(width_x, depth_z) in
## metres. The slots are the rules core's (`NmlCore.regiment_slot_offsets`,
## `nml_core::regiment::slot_offsets`): the block is centred on the origin, the front
## rank (index 0) sits toward +Z and a short last rank stands in the files of the
## full ranks (RG-01c). `start_models` is the unit's starting model count: the live
## footprints give the RG-01c slots, and every z is shifted to the starting front
## rank's depth so a back-row casualty never moves the front rank or the front edge
## (RG-28); 0 means the live count.
static func local_offsets(footprints: Array, frontage: int, start_models: int = 0) -> Array:
	var offsets: Array = []
	var alive := footprints.size()
	if alive == 0:
		return offsets
	var fps := PackedVector2Array()
	for fp in footprints:
		fps.append(fp)
	var core: Object = _rules_core()
	if core == null or not core.has_method("regiment_slot_offsets"):
		push_error("RegimentFormation.local_offsets: NmlCore.regiment_slot_offsets is unavailable")
		return offsets
	var slots: PackedVector2Array = core.call("regiment_slot_offsets", fps, frontage)
	var shift_z := 0.0
	if start_models > alive:
		var start_fps := PackedVector2Array(fps)
		var pad: Vector2 = footprints[0]
		while start_fps.size() < start_models:
			start_fps.append(pad)
		var start_slots: PackedVector2Array = core.call(
			"regiment_slot_offsets", start_fps, frontage
		)
		if slots.size() > 0 and start_slots.size() > 0:
			shift_z = start_slots[0].y - slots[0].y
	for i in range(mini(alive, slots.size())):
		var slot := slots[i]
		offsets.append(Vector3(slot.x, 0.0, slot.y + shift_z))
	return offsets
