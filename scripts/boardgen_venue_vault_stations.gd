class_name BoardgenVenueVaultStations
extends RefCounted
## The foundry vault's stations and table (openspec/changes/small-tables-in-venues task 4.2): in the left bay a warped smelter front
## with a low glowing slit and a coal bunker, in the right bay a stripped compressor, gas cylinders and a hose (scans from the venue
## kit, darkened; boxes while it is not cached), and the riveted iron table's pointed-arch trestles. All in the HERO wall's zone
## (z -2.70..-1.90), nothing in the camera box; the slit glows below 0.6 m (never behind the board's skyline).

const SLIT_H := Vector2(0.22, 0.34)   # the glowing slit's bottom and top over the floor
const SCAN_DARKEN := 0.22   # the scans' albedo against the room's values (the board reads first)
const TONE := {"iron": Color(0.075, 0.07, 0.065), "coal": Color(0.03, 0.03, 0.03), "cylinder": Color(0.13, 0.08, 0.055), "glow": Color(1.0, 0.38, 0.08)}


## The stations under `room` (venue-local, floor at floor_y, HERO wall at z0); `kit` = BoardgenKit("venues") or null.
static func build(room: Node3D, floor_y: float, z0: float, kit: BoardgenKit) -> void:
	_box(room, "SmelterFront", Vector3(1.2, 1.1, 0.35), Vector3(-2.35, floor_y + 0.55, z0 + 0.25), TONE["iron"], "metal_plate_02")   # under the springing: the bay's arch stays open over it
	var slit := MeshInstance3D.new()
	slit.name = "SmelterSlit"
	var strip := BoxMesh.new()
	strip.size = Vector3(0.9, SLIT_H.y - SLIT_H.x, 0.04)
	slit.mesh = strip
	slit.position = Vector3(-2.35, floor_y + (SLIT_H.x + SLIT_H.y) * 0.5, z0 + 0.43)
	var hot := StandardMaterial3D.new()
	hot.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	hot.albedo_color = TONE["glow"]
	hot.emission_enabled = true
	hot.emission = TONE["glow"]
	hot.emission_energy_multiplier = 2.0
	hot.disable_fog = true
	slit.material_override = hot
	slit.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	room.add_child(slit)
	# the stations stand clear of the pilasters and of each other: a part inside another bakes its hidden faces black, and they show
	_box(room, "CoalBunker", Vector3(0.38, 0.55, 0.5), Vector3(-1.55, floor_y + 0.275, z0 + 0.35), TONE["iron"], "metal_plate_02")
	var lumps: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for i in 18:
		var s := rng.randf_range(0.06, 0.12)
		lumps.append({"xf": Transform3D(Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, 0.0)).scaled(Vector3.ONE * s), Vector3(-1.55 + rng.randf_range(-0.14, 0.14), floor_y + 0.56 + rng.randf() * 0.05, z0 + 0.35 + rng.randf_range(-0.18, 0.18))), "colour": TONE["coal"]})
	_flat(BoardgenKit.add_multimesh(room, "Coal", BoxMesh.new(), lumps, false), TONE["coal"])
	BoardgenVenue.standing_on((room.get_node("Coal") as GeometryInstance3D).material_override, floor_y + 0.55)
	_scan(room, kit, "old_military_compressor", Vector3(0.52, 1.02, 1.42), Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(2.06, floor_y, z0 + 0.42)))
	_scan(room, kit, "garden_hose_wall_mounted_01", Vector3(0.47, 0.56, 0.25), Transform3D(Basis(), Vector3(3.05, floor_y + 0.95, z0 + 0.62)))
	var can := CylinderMesh.new()
	can.top_radius = 0.11
	can.bottom_radius = 0.11
	can.height = 1.4
	can.radial_segments = 14
	var cylinders: Array = []
	for i in 3:
		cylinders.append({"xf": Transform3D(Basis(), Vector3(2.75 + 0.24 * i, floor_y + 0.7, z0 + 0.3 + 0.05 * (i % 2))), "colour": TONE["cylinder"]})
	_flat(BoardgenKit.add_multimesh(room, "GasCylinders", can, cylinders, false), TONE["cylinder"])


## A scan of the venue kit standing at `xf` with its own (darkened, unshaded) textures, or a box of its `size` while it is not cached.
static func _scan(room: Node3D, kit: BoardgenKit, module: String, size: Vector3, xf: Transform3D, darken := SCAN_DARKEN) -> void:
	var mesh := kit.own_mesh_or(module) if kit != null else null
	if mesh == null:
		var turned := (xf.basis * size).abs()   # the box of the scan's turned footprint
		_box(room, module, turned, xf * Vector3(0.0, size.y * 0.5, 0.0), TONE["iron"])
		return
	var mi := MeshInstance3D.new()
	mi.name = module
	mi.mesh = mesh
	mi.transform = xf
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for s in mesh.get_surface_count():   # its own texture under the room's light (venue_common), darkened to the room's values
		var own := mesh.surface_get_material(s) as BaseMaterial3D
		var tint := own.albedo_color if own != null else Color.WHITE
		var lin := Color(darken, darken, darken).srgb_to_linear().r / 7.0   # the shader's TEX_GAIN (venue_common) in linear light
		var mat := BoardgenVenue.surface((tint.srgb_to_linear() * lin).linear_to_srgb(), "", 0.15)
		if own != null and own.albedo_texture != null:
			mat.set_shader_parameter("albedo_tex", own.albedo_texture)
			mat.set_shader_parameter("has_tex", true)
			mat.set_shader_parameter("tex_uv", true)
		mi.set_surface_override_material(s, mat)
	room.add_child(mi)


## The pointed-arch trestles under the iron table: at both ends and the middle, an arch of iron segments from the floor to the top.
static func trestles(table: Node3D, floor_y: float, top_y: float, half_x: float, half_z: float) -> void:
	var items: Array = []
	for x in [-half_x + 0.25, 0.0, half_x - 0.25]:
		var pts := BoardgenVenueVault.arch_points(0.0, half_z - 0.1, (half_z - 0.1) * 1.5, floor_y)
		var lifted: Array = []
		for p: Vector2 in pts:   # the arch stands in the table's cross-section (z), its apex under the top
			lifted.append(Vector2(p.x, floor_y + (p.y - floor_y) * (top_y - floor_y) / maxf(pts[BoardgenVenueVault.SEGMENTS].y - floor_y, 0.01)))
		for k in lifted.size() - 1:
			if k == BoardgenVenueVault.SEGMENTS:
				continue
			var a: Vector2 = lifted[k]
			var b: Vector2 = lifted[k + 1]
			var along := Vector3(0.0, b.y - a.y, b.x - a.x)
			var basis := Basis(Vector3.RIGHT, along.normalized(), Vector3.RIGHT.cross(along.normalized())).scaled_local(Vector3(0.08, along.length() + 0.02, 0.08))
			items.append({"xf": Transform3D(basis, Vector3(x, (a.y + b.y) * 0.5, (a.x + b.x) * 0.5)), "colour": TONE["iron"]})
	_flat(BoardgenKit.add_multimesh(table, "Trestles", BoxMesh.new(), items, false), TONE["iron"])


static func _flat(mmi: MultiMeshInstance3D, tone: Color, set_name := "metal_plate_02") -> void:
	mmi.material_override = BoardgenVenue.surface(tone, set_name, 0.45)


static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color, set_name := "") -> void:
	BoardgenVenue._box(parent, box_name, size, at, tone, set_name)
