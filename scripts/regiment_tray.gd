class_name RegimentTray
extends StaticBody3D
## A persistent movement-tray block for Age of Fantasy: Regiments. It parents the
## unit's model nodes and lays them out in ranks-and-files (RegimentFormation), so
## the whole regiment moves and rotates as ONE rigid object — the tray's local +Z is
## the unit's facing. This is representation/handling only; no game rules are enforced.
##
## Member model nodes keep their own colliders and stay in the "miniature"/"opr_unit"
## groups (measure tool, unit card, casualties still work); each gets a "regiment_tray"
## meta back-pointer so a click on a model can resolve to its tray for selection.

# === Constants ===

const GROUP := "regiment_tray"
const MEMBER_META := "regiment_tray"

# === Public state ===

var frontage: int = 5

## Models the unit started the battle with; the slot grid keeps this depth so a
## casualty never moves the front rank or the front edge (RG-28).
var start_models: int = 0

# === Private state ===

## Display-only facing aids (arrow + toggleable arc quadrants); rebuilt on layout.
var _facing_viz: RegimentFacingVisualizer = null
var _half_extents := Vector2.ZERO  # tray-local half width and half depth, metres
var _start_models := 0

# === Godot ===

func _ready() -> void:
	add_to_group(GROUP)
	add_to_group("selectable")

# === Public ===

## Adopt `models` into this tray and rank them at `new_frontage`. The tray is placed
## at the models' current XZ centroid so the block forms in place; each model is
## reparented and snapped to its rank-and-file slot, facing the tray's +Z.
func form(models: Array, footprints: Array, new_frontage: int, p_start_models: int = 0) -> void:
	frontage = maxi(new_frontage, 1)
	if models.is_empty():
		return
	start_models = maxi(maxi(p_start_models, models.size()), 1)
	var centroid := Vector3.ZERO
	for m in models:
		centroid += (m as Node3D).global_position
	centroid /= float(models.size())
	centroid.y = 0.0
	global_position = centroid
	_start_models = models.size()
	_layout(models, footprints)

## Re-rank the (possibly reduced) member set in place — used after casualties or a
## frontage change. Keeps the tray's transform (facing/position) untouched.
func reform(models: Array, footprints: Array, new_frontage: int = -1) -> void:
	if new_frontage > 0:
		frontage = new_frontage
	start_models = maxi(start_models, models.size())
	_layout(models, footprints)

## The unit's facing direction in world space (local +Z).
func facing_dir() -> Vector3:
	return global_transform.basis.z.normalized()


## The AoF:R regiment pose the core reads (`RegimentPose`): the tray's world yaw, the centre of the
## full starting block's front edge (start ranks at this frontage times base depth, never from
## survivors), frontage and starting model count. Empty when no regiment is attached.
func core_pose() -> Dictionary:
	if not has_meta("regiment") or not (get_meta("regiment") is Regiment):
		return {}
	var reg := get_meta("regiment") as Regiment
	var gu := reg.game_unit as GameUnit
	if gu == null or gu.models.is_empty():
		return {}
	var anchor := global_position + facing_dir() * front_edge_offset(gu)
	return {"facing": global_rotation.y, "anchor": anchor, "frontage": maxi(frontage, 1),
		"start_models": gu.models.size()}


## How far ahead of the tray's origin the starting block's front edge is (metres): half the depth
## of `game_unit`'s start ranks at this frontage.
func front_edge_offset(game_unit) -> float:
	var ranks := int(ceil(float(game_unit.models.size()) / float(maxi(frontage, 1))))
	return float(ranks) * float(game_unit.unit_properties.get("base_depth_mm", 25)) * 0.001 * 0.5


## The block stands where the core's move answer says (`facing` = world yaw, `anchor` =
## centre of the front edge: the inverse of `core_pose`). The members keep the positions the
## core gave them and turn with the tray.
func stand_at_pose(facing: float, anchor: Vector3) -> void:
	var reg := get_meta("regiment") as Regiment if has_meta("regiment") else null
	if reg == null or reg.game_unit == null:
		return
	var kept := {}
	for c in get_children():
		if c is Node3D and c.has_meta(MEMBER_META):
			kept[c] = (c as Node3D).global_position
	global_rotation.y = facing
	var at := anchor - facing_dir() * front_edge_offset(reg.game_unit)
	global_position = Vector3(at.x, global_position.y, at.z)
	for c: Node3D in kept:
		c.global_position = kept[c]


