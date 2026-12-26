class_name BoardgenSteam
extends Node3D
## A few steam plumes from wall vents on a seeded boardgen board: each vent is a small hood and a dark grille on a tier wall, and steam
## rises from it. Hoods are boxes in one MultiMesh (one draw call); each plume is one box ray-marched with the ruin town's smoke shader
## (BoardgenTownLife.PLUME_SHADER) on steam parameters: one draw call per vent, as the town's smoke per source. VISUAL ONLY: no collider, no
## shadow, nothing the sight lines read. A vent sits on a wall face with nothing else on it, outside the deployment bands and off ladder
## feet, and its hood stays inside the wall strip.

const INCHES_TO_METERS := 0.0254
const MAX_VENTS := 5
const MIN_GAP_IN := 12.0
const VENT_Y_IN := 1.7   # the hood's mid-height over the floor
const HOOD_IN := Vector3(1.0, 0.6, 0.3)   # width, height, depth off the wall
const PROP_CLEAR_IN := 1.4
## The steam volume's box (inches; x / z wide, y tall), its foot at the grille: it leans PLUME_LEAN of its width out from the wall at the top.
## The plume's widest reach (lean + top radius with its ragged edge) stays inside the box, so the box never cuts a hard outline into it.
const PLUME_IN := Vector3(5.0, 9.0, 5.0)
const PLUME_LEAN := 0.12
const FOOT_OFF_IN := 0.5   # the plume's foot in front of the hood's face
## Steam, not smoke (shader units: widen in box widths, top_fade in box heights, density per metre, rise in box heights per second,
## noise_scale in cells per box width / height, puff_edge in noise values): a soft grey-white column from a narrow foot at the grille that widens as it rises and is
## gone before the top of the box, about 9 in up; its puffs climb about 1 in per second; the lamps tint it only a little.
const STEAM := {"widen": Vector2(0.05, 0.28), "top_fade": Vector2(0.2, 0.9), "density": 80.0, "rise": 0.12, "noise_scale": Vector3(5.0, 9.0, 5.0), "puff_edge": Vector2(0.26, 0.82),
	"smoke_lit": Color(0.84, 0.86, 0.88), "smoke_shade": Color(0.46, 0.48, 0.51), "lamp_glow": Color(0.22, 0.17, 0.12)}
const SLATS := 3
const LAMP_SLOTS := 8
const STEEL := Color(0.20, 0.21, 0.23)
const SLIT := Color(0.03, 0.03, 0.03)
const SLAT := Color(0.34, 0.35, 0.37)

var _plume_mat: ShaderMaterial
var _lamps := PackedVector3Array()   # board-local metres
var _clock := 0.0   # seconds of steam; stands still in a pinned capture and under reduce-motion
var _graphics: Node = null


## The vents: {cell: Vector2i (the floor cell), d: Vector2i (floor -> wall), at: Vector2 (on the wall plane, inches off the board centre), phase}.
static func vents(layout: Dictionary) -> Array[Dictionary]:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(layout["seed"]) * 2654435761 + 331
	var nx: int = layout["nx"]
	var nz: int = layout["nz"]
	var cell := float(layout["cell_in"])
	var cells: Array = layout["cells"]
	var origin := Vector2(nx, nz) * cell * -0.5
	var feet := {}
	for c: Dictionary in layout["connectors"]:
		feet[Vector2i(c["low_xz"][0], c["low_xz"][1])] = true
	var sites: Array[Dictionary] = []
	var landmarks: Array = layout.get("landmarks", [])   # tanks and cranes stand in front of a wall: no vent behind them
	for z in nz:
		for x in nx:
			var me: Dictionary = cells[z * nx + x]
			if me["level"] > 0 or me["lot_kind"] == "Hazard" or feet.has(Vector2i(x, z)) or int(me.get("deploy", 0)) != 0 \
					or landmarks.any(func(l: Dictionary) -> bool: return x >= l["x"] - 1 and z >= l["z"] - 1 and x <= l["x"] + l["w"] and z <= l["z"] + l["h"]):
				continue
			for d in BoardgenProps.DIRS:
				var o := Vector2i(x, z) + d
				if o.x >= 0 and o.y >= 0 and o.x < nx and o.y < nz and cells[o.y * nx + o.x]["level"] > 0:
					var along := Vector2(-d.y, d.x) * rng.randf_range(-0.8, 0.8)
					sites.append({"cell": Vector2i(x, z), "d": d, "at": origin + (Vector2(x, z) + Vector2(0.5, 0.5)) * cell + Vector2(d) * cell * 0.5 + along})
	var props := BoardgenProps.plan(layout)
	var out: Array[Dictionary] = []
	while not sites.is_empty() and out.size() < MAX_VENTS:
		var site: Dictionary = sites.pop_at(rng.randi() % sites.size())
		var clear: bool = out.all(func(v: Dictionary) -> bool: return v["at"].distance_to(site["at"]) >= MIN_GAP_IN) \
			and props.all(func(p: Dictionary) -> bool: return Vector2(p["xf"].origin.x, p["xf"].origin.z).distance_to(site["at"] * INCHES_TO_METERS) * 39.37 >= PROP_CLEAR_IN)
		if clear:
			site["phase"] = rng.randf()
			out.append(site)
	return out


