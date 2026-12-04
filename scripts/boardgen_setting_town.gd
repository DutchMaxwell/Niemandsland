class_name BoardgenSettingTown
extends RefCounted
## The town square round a ruin-town board's table (BoardgenSetting, openspec/specs/boardgen/table-surroundings/spec.md step 5): the town's dressing kit
## at diorama scale - rows of timber and stone houses (fronts, gable ends, tiled roofs, chimneys) on the four sides of the square, lamp posts at
## its corners, and far out a town wall with towers. Pure plan + one builder: one MultiMesh per module with the dressing's own materials
## (BoardgenDressMaterials), no shadows, no collider. Kit not cached (or Low): the dressing kit's stub boxes of the same modules.

const HOUSE_SCALE := 8.0   # kit inches -> setting: a 2.5 in storey stands 0.51 m
const WALL_SCALE := 12.0
const IN := 0.0254
const SQUARE_HALF_M := 3.2   # the house fronts' distance from the table centre
const WALL_R_M := 12.0
const TOWERS := 8
const FRONTS := {"tb": ["dr_house_tb_door", "dr_house_tb_window_lit", "dr_house_tb_window", "dr_house_tb_plain_a"],
	"st": ["dr_house_st_door", "dr_house_st_window", "dr_house_st_plain_a", "dr_house_st_plain_b"]}
const GABLE := {"tb": "dr_gable_tb_s6", "st": "dr_gable_st_s6"}


## module -> [{xf, colour}] of the square for a board of `board_seed`, origin at the table centre, y = 0 on the floor. Pure and seeded.
static func plan(board_seed: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9133 + board_seed
	var out := {}
	var k := HOUSE_SCALE * IN
	for side in 4:   # a row of houses per side, fronts to the table, an alley between two
		var basis := Basis(Vector3.UP, -float(side) * PI * 0.5 + PI)   # local +z (the front) towards the centre
		var x := -SQUARE_HALF_M + rng.randf_range(0.0, 0.3)
		while x < SQUARE_HALF_M - 0.9:
			var bays := rng.randi_range(2, 3)
			_house(out, basis, basis * Vector3(x, 0.0, -SQUARE_HALF_M), bays, "tb" if rng.randf() < 0.6 else "st", rng)
			x += bays * 3.0 * k + rng.randf_range(0.15, 0.45)
		_add(out, "dr_lamp_post", Transform3D(Basis.from_scale(Vector3.ONE * HOUSE_SCALE), basis * Vector3(SQUARE_HALF_M - 0.5, 0.0, -SQUARE_HALF_M + 0.5)))
	var w := WALL_SCALE * IN
	var count := int(TAU * WALL_R_M / (3.0 * w))
	for i in count:   # the town wall, its faces to the square, a merlon run on top; a tower every count / TOWERS panels
		var a := float(i) / count * TAU
		var b := Basis(Vector3.UP, -a - PI * 0.5) * Basis.from_scale(Vector3.ONE * WALL_SCALE)
		var p := Vector3(cos(a), 0.0, sin(a)) * WALL_R_M
		var tall := 2 if i % (count / TOWERS) == 0 else 1
		for storey in tall:
			_add(out, "dr_twall_face_a" if rng.randf() < 0.6 else "dr_twall_ragged", Transform3D(b, p + Vector3.UP * storey * 3.0 * w))
		_add(out, "dr_merlon_run_a" if rng.randf() < 0.8 else "dr_merlon_run_broken", Transform3D(b, p + Vector3.UP * tall * 3.0 * w))
	return out


## One house of `bays` 3 in bays and 6 in deep: front, back, two gable ends, the roof and a chimney, at `origin` (front-left corner) turned by `basis`.
static func _house(out: Dictionary, basis: Basis, origin: Vector3, bays: int, kind: String, rng: RandomNumberGenerator) -> void:
	var s := Basis.from_scale(Vector3.ONE * HOUSE_SCALE)
	var k := HOUSE_SCALE * IN
	var back := basis * Basis(Vector3.UP, PI)
	for b in bays:
		_add(out, FRONTS[kind][rng.randi() % 4], Transform3D(basis * s, origin + basis * Vector3(b * 3.0 * k, 0.0, 0.0)))
		_add(out, FRONTS[kind][2 + rng.randi() % 2], Transform3D(back * s, origin + basis * Vector3((b + 1) * 3.0 * k, 0.0, -6.0 * k)))
		_add(out, "dr_roof_s6_mid_a" if rng.randf() < 0.7 else "dr_roof_s6_mid_b", Transform3D(basis * s, origin + basis * Vector3(b * 3.0 * k, 2.5 * k, 0.0)))
	for end in 2:   # the gable ends: a storey of two bays and the gable over it
		var turn := basis * Basis(Vector3.UP, -PI * 0.5 if end == 0 else PI * 0.5)
		var at := origin + basis * Vector3(0.0 if end == 0 else bays * 3.0 * k, 0.0, -6.0 * k if end == 0 else 0.0)
		for b in 2:
			_add(out, FRONTS[kind][2 + b], Transform3D(turn * s, at + turn * Vector3(b * 3.0 * k, 0.0, 0.0)))
		_add(out, GABLE[kind], Transform3D(turn * s, at + Vector3.UP * 2.5 * k))
	_add(out, "dr_chimney_a", Transform3D(basis * s, origin + basis * Vector3((bays - 0.7) * 3.0 * k, 2.5 * k, -1.5 * k)))


static func _add(out: Dictionary, module: String, xf: Transform3D) -> void:
	if not out.has(module):
		out[module] = []
	out[module].append({"xf": xf, "colour": Color.WHITE})


## Draws `plan(board_seed)` under `parent` (the setting's Backdrop) with the dressing's materials; the stub boxes when the kit is not usable.
static func build(parent: Node3D, board_seed: int) -> void:
	var town_kit := BoardgenKit.new(BoardgenTheme.TOWN_LIBRARY)
	var items := plan(board_seed)
	var stub := not town_kit.usable(items.keys())
	var kit := BoardgenDressKit.new(town_kit, stub)
	var lib: TiefwerkLibrary = null if stub else TiefwerkLibrary.new(BoardgenTheme.TOWN_LIBRARY)
	if lib != null:
		lib.name = "TownLibrary"
		parent.add_child(lib)
	var materials := BoardgenDressMaterials.make(kit.meta, lib)
	for module: String in items:
		var source := kit.mesh(module)
		if source == null:
			continue
		var mesh := source.duplicate() as ArrayMesh
		for i in mesh.get_surface_count():
			mesh.surface_set_material(i, materials.get(mesh.surface_get_name(i)))
		BoardgenKit.add_multimesh(parent, module, mesh, items[module], false)
	town_kit.free()
