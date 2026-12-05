extends RefCounted
## The mesh steps of the venue kit's packer (tools/boardgen/venue_kit_pack.gd, openspec/changes/small-tables-in-venues task 3.1): the
## importer meshes of a script-run glTF load as plain meshes, dense scans cut to a triangle budget through the engine's LODs, the repo's
## GLB norm baked into the vertices, the textures cut to a pixel budget. Static, no state; tested in test/boardgen_venue_kit_mesh_test.gd.

const MAPS := ["albedo_texture", "normal_texture", "roughness_texture", "metallic_texture", "ao_texture", "emission_texture", "orm_texture"]


## A script-run generate_scene gives ImporterMeshInstance3D nodes: each one becomes a MeshInstance3D of its mesh (the exporter writes those).
## Scans are dense: a surface above its share of `max_tris` ships as the engine's nearest coarser LOD, its unused vertices dropped.
static func to_meshes(root: Node, max_tris: int) -> void:
	var nodes := root.find_children("*", "ImporterMeshInstance3D", true, false)
	var total := 0
	for node: Node in nodes:
		var im := (node as ImporterMeshInstance3D).mesh
		for s in im.get_surface_count():
			total += im.get_surface_arrays(s)[Mesh.ARRAY_INDEX].size() / 3
	for node: Node in nodes:
		var imp := node as ImporterMeshInstance3D
		var mesh := MeshInstance3D.new()
		mesh.name = imp.name
		mesh.mesh = decimated(imp.mesh, float(max_tris) / maxi(total, 1)) if total > max_tris else imp.mesh.get_mesh()
		mesh.transform = imp.transform
		imp.get_parent().add_child(mesh)
		imp.get_parent().remove_child(imp)
		imp.free()


## The repo's GLB norm, baked into the vertices (a kit loader reads the mesh, not the node): each mesh in root space, the origin at
## the footprint's centre on the ground (some scans sit metres off their origin).
static func to_norm(root: Node3D) -> void:
	var meshes := root.find_children("*", "MeshInstance3D", true, false)
	var box := AABB()
	for i in meshes.size():
		var mi := meshes[i] as MeshInstance3D
		var b := root.global_transform.affine_inverse() * mi.global_transform * mi.get_aabb()
		box = b if i == 0 else box.merge(b)
	var shift := Transform3D(Basis(), -Vector3(box.get_center().x, box.position.y, box.get_center().z))
	for node: Node in meshes:
		var mi := node as MeshInstance3D
		var xf := shift * root.global_transform.affine_inverse() * mi.global_transform
		var out := ArrayMesh.new()
		for surface in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(surface)
			var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for k in v.size():
				v[k] = xf * v[k]
			arrays[Mesh.ARRAY_VERTEX] = v
			if arrays[Mesh.ARRAY_NORMAL] != null:
				var n: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
				for k in n.size():
					n[k] = (xf.basis * n[k]).normalized()
				arrays[Mesh.ARRAY_NORMAL] = n
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			out.surface_set_material(surface, mi.mesh.surface_get_material(surface))
		mi.mesh = out
		mi.global_transform = root.global_transform


static func decimated(im: ImporterMesh, share: float) -> ArrayMesh:
	im.generate_lods(25.0, 60.0, [])
	var out := ArrayMesh.new()
	for s in im.get_surface_count():
		var arrays := im.get_surface_arrays(s)
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var want := int(indices.size() * share)
		for lod in im.get_surface_lod_count(s):
			var lod_indices := im.get_surface_lod_indices(s, lod)
			if lod_indices.size() < want:
				break
			indices = lod_indices
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, compact(arrays, indices))
		out.surface_set_material(s, im.get_surface_material(s))
	return out


## `arrays` with only the vertices `indices` uses, renumbered.
static func compact(arrays: Array, indices: PackedInt32Array) -> Array:
	var remap := {}
	var order := PackedInt32Array()
	var new_indices := PackedInt32Array()
	for i in indices:
		if not remap.has(i):
			remap[i] = order.size()
			order.append(i)
		new_indices.append(remap[i])
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	for a in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR]:
		if arrays[a] == null:
			continue
		var src: Variant = arrays[a]
		var dst: Variant = src.duplicate()
		dst.resize(order.size())
		for k in order.size():
			dst[k] = src[order[k]]
		out[a] = dst
	if arrays[Mesh.ARRAY_TANGENT] != null:
		var t: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
		var nt := PackedFloat32Array()
		for k in order:
			nt.append_array(t.slice(k * 4, k * 4 + 4))
		out[Mesh.ARRAY_TANGENT] = nt
	out[Mesh.ARRAY_INDEX] = new_indices
	return out


## Every texture of every surface material under `node` cut to at most `max_px` on its long edge.
static func shrink(node: Node, max_px: int) -> void:
	for mesh: Node in node.find_children("*", "MeshInstance3D", true, false) + ([node] if node is MeshInstance3D else []):
		var m := (mesh as MeshInstance3D).mesh
		for s in m.get_surface_count():
			var mat := m.surface_get_material(s) as BaseMaterial3D
			for map: String in MAPS if mat != null else []:
				var tex := mat.get(map) as Texture2D
				if tex == null or maxi(tex.get_width(), tex.get_height()) <= max_px:
					continue
				var image := tex.get_image()
				if image.is_compressed():
					image.decompress()
				var k := float(max_px) / maxi(image.get_width(), image.get_height())
				image.resize(int(image.get_width() * k), int(image.get_height() * k), Image.INTERPOLATE_LANCZOS)
				mat.set(map, ImageTexture.create_from_image(image))
