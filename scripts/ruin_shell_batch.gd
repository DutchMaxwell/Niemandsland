class_name RuinShellBatch
extends RefCounted
## The flat faces of one ruin shell wall or corner post, built as ONE mesh per material instead of one
## MeshInstance3D per face: a wall with window reveals has up to 36 faces and cost 36 draw calls (72 under a
## material overlay), batched it costs one per material (at most two: its panel and the solid cap stone).
##
## Same look: each face keeps its exact geometry (the QuadMesh it used to be, moved by its own transform), and a
## panel material's UV transform (uv1_scale / uv1_offset) is baked into the face's UV, so the faces can share the
## panel's untransformed base material and the same texels land on the same pixels. UV2 keeps each face's own
## 0..1 UV for the overlays that shade per face (the urban weather band along the wall foot).

## Meta on a panel material: its untransformed base material (uv1_scale 1, uv1_offset 0). A material without it
## is used as it is and its UV is not transformed (the triplanar fallback ignores UV).
const BASE_META := &"ruin_shell_base"
## Meta on a batched mesh: its UV2 holds each face's own 0..1 UV (UV holds the baked panel UV).
const FACE_UV2_META := &"ruin_shell_face_uv2"

## A face's corners, UV and triangles as a QuadMesh of 1 by 1 lays them, facing +Z. Written out and not asked from a QuadMesh:
## a mesh answers from the graphics card, three waits for every face. A ruin board has hundreds of faces, and beside another
## program that keeps the card busy these waits added up to a frozen game of more than ten seconds.
const CORNERS: Array[Vector2] = [Vector2(0.5, -0.5), Vector2(-0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)]
const CORNER_UVS: Array[Vector2] = [Vector2(1, 1), Vector2(0, 1), Vector2(1, 0), Vector2(0, 0)]
const TRIANGLES: Array[int] = [0, 1, 2, 1, 3, 2]

## base material -> {"vertex", "normal", "tangent", "uv", "uv2", "index"} arrays of the batched faces.
var _groups := {}


## One face: a quad of `size` (metres) centred at `pos` (metres, the wall's local space), turned by the Euler
## angles `rot` (radians, Node3D order), drawn with `mat`.
func add_quad(size: Vector2, pos: Vector3, rot: Vector3, mat: Material) -> void:
	if mat == null:
		push_error("RuinShellBatch.add_quad: a face without a material")
		return
	var base: Material = mat.get_meta(BASE_META, mat)
	var uv_scale := Vector2.ONE
	var uv_offset := Vector2.ZERO
	if base != mat and mat is BaseMaterial3D:
		uv_scale = Vector2(mat.uv1_scale.x, mat.uv1_scale.y)
		uv_offset = Vector2(mat.uv1_offset.x, mat.uv1_offset.y)
	if not _groups.has(base):
		_groups[base] = {"vertex": PackedVector3Array(), "normal": PackedVector3Array(), "tangent": PackedFloat32Array(),
			"uv": PackedVector2Array(), "uv2": PackedVector2Array(), "index": PackedInt32Array()}
	var group: Dictionary = _groups[base]
	var xf := Transform3D(Basis.from_euler(rot), pos)
	var first: int = group.vertex.size()
	var along := xf.basis.x
	for i in CORNERS.size():
		group.vertex.append(xf * Vector3(CORNERS[i].x * size.x, CORNERS[i].y * size.y, 0.0))
		group.normal.append(xf.basis.z.normalized())
		group.tangent.append_array([along.x, along.y, along.z, 1.0])
		group.uv.append(CORNER_UVS[i] * uv_scale + uv_offset)
		group.uv2.append(CORNER_UVS[i])
	for index in TRIANGLES:
		group.index.append(first + index)


## Number of faces' materials collected so far (= MeshInstance3D children `build` adds).
func group_count() -> int:
	return _groups.size()


## Add one shadow-casting MeshInstance3D per material to `parent`, the material as its material_override (the
## biome dressings read and replace it there).
func build(parent: Node3D) -> void:
	for base: Material in _groups:
		var group: Dictionary = _groups[base]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = group.vertex
		arrays[Mesh.ARRAY_NORMAL] = group.normal
		arrays[Mesh.ARRAY_TANGENT] = group.tangent
		arrays[Mesh.ARRAY_TEX_UV] = group.uv
		arrays[Mesh.ARRAY_TEX_UV2] = group.uv2
		arrays[Mesh.ARRAY_INDEX] = group.index
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.set_meta(FACE_UV2_META, true)
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.mesh = mesh
		mesh_instance.material_override = base
		mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		parent.add_child(mesh_instance)
	_groups.clear()
