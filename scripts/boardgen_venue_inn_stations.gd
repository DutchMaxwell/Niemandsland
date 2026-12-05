class_name BoardgenVenueInnStations
extends RefCounted
## The watchman's inn's furniture and table (openspec/changes/small-tables-in-venues task 5.2): the iron-bound travel chest under the
## windows, a stool by the hearth, the high-backed oak settle on the right with cloaks and a wide hat on its pegs, sacks beside it and
## herbs drying overhead, and the heavy plank table's three trestles with goblets and a candle on it. Scans from the venue kit (darkened,
## unshaded; boxes while not cached), the rest procedural. All in the HERO wall's zone or on the table's fields (never in the camera box).

const TONE := {"oak": Color(0.07, 0.048, 0.033), "cloak_a": Color(0.06, 0.035, 0.03), "cloak_b": Color(0.04, 0.04, 0.028), "felt": Color(0.03, 0.025, 0.02), "sack": Color(0.08, 0.06, 0.045), "herb": Color(0.05, 0.055, 0.03), "flame": Color(1.0, 0.7, 0.3)}
const SCAN_DARKEN := 0.2   # the town board runs at exposure 2.24: its room's scans a little darker than the vault's (0.12 left the chest black)


static func build(room: Node3D, floor_y: float, z0: float, kit: BoardgenKit) -> void:
	BoardgenVenueVaultStations._scan(room, kit, "treasure_chest", Vector3(0.96, 0.62, 0.52), Transform3D(Basis(Vector3.UP, PI), Vector3(0.5, floor_y, z0 + 0.32)), SCAN_DARKEN)   # its lid opens to the wall: the board sees the lid's iron-bound back, not its dark inside
	BoardgenVenueVaultStations._scan(room, kit, "wooden_stool_01", Vector3(0.43, 0.44, 0.44), Transform3D(Basis(), Vector3(-0.85, floor_y, z0 + 0.5)), SCAN_DARKEN)
	_box(room, "SettleSeat", Vector3(1.5, 0.45, 0.45), Vector3(2.55, floor_y + 0.225, z0 + 0.3), TONE["oak"], "medieval_wood")
	_box(room, "SettleBack", Vector3(1.5, 1.3, 0.08), Vector3(2.55, floor_y + 0.65, z0 + 0.06), TONE["oak"], "medieval_wood")
	var fold := CapsuleMesh.new()   # cloaks on the pegs over the settle: a long rounded fold, wider at the hem
	fold.radius = 0.5
	fold.height = 2.0
	fold.radial_segments = 12
	for i in 2:   # three folds per cloak, a little apart in depth and length
		var cloak: Array = []
		for f in 3:
			cloak.append({"xf": Transform3D(Basis().scaled(Vector3(0.14, 0.47 + 0.03 * f, 0.08)), Vector3(2.0 + 0.42 * i + 0.1 * f, floor_y + 1.72 - 0.015 * f, z0 + 0.1 + 0.015 * (f % 2))), "colour": TONE["cloak_a"]})
		BoardgenKit.add_multimesh(room, "Cloak%d" % (i + 1), fold, cloak, false).material_override = BoardgenVenue.surface(TONE["cloak_a" if i == 0 else "cloak_b"], "quatrefoil_jacquard_fabric", 0.3)
	var brim := CylinderMesh.new()
	brim.top_radius = 0.2
	brim.bottom_radius = 0.2
	brim.height = 0.02
	var crown := CylinderMesh.new()
	crown.top_radius = 0.09
	crown.bottom_radius = 0.11
	crown.height = 0.12
	var hat: Array = [{"xf": Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(3.0, floor_y + 1.95, z0 + 0.04)), "colour": TONE["felt"]},
		{"xf": Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(3.0, floor_y + 1.95, z0 + 0.1)), "colour": TONE["felt"]}]
	BoardgenKit.add_multimesh(room, "HatBrim", brim, [hat[0]], false).material_override = BoardgenVenue.surface(TONE["felt"])
	BoardgenKit.add_multimesh(room, "HatCrown", crown, [hat[1]], false).material_override = BoardgenVenue.surface(TONE["felt"])
	var sack := SphereMesh.new()
	sack.radial_segments = 12
	sack.rings = 8
	var sacks: Array = []
	for i in 3:
		sacks.append({"xf": Transform3D(Basis().scaled(Vector3(0.36, 0.55, 0.3)), Vector3(3.15 - 0.05 * i, floor_y + 0.26, z0 + 0.35 + 0.32 * i)), "colour": TONE["sack"]})
	BoardgenKit.add_multimesh(room, "Sacks", sack, sacks, false).material_override = BoardgenVenue.surface(TONE["sack"], "hessian_380")
	var herbs: Array = []
	for i in 5:   # bunches drying from the beam over the settle, above the lamp line
		herbs.append({"xf": Transform3D(Basis().scaled(Vector3(0.12, 0.34, 0.12)), Vector3(2.0 + 0.3 * i, floor_y + 2.45, z0 + 0.25)), "colour": TONE["herb"]})
	BoardgenKit.add_multimesh(room, "Herbs", BoxMesh.new(), herbs, false).material_override = BoardgenVenue.surface(TONE["herb"])


## The heavy plank table's three trestles and its game-night kit: goblets in two corner fields, a candle on the +X end strip.
static func table(table_node: Node3D, kit: BoardgenKit, floor_y: float, under_top: float, half_x: float, half_z: float) -> void:
	for x in [-half_x + 0.3, 0.0, half_x - 0.3]:
		_box(table_node, "Trestle", Vector3(0.14, under_top - floor_y - 0.14, half_z * 1.4), Vector3(x, (under_top + floor_y + 0.14) * 0.5, 0.0), TONE["oak"], "medieval_wood")
		_box(table_node, "TrestleFoot", Vector3(0.16, 0.14, half_z * 1.75), Vector3(x, floor_y + 0.07, 0.0), TONE["oak"], "medieval_wood")
	_box(table_node, "Stretcher", Vector3(half_x * 2.0 - 0.6, 0.18, 0.08), Vector3(0.0, floor_y + 0.35, 0.0), TONE["oak"], "medieval_wood")
	var top := under_top + 0.075
	BoardgenVenueVaultStations._scan(table_node, kit, "brass_goblets", Vector3(0.45, 0.27, 0.3), Transform3D(Basis().scaled(Vector3.ONE * 0.5), Vector3(-1.1, top, -0.62)), SCAN_DARKEN)
	BoardgenVenueVaultStations._scan(table_node, kit, "wooden_candlestick", Vector3(0.1, 0.22, 0.1), Transform3D(Basis(), Vector3(1.6, top, -0.55)), SCAN_DARKEN)
	var flame := MeshInstance3D.new()
	flame.name = "CandleFlame"
	var drop := SphereMesh.new()
	drop.radius = 0.012
	drop.height = 0.045
	flame.mesh = drop
	flame.position = Vector3(1.6, top + 0.25, -0.55)
	var hot := BoardgenVenue._unshaded(TONE["flame"])
	hot.emission_enabled = true
	hot.emission = TONE["flame"]
	hot.emission_energy_multiplier = 3.0
	flame.material_override = hot
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	table_node.add_child(flame)


static func _box(parent: Node3D, box_name: String, size: Vector3, at: Vector3, tone: Color, set_name := "") -> void:
	BoardgenVenue._box(parent, box_name, size, at, tone, set_name)
