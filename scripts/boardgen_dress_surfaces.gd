class_name DressSurfaces
extends Mesh
## A module's surfaces held in memory (docs/adr/0003-generated-board-dressing.md): the arrays the
## module was built from and each surface's name (= its shared material). SurfaceTool.append_from
## reads a mesh's arrays on every call, and an ArrayMesh keeps them on the GPU: every read is a
## readback that waits for the GPU, which froze the table for minutes when the merge read every
## placement of a ruined town from its ArrayMesh. The merge appends from this copy instead.

var names := PackedStringArray()  # per surface: its name
var _arrays: Array[Array] = []  # per surface: the Mesh.ARRAY_MAX arrays, triangles
var _array_mesh: ArrayMesh = null


## Adds one surface: its arrays (Mesh.ARRAY_MAX entries, triangles) and its name.
func add(arrays: Array, surface_name: String) -> void:
	_arrays.append(arrays)
	names.append(surface_name)


## The ArrayMesh of these surfaces, each named; built once, then shared.
func to_array_mesh() -> ArrayMesh:
	if _array_mesh == null:
		_array_mesh = ArrayMesh.new()
		for s in _arrays.size():
			_array_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays[s])
			_array_mesh.surface_set_name(s, names[s])
	return _array_mesh


func _get_surface_count() -> int:
	return _arrays.size()


func _surface_get_arrays(index: int) -> Array:
	return _arrays[index]


func _surface_get_primitive_type(_index: int) -> int:
	return Mesh.PRIMITIVE_TRIANGLES


func _surface_get_array_len(index: int) -> int:
	return (_arrays[index][Mesh.ARRAY_VERTEX] as PackedVector3Array).size()


func _surface_get_array_index_len(index: int) -> int:
	var indices: Variant = _arrays[index][Mesh.ARRAY_INDEX]
	return (indices as PackedInt32Array).size() if indices != null else 0


func _get_blend_shape_count() -> int:
	return 0


func _get_aabb() -> AABB:
	return AABB()
