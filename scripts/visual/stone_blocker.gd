extends RefCounted
## One mesh per overlay, shared by every fantasy grid blocker of the current biome.
## Model all relief in inches inside the 6 × 3 × 2.5 inch box, then emit vertices in metres.
## The table supplies the collider and the playable surface independently of these materials.

enum { WALL, STONE, ROOF, ACCENT }

const INCHES_TO_METERS := 0.0254
const BUNDLED_WALL := "res://assets/terrain/props/ruins_wall.webp"
const REFERENCE := "res://assets/terrain/reference/"
const CUT_STONE := REFERENCE + "urban/battered-concrete.webp"
# Stone tint, accent tint, roof texture and roof tint for each ruin panel prefix.
const STYLE := {
	"": ["dad4b8", "a6ac70", CUT_STONE, "d3d0b4"],
	"desert_": ["ffcd91", "3da8a2", REFERENCE + "desert/cracked-earth.webp", "ffda9d"],
	"tundra_": ["9ab6cf", "d4f0ff", REFERENCE + "tundra/wind-snow.webp", "f0f8ff"],
	"volcanic_": ["716b75", "ffc273", REFERENCE + "volcanic/fine-ash.webp", "aaa1a0"],
	"jungle_": ["b6ada3", "639d8e", REFERENCE + "jungle/velvet-moss.webp", "c1dd8d"],
	"urban_": ["cbc6bb", "99907c", CUT_STONE, "ebe4d9"],
}
var _mesh: ArrayMesh
var _tools: Array[SurfaceTool] = []
var _theme: String
var _rng := RandomNumberGenerator.new()


func mesh_for(prefix: String, library: RuinsLibrary) -> ArrayMesh:
	if _mesh != null and prefix == _theme:
		return _mesh
	_theme = prefix
	var style: Array = STYLE.get(prefix, STYLE[""])
	_start(BUNDLED_WALL, Color(style[0]))
	_start(CUT_STONE, Color(style[0]))
	_start(style[2], Color(style[3]))
	_start(CUT_STONE, Color(style[1]))
	_rng.seed = 318
	# Blind arches and piers sit proud of a continuous solid wall.
	_block(0, 0, 5.68, 2.68, 0.12, 2.34, WALL, 0.0, 0.94)
	_foot()
	_piers()
	_crown()
	_mesh = ArrayMesh.new()
	for tool in _tools:
		tool.generate_tangents()
		tool.index()
		tool.commit(_mesh)
	_tools.clear()
	refresh_wall(library)
	return _mesh


## The wall also works offline. A finished ruin download updates all copies in place.
func refresh_wall(library: RuinsLibrary) -> void:
	if _mesh == null or library == null:
		return
	var wall := library.get_texture(_theme + "solid_a")
	if wall == null:
		return
	var material := _mesh.surface_get_material(WALL) as StandardMaterial3D
	material.albedo_texture = wall
	material.albedo_color = Color("e1dbd6") if _theme == "jungle_" else Color.WHITE
	var normal := library.get_texture(_theme + "normal")
	if normal:
		material.normal_enabled = true
		material.normal_texture = normal
		material.normal_scale = 1.15


func _start(texture_path: String, tint: Color) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(texture_path)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	mat.albedo_color = tint
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.91
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	tool.set_material(mat)
	_tools.append(tool)


# Clockwise faces use local planar UVs. Hide the long wall joint behind the piers.
func _face(surface: int, points: PackedVector3Array, value: float) -> void:
	var tool: SurfaceTool = _tools[surface]
	var n := (points[2] - points[0]).cross(points[1] - points[0]).normalized()
	var along := Vector3.UP.cross(n).normalized()
	var flat := absf(n.y) > 0.72
	var color := Color(value, value, value)
	for i in [0, 1, 2, 0, 2, 3] if points.size() == 4 else [0, 1, 2]:
		var p := points[i]
		var uv := Vector2(p.x, p.z) if flat else Vector2(along.dot(p), 2.25 - p.y)
		if surface == WALL:
			uv = uv / Vector2(3.0, 3.2 if _theme == "desert_" else 2.1)
			if absf(n.x) > 0.9:
				uv.x += 0.5
		else:
			uv /= 3.3 if surface == ROOF else 2.1
		tool.set_color(color)
		tool.set_normal(n)
		tool.set_uv(uv)
		tool.add_vertex(p * INCHES_TO_METERS)