## Project a horizontal drag delta onto a regiment's facing axis (XZ-plane), so the
## block moves only forward/backward along its facing when the player holds Shift
## during a drag. AoF:R v3.5.1 p.8: Rush/Charge are forward-only, Advance allows
## sideways/backward by up to half move — the Shift-lock gives the player the
## forward/backward-only axis; whether the move is legal is the player's call
## (sandbox, "show, don't decide"). `facing_xz` is the world-space facing (any
## non-zero vector); the Y component is ignored.
static func project_drag_onto_facing(delta_xz: Vector3, facing_xz: Vector3) -> Vector3:
	var f := Vector3(facing_xz.x, 0.0, facing_xz.z)
	if f.length_squared() < 0.0000001:
		return delta_xz  # degenerate facing — fall back to unconstrained drag
	f = f.normalized()
	return f * delta_xz.dot(f)


## The nearest quarter-turn (0, 90, 180, 270 degrees) to `rotation_y` (radians).
## AoF:R v3.5.1 p.8 "Pivoting": a Hold action may pivot up to 180°, a Move action
## up to 90° — the four cardinal facings are the natural snap targets. Used by the
## Ctrl+R snap-to-90° shortcut so the player can quickly align a regiment to a
## cardinal facing. Returns the snap angle in radians, in [0, 2*PI).
static func nearest_quarter_turn(rotation_y: float) -> float:
	const QUARTER := PI / 2.0
	# Normalise to [0, 2*PI) before snapping so the result is deterministic.
	var normalized := fmod(rotation_y, TAU)
	if normalized < 0.0:
		normalized += TAU
	var snapped: float = round(normalized / QUARTER) * QUARTER
	# A snap to 2*PI (e.g. -0.2 -> 6.08 -> 2*PI) is equivalent to 0; normalise the
	# result back into [0, 2*PI) so the canonical representative is returned.
	return fmod(snapped, TAU)

## Show or hide the four arcs on this block (display only; the facing arrow
## stays visible). No-op until the block has been laid out at least once.
func set_arc_visible(p_visible: bool) -> void:
	if _facing_viz:
		_facing_viz.set_arc_visible(p_visible)


## Whether the arcs are currently shown on this block.
func is_arc_visible() -> bool:
	return _facing_viz != null and _facing_viz.is_arc_visible()


## Label a world point using the same tray-local corners as the overlay.
func classify_arc(world_point: Vector3) -> RegimentFacingVisualizer.ArcQuadrant:
	var facing := facing_dir()
	return RegimentFacingVisualizer.classify_arc(
		Vector2(facing.x, facing.z),
		Vector2(global_position.x, global_position.z),
		Vector2(world_point.x, world_point.z), _half_extents)

## Re-rank the regiment from its game unit's currently-alive models (used after a
## casualty or revive — the rear rank closes/opens). Keeps the tray transform.
func reform_from_unit(game_unit) -> void:
	var members := collect_members(game_unit)
	if members.nodes.is_empty():
		return
	if game_unit != null:
		start_models = maxi(start_models, game_unit.models.size())
	reform(members.nodes, members.footprints)