func build(layout: Dictionary) -> void:
	var list := vents(layout)
	var parts := 2 + SLATS   # per vent: the hood, the dark grille and the slats across it
	var hoods := MultiMesh.new()
	hoods.transform_format = MultiMesh.TRANSFORM_3D
	hoods.use_colors = true
	hoods.mesh = BoxMesh.new()
	hoods.instance_count = list.size() * parts
	_plume_mat = ShaderMaterial.new()
	_plume_mat.shader = BoardgenTownLife.PLUME_SHADER
	_plume_mat.set_shader_parameter("box_size", PLUME_IN * INCHES_TO_METERS)
	_plume_mat.set_shader_parameter("drift", Vector2(0.0, -PLUME_LEAN))   # local -z: out from the wall
	for key: String in STEAM:
		_plume_mat.set_shader_parameter(key, STEAM[key])
	var box := BoxMesh.new()
	box.size = PLUME_IN * INCHES_TO_METERS
	LateMaterials.put(box, &"material", _plume_mat)
	for i in list.size():
		var v: Dictionary = list[i]
		var d: Vector2i = v["d"]
		var basis := Basis(Vector3.UP, atan2(float(d.x), float(d.y)))   # local +z points at the wall
		for k in parts:   # the hood, the grille a hair proud of its face, the slats across the grille
			var size := HOOD_IN if k == 0 else Vector3(HOOD_IN.x * 0.8, HOOD_IN.y * 0.6, 0.04) if k == 1 else Vector3(HOOD_IN.x * 0.76, 0.04, 0.06)
			var p: Vector2 = v["at"] - Vector2(d) * (HOOD_IN.z * 0.5 if k == 0 else HOOD_IN.z + (0.01 if k == 1 else 0.03))
			var y := VENT_Y_IN + (0.0 if k < 2 else (k - 3) * HOOD_IN.y * 0.2)
			hoods.set_instance_transform(i * parts + k, Transform3D(basis * Basis.from_scale(size * INCHES_TO_METERS), Vector3(p.x, y, p.y) * INCHES_TO_METERS))
			hoods.set_instance_color(i * parts + k, STEEL if k == 0 else SLIT if k == 1 else SLAT)
		var foot: Vector2 = v["at"] - Vector2(d) * (HOOD_IN.z + FOOT_OFF_IN)
		var plume := MeshInstance3D.new()
		plume.name = "Plume%d" % i
		plume.mesh = box
		plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		plume.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		plume.transform = Transform3D(basis, Vector3(foot.x, VENT_Y_IN + PLUME_IN.y * 0.5, foot.y) * INCHES_TO_METERS)
		add_child(plume)
	var hood_mat := StandardMaterial3D.new()
	hood_mat.vertex_color_use_as_albedo = true
	hood_mat.vertex_color_is_srgb = true
	hood_mat.roughness = 0.6
	hood_mat.metallic = 0.4
	_lamps.clear()   # the wall lamps of the board light the steam near them (a warm backlight)
	for p: Dictionary in BoardgenProps.plan(layout):
		if p["shape"] == "light" and _lamps.size() < LAMP_SLOTS:
			_lamps.append(p["xf"].origin)
	_plume_mat.set_shader_parameter("lamp_count", _lamps.size())
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Hoods"
	mmi.multimesh = hoods
	LateMaterials.put(mmi, &"material_override", hood_mat)
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


## The shader reads the lamps in world space: they move with the board centre. The march's samples follow the preset as the town's smoke.
func _enter_tree() -> void:
	if _plume_mat == null:
		return
	var world := PackedVector3Array()
	for p in _lamps:
		world.append(global_position + p)
	world.resize(LAMP_SLOTS)
	_plume_mat.set_shader_parameter("lamps", world)
	_graphics = BoardgenKit.graphics()
	if _graphics != null and not _graphics.settings_applied.is_connected(_apply_steps):
		_graphics.settings_applied.connect(_apply_steps)
	_apply_steps()


func _apply_steps(_preset_name := "") -> void:
	var high: bool = _graphics == null or int(_graphics.current_preset) >= 3
	_plume_mat.set_shader_parameter("steps", BoardgenTownLife.PLUME_STEPS[1] if high else BoardgenTownLife.PLUME_STEPS[0])


func _process(delta: float) -> void:
	if _plume_mat == null or BoardgenTownLife.pinned or (_graphics != null and bool(_graphics.reduce_motion)):
		return
	_clock += delta
	_plume_mat.set_shader_parameter("clock", _clock)