# Cut corners and bevels catch the light even from near overhead.
func _block(
	x: float,
	z: float,
	w: float,
	d: float,
	base: float,
	top: float,
	surface: int,
	bevel := 0.025,
	tone := 1.0,
	taper := 0.0
) -> void:
	var b := minf(bevel, (top - base) * 0.32)
	var cut := minf(minf(w, d) * 0.20, b * 1.65)
	var last := PackedVector3Array()
	var levels := [[base, 0.0], [top, taper]]
	if b > 0.0:
		levels = [[base, b], [base + b, 0.0], [top - b, taper], [top, b + taper]]
	for level in levels:
		var hx: float = w * 0.5 - level[1]
		var hz: float = d * 0.5 - level[1]
		var ring := PackedVector3Array()
		for q in [
			Vector2(-hx + cut, -hz),
			Vector2(hx - cut, -hz),
			Vector2(hx, -hz + cut),
			Vector2(hx, hz - cut),
			Vector2(hx - cut, hz),
			Vector2(-hx + cut, hz),
			Vector2(-hx, hz - cut),
			Vector2(-hx, -hz + cut)
		]:
			if (
				not ring.is_empty()
				and ring[-1].is_equal_approx(Vector3(x + q.x, level[0], z + q.y))
			):
				continue
			ring.append(Vector3(x + q.x, level[0], z + q.y))
		if ring[-1].is_equal_approx(ring[0]):
			ring.resize(ring.size() - 1)
		for i in ring.size():
			var j := (i + 1) % ring.size()
			if last.is_empty():
				_face(surface, [Vector3(x, base, z), ring[j], ring[i]], tone * 0.62)
			else:
				_face(surface, [last[i], last[j], ring[j], ring[i]], tone)
			if level[0] == top:
				_face(surface, [Vector3(x, top, z), ring[i], ring[j]], tone)
		last = ring


func _foot() -> void:
	_block(0, 0, 6, 3, 0, 0.19, STONE, 0.024, 0.61)
	_block(0, 0, 5.84, 2.84, 0.15, 0.30, STONE, 0.012, 0.65)
	for s in [-1, 1]:
		for i in 6:
			_block(
				i - 2.5,
				s * 1.30,
				0.992,
				0.39,
				0.17,
				0.36,
				STONE,
				0.025,
				_rng.randf_range(0.74, 0.96)
			)
		for i in 3:
			_block(s * 2.85, i * 0.73 - 0.73, 0.29, 0.72, 0.17, 0.36, STONE, 0.022, 0.85)
	_block(0, 0, 5.87, 2.87, 0.34, 0.39, ACCENT, 0.012, 0.86)


func _piers() -> void:
	for s in [-1, 1]:
		for x in [-2.745, 0, 2.745]:
			_pier(x, s * 1.245)
		if _theme == "":
			for x in [-1.375, 1.375]:
				_arch(Vector3(x, 1.00, s * 1.329), 0.0 if s == 1 else PI)
			_arch(Vector3(s * 2.829, 1.00, 0), s * PI / 2)
		if _theme == "desert_":
			for x in [-1.375, 1.375]:
				_sun(Vector3(x, 1.48, s * 1.325), 0.0 if s == 1 else PI)
			_sun(Vector3(s * 2.825, 1.48, 0), s * PI / 2)