## Forming a block supplies the host members it just collected. Deployment can collect them
## again after casualties. The Hero travels with the tray but keeps its own unit and wounds.
## AoF: Regiments Advanced Rules v3.6.1, Heroes & Units with Mixed Base Sizes. The core supplies
## front and side slots in tray-local metres or, before that epoch, a row in world metres.
func seat_with_heroes(core: Object, game_unit, heroes: Array, rules_epoch: int,
		members: Dictionary = {}) -> bool:
	if core == null or heroes.is_empty():
		return false
	if members.is_empty():
		members = collect_members(game_unit)
	var riders: Array = []
	var fps := PackedVector2Array()
	for h in heroes:
		var own := collect_members(h)
		riders.append_array(own.nodes)
		for fp in own.footprints:
			fps.append(fp)
	if members.nodes.is_empty() or riders.is_empty():
		return false
	var n: int = members.nodes.size()
	var slots: PackedVector2Array = core.regiment_block_slots(members.footprints[0], n, fps,
		frontage, rules_epoch)
	var row := PackedVector2Array()
	if slots.is_empty():
		var spot := Vector2(global_position.x, global_position.z)
		row = core.regiment_hero_spots(spot, riders.size())
		if row.size() != riders.size():
			return false
	elif slots.size() == n + riders.size():
		for i in n:
			var m := members.nodes[i] as Node3D
			m.position = Vector3(slots[i].x, m.position.y, slots[i].y)
	else:
		return false
	for j in riders.size():
		var rider := riders[j] as Node3D
		if rider.get_parent() != self:
			rider.reparent(self)
		rider.set_meta(MEMBER_META, self)
		if row.is_empty():
			rider.position = Vector3(slots[n + j].x, rider.position.y, slots[n + j].y)
		else:
			rider.global_position = Vector3(row[j].x, rider.global_position.y, row[j].y)
	return true

## A landing (the core's move answer) set the members' world positions, but the members are
## this tray's children and the tray is the block: a later re-rank (`reform`) lays them out
## around the tray. So the tray goes under the live members' centroid, its height and facing
## kept, and every member keeps its world transform: the core's positions stand.
func follow_members(members: Array) -> void:
	if members.is_empty():
		return
	var centroid := Vector3.ZERO
	for m in members:
		centroid += (m as Node3D).global_position
	centroid /= float(members.size())
	var kept := {}
	for c in get_children():
		if c is Node3D and c.has_meta(MEMBER_META):
			kept[c] = (c as Node3D).global_transform
	global_position = Vector3(centroid.x, global_position.y, centroid.z)
	for c: Node3D in kept:
		c.global_transform = kept[c]


## The regiment trays among `models` (ModelInstance), each once; loose models have none.
static func trays_of(models: Array) -> Array:
	var trays := {}
	for m in models:
		var node: Node3D = (m as ModelInstance).node if m is ModelInstance else null
		if node != null and is_instance_valid(node) and node.get_parent() is RegimentTray:
			trays[node.get_parent()] = true
	return trays.keys()


## The trays of the regiments among the landed `models` (ModelInstance) follow their members.
static func follow_landing(models: Array) -> void:
	for tray: RegimentTray in trays_of(models):
		var reg: Regiment = tray.get_meta("regiment") if tray.has_meta("regiment") else null
		if reg != null and reg.game_unit != null:
			tray.follow_members(collect_members(reg.game_unit).nodes)


## The tray of the block a core move answer poses (`pose`: unit, facing, anchor) stands there,
## and the other table hears it (`broadcast_poses`). A move answered without a pose leaves the
## trays following their members (`follow_landing`).
static func stand_at_core_pose(models: Array, pose: Dictionary, net: Object) -> void:
	for tray: RegimentTray in trays_of(models):
		var reg := tray.get_meta("regiment") as Regiment if tray.has_meta("regiment") else null
		if reg != null and reg.game_unit != null and reg.game_unit.unit_id == str(pose.get("unit", "")):
			tray.stand_at_pose(float(pose["facing"]), pose["anchor"])
	broadcast_poses(net, models)


## Online: one reliable pose per regiment tray among the landed `models`
## (`NetworkManager.broadcast_regiment_pose`), so the other table shows the block where the
## rules core put it. The unreliable move batch cannot: its receiver looks up the
## ObjectManager's direct children, and members are children of their tray.
static func broadcast_poses(net: Object, models: Array) -> void:
	if net == null or not net.has_method("broadcast_regiment_pose"):
		return
	for tray: RegimentTray in trays_of(models):
		var reg: Regiment = tray.get_meta("regiment") if tray.has_meta("regiment") else null
		if reg != null and reg.game_unit != null:
			net.broadcast_regiment_pose(
				reg.game_unit.unit_id, tray.global_position, tray.rotation.y, tray.member_offsets()
			)


