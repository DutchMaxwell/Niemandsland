class_name SightFan
extends RefCounted
## Pure sight+range fan geometry (maintainer sketch 2026-07-16): the region a unit can SEE AND SHOOT,
## computed per model and rendered as the union — the player's "what is a legitimate target" overlay.
## VOLUMETRIC since the elevation program (Phase A): every ray asks the SAME truth the dice ask
## (the core's `NmlSight` of terrain_overlay.sight()), so the yellow overlay and the shooting gate can
## never disagree again. The old raymarch owned its own copy of the see-in/out zone rules and was blind
## to height — a model standing on a container roof got no fan at all (NML-968).
## Pure + headless-testable; the renderer unions the per-model polygons.

const RAYS := 180
const STEP_M := 0.0381   # half a 3" terrain cell — the same granularity the engine's LOS march uses
const REFINE_ITERS := 4  # bisection per stopped ray: 0.0381m / 2^4 ≈ 2.4mm — kills the stair-stepping
                         # at zone boundaries (field-test Bug 15) for 4 extra samples per blocked ray

## The base (circumscribing radius, metres) of the TARGET the fan assumes stands at each spot: the fan answers
## "would a model standing here be visible", and a 25 mm base carries the smallest official model height (the core's
## table says 1"). A display aid — the real shooting query uses each real target's own shape.
const TARGET_BASE_R_M := 0.0125


## One model's fan polygon (closed ring, one vertex per ray). `eye` is the model's EYE in world metres —
## its flat position carrying the height it really looks from (standing y + its unit's sight height, the gate's
## cylinder), so a model on a container roof looks OVER its box instead of being walled in by it. `base_r` is the
## unit's sight radius (the gate's), `sight` the board's `NmlSight` (terrain_overlay.sight()). `range_m` is
## measured FROM THE BASE EDGE.
static func fan_polygon(eye: Vector3, base_r: float, range_m: float, sight: Object,
		rays: int = RAYS) -> PackedVector2Array:
	var poly := PackedVector2Array()
	var origin := Vector2(eye.x, eye.z)
	for k in range(rays):
		var ang := TAU * float(k) / float(rays)
		var dir := Vector2(cos(ang), sin(ang))
		var start := origin + dir * base_r
		poly.append(start + dir * _sight_limited(eye, base_r, start, dir, range_m, sight))
	return poly


## March one ray: how far (metres) along `dir` a target would still be visible from `eye`. The ray stops
## at the FIRST blocked sample — what lies beyond a shadow is dropped, so the polygon keeps the single
## boundary the renderer fills.
static func _sight_limited(eye: Vector3, base_r: float, start: Vector2, dir: Vector2, max_d: float,
		sight: Object) -> float:
	var d := 0.0
	while d < max_d - 0.0001:
		var next_d := minf(d + STEP_M, max_d)
		if _blocked(eye, base_r, start + dir * next_d, sight):
			return _refine_boundary(eye, base_r, start, dir, d, next_d, sight)
		d = next_d
	return max_d


## The ONE sight truth, asked for a single ray sample: can `eye` see a model standing at the flat point
## `p`? The assumed target STANDS on whatever surface is there — a container roof carries models, so the
## question at that spot is "can I see someone up there", not "can I see into the box". Terrain only:
## other units' bases are not part of the range overlay. The shooter is the gate's cylinder (`base_r`, its eye at
## `eye`, so a base planted in a wood sees out of it), the target the smallest official model.
static func _blocked(eye: Vector3, base_r: float, p: Vector2, sight: Object) -> bool:
	if sight == null:
		return false   # no board wired (headless): an open table
	var ground := float(sight.surface_y(p))
	var target_h := float(sight.shaped_height_m(TARGET_BASE_R_M, 0.0, 0.0, AiActRecorder.rules_epoch))
	return not bool(sight.terrain_los(PackedFloat64Array([eye.x, eye.y, eye.z, base_r, 0.0]),
		PackedFloat64Array([p.x, ground, p.y, TARGET_BASE_R_M, target_h]), false))


## Bisect the exact stop distance inside (lo, hi]: at `lo` the ray was still running, at `hi` the sight
## was blocked. 4 iterations narrow the STEP_M quantisation to ~2.4mm so adjacent rays stop on the SAME
## terrain edge instead of different march steps (the fuzzy/jagged fan borders, field-test Bug 15).
static func _refine_boundary(eye: Vector3, base_r: float, start: Vector2, dir: Vector2, lo: float, hi: float,
		sight: Object) -> float:
	for _i in range(REFINE_ITERS):
		var mid := (lo + hi) * 0.5
		if _blocked(eye, base_r, start + dir * mid, sight):
			hi = mid
		else:
			lo = mid
	return lo


## Union of per-model fan polygons (Geometry2D.merge_polygons, accumulated). Returns Array[PackedVector2Array]
## — disjoint groups stay separate polygons; holes (rare) are dropped (display overlay, not rules resolution).
static func union_fans(polys: Array) -> Array:
	var acc: Array = []
	for p in polys:
		var poly := p as PackedVector2Array
		if poly.size() < 3:
			continue
		if acc.is_empty():
			acc.append(poly)
			continue
		var merged_any := false
		for i in range(acc.size()):
			var m := Geometry2D.merge_polygons(acc[i], poly)
			var outer: Array = []
			for piece in m:
				if not Geometry2D.is_polygon_clockwise(piece):   # CW = hole in Godot's convention
					outer.append(piece)
			if outer.size() == 1:   # merged into one outline → replace and stop
				acc[i] = outer[0]
				merged_any = true
				break
		if not merged_any:
			acc.append(poly)
	return acc
