class_name BoardgenVenueShapes
extends RefCounted
## Curved venue parts as real meshes (the hero pieces: the inn's stone fireplace, the vault's tracery), where stacked boxes read stepped.
## Every shape is a planar outline extruded along z (the wall's normal): its front face and its side walls, no back face (it stands
## against a wall). The builders append to one SurfaceTool, so a part of many pieces stays one mesh (one draw call).

const SMOOTH := 0.5236   # a side wall turns smoothly where its outline bends less than 30 degrees (an arc), sharply elsewhere


## A solid of the simple polygon `outline` (either winding) between z_back and z_front.
static func add_prism(st: SurfaceTool, outline: PackedVector2Array, z_back: float, z_front: float) -> void:
	var tris := Geometry2D.triangulate_polygon(outline)
	for i in range(0, tris.size(), 3):
		_tri(st, Vector3.BACK, [_at(outline[tris[i]], z_front), _at(outline[tris[i + 1]], z_front), _at(outline[tris[i + 2]], z_front)])
	var turn := 1.0 if _area(outline) > 0.0 else -1.0   # counter-clockwise: the outward normal is the edge turned clockwise
	var normals := PackedVector2Array()
	for k in outline.size():
		var d := outline[(k + 1) % outline.size()] - outline[k]
		normals.append(Vector2(d.y, -d.x).normalized() * turn)
	_walls(st, outline, normals, true, z_back, z_front)


## A band between the curves `inner` and `outer` (as many points each, point k across from point k), between z_back and z_front:
## its front face, both side walls (facing away from each other) and, when open, its two end faces.
static func add_ring(st: SurfaceTool, inner: PackedVector2Array, outer: PackedVector2Array, z_back: float, z_front: float, closed: bool) -> void:
	var n := inner.size()
	for k in (n if closed else n - 1):
		var j := (k + 1) % n
		_tri(st, Vector3.BACK, [_at(inner[k], z_front), _at(inner[j], z_front), _at(outer[j], z_front)])
		_tri(st, Vector3.BACK, [_at(inner[k], z_front), _at(outer[j], z_front), _at(outer[k], z_front)])
	for side: Array in [[inner, outer], [outer, inner]]:
		var path: PackedVector2Array = side[0]
		var other: PackedVector2Array = side[1]
		var normals := PackedVector2Array()
		for k in n:
			var d := path[(k + 1) % n] - path[k]
			var nrm := Vector2(d.y, -d.x).normalized()
			normals.append(nrm if nrm.dot(path[k] - other[k]) >= 0.0 else -nrm)
		_walls(st, path, normals, closed, z_back, z_front)
	if not closed:
		for e: Array in [[0, 1], [n - 1, n - 2]]:
			var out := Vector3((inner[e[0]] - inner[e[1]]).x, (inner[e[0]] - inner[e[1]]).y, 0.0).normalized()
			_tri(st, out, [_at(inner[e[0]], z_back), _at(inner[e[0]], z_front), _at(outer[e[0]], z_front)])
			_tri(st, out, [_at(inner[e[0]], z_back), _at(outer[e[0]], z_front), _at(outer[e[0]], z_back)])


## `path` moved sideways by `offset` (its left, seen from +z, for a path running left to right), mitred at its bends.
static func offset_path(path: PackedVector2Array, offset: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := path.size()
	for k in n:
		var t := (path[mini(k + 1, n - 1)] - path[maxi(k - 1, 0)]).normalized()
		var e := (path[k + 1] - path[k] if k < n - 1 else path[k] - path[k - 1]).normalized()
		var left := Vector2(-t.y, t.x)
		out.append(path[k] + left * offset / maxf(left.dot(Vector2(-e.y, e.x)), 0.35))
	return out


## The outline of a cusped foil round `c` (the vault screen's cut: `lobes` round lobes of radius r * lobe, their centres r * (1 - lobe)
## out, the first lobe straight up), grown by `grow`; `count` points counter-clockwise, closed.
static func foil(c: Vector2, r: float, lobes: int, lobe: float, grow: float, count: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	var at := r * (1.0 - lobe)
	for k in count:
		var t := TAU * k / count
		var far := 0.0
		for l in lobes:
			var d := wrapf(t - PI * 0.5 - TAU * l / lobes, -PI, PI)
			var s := at * sin(d)
			if absf(d) < PI * 0.5 and s * s <= r * lobe * r * lobe:
				far = maxf(far, at * cos(d) + sqrt(r * lobe * r * lobe - s * s))
		out.append(c + Vector2(cos(t), sin(t)) * (far + grow))
	return out


## A circle round `c`, `count` points counter-clockwise.
static func circle(c: Vector2, r: float, count: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in count:
		out.append(c + Vector2(cos(TAU * k / count), sin(TAU * k / count)) * r)
	return out


## The SurfaceTool's mesh as an unshaded, shadowless part `part_name` of `parent` in `mat`.
static func part(parent: Node3D, part_name: String, st: SurfaceTool, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = part_name
	st.index()   # shared vertices: the bake's lightmap unwrap finds whole surfaces, not one island per triangle
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


static func begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


static func _walls(st: SurfaceTool, path: PackedVector2Array, normals: PackedVector2Array, closed: bool, z_back: float, z_front: float) -> void:
	var n := path.size()
	for k in (n if closed else n - 1):
		var j := (k + 1) % n
		var face := Vector3(normals[k].x, normals[k].y, 0.0)
		var at_k := _vertex_normal(normals, k, closed)
		var at_j := _vertex_normal(normals, j, closed)
		var nk := Vector3(at_k.x, at_k.y, 0.0) if at_k.angle_to(normals[k]) < SMOOTH else face
		var nj := Vector3(at_j.x, at_j.y, 0.0) if at_j.angle_to(normals[k]) < SMOOTH else face
		_tri(st, face, [_at(path[k], z_back), _at(path[k], z_front), _at(path[j], z_front)], [nk, nk, nj])
		_tri(st, face, [_at(path[k], z_back), _at(path[j], z_front), _at(path[j], z_back)], [nk, nj, nj])


## The normal at point k: the mean of its two edges' normals (one edge at an open path's end).
static func _vertex_normal(normals: PackedVector2Array, k: int, closed: bool) -> Vector2:
	var n := normals.size()
	var prev := normals[(k - 1 + n) % n] if closed or k > 0 else normals[k]
	var own := normals[k] if closed or k < n - 1 else prev
	return (prev + own).normalized()


## One triangle facing `face` (Godot's front faces wind clockwise seen from the front), with its vertex normals (`face` by default)
## and a planar first UV: the bake (tools/boardgen/venue_bake.py) adds the lightmap as the second UV, and only beside a first one.
static func _tri(st: SurfaceTool, face: Vector3, v: Array, normals: Array = []) -> void:
	var order := [0, 1, 2] if (v[1] - v[0]).cross(v[2] - v[0]).dot(face) < 0.0 else [0, 2, 1]
	for i: int in order:
		st.set_normal(normals[i] if not normals.is_empty() else face)
		st.set_uv(Vector2(v[i].x + v[i].z, v[i].y))
		st.add_vertex(v[i])


static func _at(p: Vector2, z: float) -> Vector3:
	return Vector3(p.x, p.y, z)


static func _area(outline: PackedVector2Array) -> float:
	var a := 0.0
	for k in outline.size():
		a += outline[k].cross(outline[(k + 1) % outline.size()])
	return a * 0.5