## The members' tray-local x/z as a pose sync carries them:
## [member_network_id, local_x, local_z, ...].
func member_offsets() -> Array:
	var out: Array = []
	for c in get_children():
		if c is Node3D and c.has_meta(MEMBER_META) and c.has_meta("network_id"):
			var p: Vector3 = (c as Node3D).position
			out.append_array([int(c.get_meta("network_id")), p.x, p.z])
	return out


## Puts each listed member at the tray-local x/z a pose sync carries (`member_offsets`), its
## local height kept. No re-form: the positions the rules core chose stand even where they are
## not the rank layout.
func place_members(offsets: Array) -> void:
	var by_id := {}
	for c in get_children():
		if c is Node3D and c.has_meta(MEMBER_META) and c.has_meta("network_id"):
			by_id[int(c.get_meta("network_id"))] = c
	for i in range(0, offsets.size() - 2, 3):
		var node: Node3D = by_id.get(int(offsets[i]))
		if node != null:
			node.position = Vector3(float(offsets[i + 1]), node.position.y, float(offsets[i + 2]))


## Adopt already-positioned model nodes WITHOUT re-laying them out — each keeps its
## current world transform, the tray just becomes their rigid parent. Used on load to
## reproduce the exact saved block (including any casualty gaps); the tray transform
## should already be set to the saved value before calling. The host's living model
## count excludes joined Heroes when sizing the facing arcs.
func adopt_existing(models: Array, props: Dictionary = {}, host_alive: int = -1) -> void:
	for m in models:
		var n := m as Node3D
		if n == null or not is_instance_valid(n):
			continue
		var gx := n.global_transform
		if n.get_parent() != self:
			if n.get_parent():
				n.get_parent().remove_child(n)
			add_child(n)
			n.set_meta(MEMBER_META, self)
		n.global_transform = gx
	_start_models = start_models if start_models > 0 else models.size()
	_rebuild_facing_visualizer(host_alive if host_alive >= 0 else _start_models, _base_size(props))


## Collect a unit's live model nodes and per-model base footprints (metres) from its
## unit_properties. Shared by initial forming and re-ranking. Returns
## {nodes: Array, footprints: Array}.
static func collect_members(game_unit) -> Dictionary:
	var base := _base_size(game_unit.unit_properties)
	var nodes: Array = []
	var footprints: Array = []
	for m in game_unit.get_alive_models():
		if m.node and is_instance_valid(m.node):
			nodes.append(m.node)
			footprints.append(base)
	return {"nodes": nodes, "footprints": footprints}

# === Private ===

static func _base_size(props: Dictionary) -> Vector2:
	var width := float(props.get("base_width_mm", 25))
	var depth := float(props.get("base_depth_mm", 25))
	return Vector2(width, depth) * 0.001


func _layout(models: Array, footprints: Array) -> void:
	var start := maxi(start_models, models.size())
	var offsets := RegimentFormation.local_offsets(footprints, frontage, start)
	for i in range(models.size()):
		var m := models[i] as Node3D
		if m == null or not is_instance_valid(m):
			continue
		if m.get_parent() != self:
			if m.get_parent():
				m.get_parent().remove_child(m)
			add_child(m)
			m.set_meta(MEMBER_META, self)
		# Local slot relative to the tray → world transform follows the tray rigidly.
		m.position = offsets[i] if i < offsets.size() else Vector3.ZERO
		m.rotation = Vector3.ZERO

	# Match the uniform cells used by RegimentFormation.local_offsets.
	var cell := Vector2.ZERO
	for fp: Vector2 in footprints:
		cell = cell.max(fp)
	_rebuild_facing_visualizer(models.size(), cell)


## As in regiment::block, casualties reduce the rank count but keep the starting files.
func _rebuild_facing_visualizer(alive: int, cell: Vector2) -> void:
	var files := mini(frontage, maxi(_start_models, alive))
	var ranks := RegimentFormation.rank_count(alive, frontage)
	_half_extents = Vector2(files, ranks) * cell * 0.5
	if _facing_viz == null:
		_facing_viz = RegimentFacingVisualizer.new()
		add_child(_facing_viz)
	_facing_viz.rebuild(_half_extents)
