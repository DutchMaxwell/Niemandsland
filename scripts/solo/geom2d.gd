class_name Geom2D
extends RefCounted
## Pure 2D segment, wall-crossing and polyline geometry helpers moved verbatim from the retired
## GDScript movement planner (one-core-move MV-14).

const EPS := 0.0001


## Signed area x2 of triangle abc (>0 left turn, <0 right turn, ~0 collinear).
static func _orient(a: Vector2, b: Vector2, c: Vector2) -> float:
	return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)


## True if collinear point p lies within the bounding box of segment a->b.
static func _on_segment(a: Vector2, b: Vector2, p: Vector2) -> bool:
	return (
		p.x >= minf(a.x, b.x) - EPS
		and p.x <= maxf(a.x, b.x) + EPS
		and p.y >= minf(a.y, b.y) - EPS
		and p.y <= maxf(a.y, b.y) + EPS
	)


## Do segments p1->p2 and p3->p4 intersect (including touching / collinear overlap)?
static func segments_cross(p1: Vector2, p2: Vector2, p3: Vector2, p4: Vector2) -> bool:
	var d1 := _orient(p3, p4, p1)
	var d2 := _orient(p3, p4, p2)
	var d3 := _orient(p1, p2, p3)
	var d4 := _orient(p1, p2, p4)
	if (
		((d1 > 0.0 and d2 < 0.0) or (d1 < 0.0 and d2 > 0.0))
		and ((d3 > 0.0 and d4 < 0.0) or (d3 < 0.0 and d4 > 0.0))
	):
		return true
	if absf(d1) <= EPS and _on_segment(p3, p4, p1):
		return true
	if absf(d2) <= EPS and _on_segment(p3, p4, p2):
		return true
	if absf(d3) <= EPS and _on_segment(p1, p2, p3):
		return true
	if absf(d4) <= EPS and _on_segment(p1, p2, p4):
		return true
	return false


## Endpoints of a wall segment (accepts [a, b] pairs or {"a":, "b":} dictionaries).
static func wall_a(w: Variant) -> Vector2:
	if w is Array:
		return (w as Array)[0]
	return (w as Dictionary).get("a", Vector2.ZERO)


static func wall_b(w: Variant) -> Vector2:
	if w is Array:
		return (w as Array)[1]
	return (w as Dictionary).get("b", Vector2.ZERO)


## True if the straight path a->b crosses any wall segment.
static func path_crosses_wall(a: Vector2, b: Vector2, walls: Array) -> bool:
	for w in walls:
		if segments_cross(a, b, wall_a(w), wall_b(w)):
			return true
	return false


## Distance from point p to segment a->b.
static func point_seg_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len2 := ab.length_squared()
	if len2 < EPS * EPS:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


## Minimum distance between segments p1->p2 and q1->q2 (0 when they cross).
static func seg_seg_distance(p1: Vector2, p2: Vector2, q1: Vector2, q2: Vector2) -> float:
	if segments_cross(p1, p2, q1, q2):
		return 0.0
	return minf(
		minf(point_seg_distance(p1, q1, q2), point_seg_distance(p2, q1, q2)),
		minf(point_seg_distance(q1, p1, p2), point_seg_distance(q2, p1, p2))
	)


## Base-aware wall check for one step p->c: crossing always blocks; with clearance > 0 the step
## may not dip within clearance unless starting inside and escaping outward.
static func wall_blocks(p: Vector2, c: Vector2, wa: Vector2, wb: Vector2, clearance: float) -> bool:
	if segments_cross(p, c, wa, wb):
		return true
	if clearance <= 0.0:
		return false
	if seg_seg_distance(p, c, wa, wb) >= clearance:
		return false
	var d_p := point_seg_distance(p, wa, wb)
	if d_p >= clearance - EPS:
		return true
	return point_seg_distance(c, wa, wb) <= d_p + EPS


## Distance between two consecutive polyline points (Vector2 or Vector3).
static func _point_dist(a: Variant, b: Variant) -> float:
	if a is Vector3:
		return (a as Vector3).distance_to(b as Vector3)
	return (a as Vector2).distance_to(b as Vector2)


## Arc length of a waypoint polyline (Vector2 or Vector3 points).
static func polyline_length(points: Array) -> float:
	var total := 0.0
	for i in range(1, points.size()):
		total += _point_dist(points[i - 1], points[i])
	return total
