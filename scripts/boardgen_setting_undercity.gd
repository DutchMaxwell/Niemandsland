class_name BoardgenSettingUndercity
extends RefCounted
## The undercity hall round a Tiefwerk board's table (BoardgenSetting, openspec/specs/boardgen/table-surroundings/spec.md step 4): the board's own kit
## at diorama scale (KIT_SCALE: a tank about knee-high to the table, as the battle world's trees) on two rings - tank farms, pump stacks, cranes
## and pipe runs - closed far out by a hall wall of concrete piers and plate bays beyond the camera's reach. Pure plan + one builder: one
## MultiMesh per module (BoardgenKit.add_multimesh), no shadows, no collider. A module not cached draws as a plain box of its size.

const KIT_SCALE := 8.0   # kit inches -> setting: a 3 in tank stands 0.61 m
const IN := 0.0254
const WALL_R_M := 27.0   # beyond the farthest camera (zoom 25 m), inside the floor's dark fade
const PIERS := 28
const PIER_M := Vector3(1.4, 9.0, 1.4)
const BAY_M := Vector2(7.0, 0.4)   # a plate bay between two piers: height, depth
## Fallback box per module, kit inches (x, y, z) and the box centre's height.
const BOX_IN := {"tank_shell": [Vector3(2.56, 3.0, 2.56), 1.5], "tank_catwalk": [Vector3(2.94, 0.96, 2.94), 2.57], "tank_lid_a": [Vector3(2.46, 0.6, 2.46), 3.3],
	"pump_unit": [Vector3(1.5, 0.85, 0.72), 0.43], "exhaust_stack": [Vector3(0.52, 2.24, 0.52), 1.12], "pipe": [Vector3(3.0, 0.36, 0.36), 0.0],
	"crane_pedestal": [Vector3(2.8, 3.0, 2.8), 1.5], "crane_mast": [Vector3(1.96, 3.0, 1.96), 1.5], "crane_cab": [Vector3(1.5, 1.45, 1.5), 0.73],
	"crane_jib": [Vector3(2.52, 0.64, 0.48), 0.3], "crane_counterweight": [Vector3(1.04, 1.2, 0.86), 0.6]}
const RING1 := ["tanks", "pump", "tanks", "crane", "pipes", "tanks", "pump", "tanks", "crane", "pipes", "tanks", "pump"]