func _pier(x: float, z: float) -> void:
	_block(x, z, 0.51, 0.51, 0.32, 0.58, STONE, 0.025, 1.10)
	if _theme in ["desert_", "volcanic_"]:
		_block(x, z, 0.48, 0.48, 0.55, 1.95, STONE, 0.025, 1.03, 0.058)
		_block(x, z, 0.43, 0.43, 1.87, 1.94, ACCENT, 0.014)
	else:
		var count := 4 if _theme == "jungle_" else 5
		for i in count:
			var width := 0.485 if i % 2 == 0 else 0.435
			var h := 1.36 / count
			_block(
				x,
				z,
				width,
				width,
				0.56 + i * h,
				0.56 + (i + 1) * h,
				STONE,
				0.022,
				_rng.randf_range(0.87, 1.12)
			)
	_block(x, z, 0.51, 0.51, 1.93, 2.185, STONE, 0.034, 1.14)


func _crown() -> void:
	_block(0, 0, 5.83, 2.83, 2.105, 2.34, STONE, 0.012, 0.59)
	_block(0, 0, 5.90, 2.90, 2.14, 2.21, ACCENT, 0.014, 1.03)
	var snowy := _theme == "tundra_"
	var sx := 0.984 if snowy else 1.0
	var sz := 0.968 if snowy else 1.0
	for s in [-1, 1]:
		for i in 8:
			_block(
				(-2.625 + i * 0.75) * sx,
				s * 1.31 * sz,
				0.747 * sx,
				0.38 * sz,
				2.21,
				2.41 if snowy else 2.50,
				STONE,
				0.022,
				_rng.randf_range(0.94, 1.16)
			)
		for i in 3:
			_block(
				s * 2.81 * sx,
				(i - 1) * 0.744 * sz,
				0.38 * sx,
				0.74 * sz,
				2.21,
				2.41 if snowy else 2.50,
				STONE,
				0.022,
				1.08
			)
	_block(0, 0, 5.85, 2.85, 2.32, 2.445, STONE, 0.01, 0.53)
	if snowy:
		_snow()
	else:
		_paving()


func _paving() -> void:
	# Staggered flagstones surrounded by the coping. Mortar sits beneath the seams.
	if _theme == "volcanic_":
		_block(0, 0, 5.23, 2.23, 2.39, 2.485, ROOF, 0.014)
		_block(0, 0, 4.76, 1.76, 2.42, 2.5, WALL, 0.012)
		return
	# In the jungle moss grows in the joints. Every slab stays visibly solid.
	var jungle := _theme == "jungle_"
	if jungle:
		_block(0, 0, 5.23, 2.23, 2.39, 2.488, ROOF, 0.008)
	var rows := 3 if jungle else 4
	var depth := 2.24 / rows
	for row in rows:
		var x := -2.62
		while x < 2.61:
			var width := _rng.randf_range(0.82, 1.30)
			if x + width > 2.11:
				width = 2.62 - x
			var z := (row + 0.5) * depth - 1.12
			if jungle:
				var seam := _rng.randf_range(0.022, 0.055)
				_block(
					x + width / 2,
					z,
					width - seam,
					depth - seam,
					2.4,
					2.5,
					STONE,
					0.029,
					_rng.randf_range(0.82, 1.05)
				)
			else:
				_block(
					x + width / 2,
					z,
					width - 0.007,
					0.552,
					2.4,
					2.5,
					ROOF,
					0.019,
					_rng.randf_range(0.83, 1.12)
				)
			x += width


func _snow() -> void:
	_block(0, 0, 6, 3, 2.387, 2.5, ROOF, 0.034)
	for s in [-1, 1]:
		_snow_edge(Vector3(0, 0, s * 1.45), 0.0 if s == 1 else PI, 2.94, 60)
		_snow_edge(Vector3(s * 2.95, 0, 0), s * PI / 2, 1.44, 30)
		for bay in [-1, 1]:
			for x in [0.64, 1.81]:
				_ice(Vector3(bay * x, 2.30, s * 1.45), 0.0)
		for z in [-0.59, 0.51]:
			_ice(Vector3(s * 2.95, 2.30, z), PI / 2)


