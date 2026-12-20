class_name MuzzlePoint
extends RefCounted
## Presentation only (nml-dm0u): where a firing model's shot EFFECT starts. The rules tracer and the LOS sight points use
## the unit's sight height (`SoloController.unit_sight_height_m`, a rules value from the base size), which can sit above a
## small model's head, so the muzzle flash, smoke and flamer gout floated over the shooter. The effect now starts at the
## model's own weapon height: a share of its visible height above the base (never above the sight point), pushed forward
## toward the target to the front of the body. Nothing here feeds a rule or the chalk line.

const WEAPON_HEIGHT_SHARE := 0.62   # hands / chest of a standing miniature, as a share of its visible height above the base
const FRONT_SHARE := 0.6            # forward offset toward the target, as a share of the body's visible half-width


## Per sight pair `[[from, to], ...]` (base centres in metres, before the sight height), the shot effect's origin of the
## member's model standing at `from` (its joined Heroes included). `sight_h`: the unit's sight height in metres.
static func origins(member: GameUnit, pairs: Array, sight_h: float) -> Array:
	var models: Array = member.get_alive_models_with_attached() if member != null else []
	var out: Array = []
	for p in pairs:
		out.append(of_model(_nearest(models, p[0]), p[0], p[1], sight_h))
	return out


## One model's effect origin for a shot from `from` toward `to` (metres). No visible mesh: the weapon share of the sight height.
static func of_model(model: ModelInstance, from: Vector3, to: Vector3, sight_h: float) -> Vector3:
	var flat := Vector3(to.x - from.x, 0.0, to.z - from.z)
	var dir := flat.normalized() if flat.length() > 0.0001 else Vector3.ZERO
	var box := visual_box(model)
	if box.size == Vector3.ZERO:
		return from + Vector3.UP * sight_h * WEAPON_HEIGHT_SHARE
	var height := clampf(box.end.y - from.y, 0.0, sight_h)
	return from + Vector3.UP * height * WEAPON_HEIGHT_SHARE + dir * minf(box.size.x, box.size.z) * 0.5 * FRONT_SHARE


## The pairs the shot show draws: each pair's start replaced by the cue's muzzle origin `m` when the cue carries one per pair
## (a cue from a build before nml-dm0u has none: the sight pairs as before).
static func show_pairs(pairs: Array, m: Variant) -> Array:
	if not (m is Array) or (m as Array).size() != pairs.size() \
			or not (m as Array).all(func(v: Variant) -> bool: return v is Vector3 and (v as Vector3).is_finite()):
		return pairs
	var out: Array = []
	for i in pairs.size():
		out.append([m[i], pairs[i][1]])
	return out


## The merged world-space box of the model's visible meshes (zero size when it has none).
static func visual_box(model: ModelInstance) -> AABB:
	var box := AABB()
	if model == null or model.node == null or not is_instance_valid(model.node):
		return box
	var first := true
	for mi in model.node.find_children("*", "MeshInstance3D", true, false):
		var mesh := mi as MeshInstance3D
		if mesh.mesh == null or not mesh.is_visible_in_tree():
			continue
		var b := mesh.global_transform * mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box


static func _nearest(models: Array, at: Vector3) -> ModelInstance:
	var best: ModelInstance = null
	var best_d := INF
	for m in models:
		var mi := m as ModelInstance
		if mi == null or mi.node == null or not is_instance_valid(mi.node):
			continue
		var d := Vector2(mi.node.global_position.x - at.x, mi.node.global_position.z - at.z).length()
		if d < best_d:
			best_d = d
			best = mi
	return best