## module -> [{xf, colour}] of the hall for a board of `board_seed`, origin at the table centre, y = 0 on the floor. Pure and seeded.
static func plan(board_seed: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7311 + board_seed
	var out := {}
	for i in RING1.size():   # ring 1: one cluster per sector, 3.0 - 4.8 m out
		_cluster(out, RING1[i], float(i) / RING1.size() * TAU + 0.2 + rng.randf_range(-0.15, 0.15), rng.randf_range(3.0, 4.8), rng)
	for i in 20:   # ring 2: denser beyond, 7 - 14 m
		_cluster(out, ["tanks", "pump", "tanks", "pipes"][i % 4] if i % 5 != 2 else "crane", float(i) / 20.0 * TAU + rng.randf_range(-0.12, 0.12), rng.randf_range(7.0, 14.0), rng)
	for i in PIERS:   # the hall wall: a pier and a bay to the next one
		var a := float(i) / PIERS * TAU
		_add(out, "pier", Transform3D(Basis(Vector3.UP, -a) * Basis.from_scale(PIER_M), Vector3(cos(a), 0.0, sin(a)) * WALL_R_M), Color(0.07, 0.07, 0.075))
		var b := a + PI / PIERS
		var width := 2.0 * WALL_R_M * sin(PI / PIERS) - PIER_M.x
		_add(out, "bay", Transform3D(Basis(Vector3.UP, -b + PI * 0.5) * Basis.from_scale(Vector3(width, BAY_M.x, BAY_M.y)), Vector3(cos(b), 0.0, sin(b)) * WALL_R_M),
			Color(0.09, 0.06, 0.045) if i % 3 == 0 else Color(0.06, 0.058, 0.055))
	return out


static func _cluster(out: Dictionary, kind: String, angle: float, radius: float, rng: RandomNumberGenerator) -> void:
	var at := Vector3(cos(angle), 0.0, sin(angle)) * radius
	var basis := Basis(Vector3.UP, rng.randf() * TAU)
	var k := KIT_SCALE * IN
	var tone := Color.WHITE.darkened(rng.randf_range(0.35, 0.6))   # the hall stays below the board
	match kind:
		"tanks":
			for t in rng.randi_range(1, 3):
				var p := at + basis.x * (float(t) - 1.0) * 2.8 * k
				for m in ["tank_shell", "tank_catwalk", "tank_lid_a"]:
					_add(out, m, Transform3D(basis.scaled(Vector3.ONE * KIT_SCALE), p), tone)
		"pump":
			_add(out, "pump_unit", Transform3D(basis.scaled(Vector3.ONE * KIT_SCALE), at), tone)
			_add(out, "exhaust_stack", Transform3D(basis.scaled(Vector3.ONE * KIT_SCALE * 1.6), at + basis.x * 1.3 * k), tone)
		"pipes":
			for s in 4:
				_add(out, "pipe", Transform3D(basis.scaled(Vector3.ONE * KIT_SCALE), at + basis.x * (float(s) - 1.5) * 3.0 * k + Vector3.UP * 0.18 * k), tone)
		"crane":
			_add(out, "crane_pedestal", Transform3D(basis.scaled(Vector3.ONE * KIT_SCALE), at), tone)
			var masts := rng.randi_range(2, 4)
			for m in masts:
				_add(out, "crane_mast", Transform3D(basis.scaled(Vector3.ONE * KIT_SCALE), at + Vector3.UP * (3.0 + 3.0 * m) * k), tone)
			var top := at + Vector3.UP * (3.0 + 3.0 * masts) * k
			_add(out, "crane_cab", Transform3D(basis.scaled(Vector3.ONE * KIT_SCALE), top), tone)
			_add(out, "crane_counterweight", Transform3D(basis.scaled(Vector3.ONE * KIT_SCALE), top - basis.x * 1.4 * k + Vector3.UP * 1.45 * k), tone)
			for j in 3:
				_add(out, "crane_jib", Transform3D(basis.scaled(Vector3.ONE * KIT_SCALE), top + basis.x * (0.75 + 2.5 * j) * k + Vector3.UP * 1.2 * k), tone)


static func _add(out: Dictionary, module: String, xf: Transform3D, colour: Color) -> void:
	if not out.has(module):
		out[module] = []
	out[module].append({"xf": xf, "colour": colour})


## Draws `plan(board_seed)` under `parent` (the setting's Backdrop): the cached kit modules on the kit's one material, boxes for the rest.
static func build(parent: Node3D, board_seed: int) -> void:
	var kit := BoardgenKit.new()
	var plain := StandardMaterial3D.new()
	plain.vertex_color_use_as_albedo = true
	plain.vertex_color_is_srgb = true
	plain.roughness = 0.85
	var items := plan(board_seed)
	for module: String in items:
		var mesh: Mesh = kit.mesh_or(module) if not module in ["pier", "bay"] else null
		var mmi := BoardgenKit.add_multimesh(parent, module, mesh if mesh != null else _box(module), items[module], false)
		mmi.material_override = BoardgenKit.material() if mesh != null else plain
	kit.free()


static func _box(module: String) -> Mesh:
	var box := BoxMesh.new()
	var b: Array = BOX_IN.get(module, [Vector3.ONE / IN, 0.5 / IN])   # pier and bay: the unit cube their transform scales
	box.size = b[0] * IN
	var arrays := box.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in verts.size():
		verts[i].y += float(b[1]) * IN
	arrays[Mesh.ARRAY_VERTEX] = verts
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return out