# The drift spills over the coping, with the top kept level for bases.
func _snow_edge(center: Vector3, yaw: float, half: float, steps: int) -> void:
	var basis := Basis(Vector3.UP, yaw)
	var phase := _rng.randf_range(0, TAU)
	var last := PackedVector3Array()
	for i in steps + 1:
		var x := lerpf(-half, half, float(i) / steps)
		var lip := (
			2.325
			+ 0.041 * sin(x * 5 + phase)
			+ 0.016 * cos(x * 12 + phase)
			+ _rng.randf_range(-0.008, 0.008)
		)
		if i in [0, steps]:
			lip = 2.389
		var band := PackedVector3Array()
		for p in [
			Vector3(x, lip, -0.018),
			Vector3(x, lip + 0.009, 0.027),
			Vector3(x, lip + 0.039, 0.046),
			Vector3(x, 2.45, 0.043)
		]:
			band.append(center + basis * p)
		if i > 0:
			for j in 3:
				_face(ROOF, [last[j], last[j + 1], band[j + 1], band[j]], 1.0)
		last = band


func _ice(center: Vector3, yaw: float) -> void:
	for i in 4:
		var c := center + Vector3.RIGHT.rotated(Vector3.UP, yaw) * (i * 0.079)
		var tip := c - Vector3.UP * _rng.randf_range(0.26, 0.52)
		var r := _rng.randf_range(0.019, 0.038)
		for j in 5:
			var a := Vector3.RIGHT.rotated(Vector3.UP, j * TAU / 5) * r
			var b := Vector3.RIGHT.rotated(Vector3.UP, (j + 1) * TAU / 5) * r
			_face(ROOF, [tip, c + a, c + b], 1.0)


func _arch(c: Vector3, yaw: float) -> void:
	var basis := Basis(Vector3.UP, yaw)
	for i in 11:
		var a := PI * i / 11 + 0.006
		var b := PI * (i + 1) / 11 - 0.006
		var outer := 1.17 if i != 5 else 1.207
		var inner := 0.96 if i != 5 else 0.89
		var u := basis * Vector3(cos(a), sin(a), 0)
		var v := basis * Vector3(cos(b), sin(b), 0)
		_relief(
			[c + u * inner, c + v * inner, c + v * outer, c + u * outer],
			basis.z * (0.105 if i != 5 else 0.15),
			STONE
		)
	for side in [-1, 1]:
		for i in 3:
			var p: Vector3 = c + basis.x * (side * 1.065) - Vector3.UP * (0.11 + 0.22 * i)
			_block(p.x, p.z, 0.211, 0.211, p.y - 0.11, p.y + 0.11, STONE, 0.013, 1.02)


func _sun(c: Vector3, yaw: float) -> void:
	var basis := Basis(Vector3.UP, yaw)
	for i in 24:
		var u := basis * Vector3(cos(TAU * i / 24), sin(TAU * i / 24), 0)
		var v := basis * Vector3(cos(TAU * (i + 1) / 24), sin(TAU * (i + 1) / 24), 0)
		_relief(
			[c + u * 0.205, c + v * 0.205, c + v * 0.26, c + u * 0.26],
			basis.z * 0.049,
			ACCENT,
			false
		)
		_face(
			STONE,
			[c + basis.z * 0.12, c + v * 0.207 + basis.z * 0.044, c + u * 0.207 + basis.z * 0.044],
			1.4
		)
		if i % 2 == 0:
			_relief(
				[c + u * 0.279, c + v * 0.279, c + v * 0.364, c + u * 0.364], basis.z * 0.047, STONE
			)


func _relief(q: PackedVector3Array, outward: Vector3, surface: int, variation := true) -> void:
	var tint := _rng.randf_range(0.94, 1.25) if variation else 1.0
	_face(surface, [q[0] + outward, q[1] + outward, q[2] + outward, q[3] + outward], tint)
	for i in 4:
		var j := (i + 1) % 4
		_face(surface, [q[i], q[j], q[j] + outward, q[i] + outward], 0.84 * tint)
