extends SceneTree
## Step 1 of the venue bake (openspec/changes/small-tables-in-venues task 6.1; tools/boardgen/venue_bake.sh runs all steps):
##   godot --path . -s <abs>/venue_bake_export.gd   (a real display: headless keeps no MultiMesh instance transforms) -- <out dir> <foundry_vault|watchmans_inn>
## Builds the venue exactly as the game does (the venues switch on, no kit: the bake needs shapes and tones, not textures), turns every
## MultiMesh into one plain mesh, and writes <out>/<kind>_room.glb (one node per venue part, named by its path under the venue, its
## flat tone as base colour, the emitters emissive) and <out>/<kind>_lights.json (the room's lights, venue-local). Quits after 300 s.

const THEME := {"foundry_vault": "Deepworks", "watchmans_inn": "RuinTown"}
## Small detail the bake would only bloat (hundreds of rivets, lead strips): it keeps the room's six lights instead. The louvre's light
## and glow and the hearth's flames are light, not matter: they would shade the room in the bake.
const SKIP := ["Rivets", "Cames", "Cames2", "Bolts", "Dice", "Cup", "Cord", "Coal", "LouvreShaft", "LouvreShaftLow", "LouvreGlow", "Flames"]


func _initialize() -> void:
	create_timer(300.0).timeout.connect(func() -> void: printerr("VBAKE_FAIL time cap"); quit(2))
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0]
	var kind: String = args[1]
	DirAccess.make_dir_recursive_absolute(out)
	ProjectSettings.set_setting(BoardgenSetting.VENUES_SETTING, true)
	var venue := BoardgenSetting.make(BoardgenTheme.DEEPWORKS if THEME[kind] == "Deepworks" else BoardgenTheme.RUIN_TOWN, Vector2(4, 4))
	var root_node := Node3D.new()
	root_node.name = kind
	get_root().add_child(root_node)
	for g: Node in venue.find_children("*", "GeometryInstance3D", true, false):
		var part := _plain(g as GeometryInstance3D) if not str(g.name) in SKIP else null
		if part != null:
			part.name = str(venue.get_path_to(g)).replace("/", "__")
			root_node.add_child(part)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_scene(root_node, state)
	doc.write_to_filesystem(state, out.path_join(kind + "_room.glb"))
	var lights := []
	for l: Array in BoardgenVenue.LIGHTS[kind] + BoardgenVenue.BAKE_LIGHTS.get(kind, []):
		lights.append({"pos": [l[0].x, l[0].y, l[0].z], "radius": l[1], "colour": [l[2].r, l[2].g, l[2].b], "energy": l[3]})
	var f := FileAccess.open(out.path_join(kind + "_lights.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"kind": kind, "lights": lights, "ambient": [BoardgenVenue.AMBIENT[kind].r, BoardgenVenue.AMBIENT[kind].g, BoardgenVenue.AMBIENT[kind].b]}, "\t"))
	f.close()
	venue.free()
	print("VBAKE_EXPORT_DONE ", kind, " parts ", root_node.get_child_count())
	quit()


## A venue part as one plain MeshInstance3D in venue space with a StandardMaterial3D of its tone (emissive for the glows).
func _plain(g: GeometryInstance3D) -> MeshInstance3D:
	var mesh: Mesh
	var xf := g.transform
	var node := g.get_parent()
	while node != null and not node is BoardgenSetting:   # the part's transform in venue space
		if node is Node3D:
			xf = (node as Node3D).transform * xf
		node = node.get_parent()
	if g is MultiMeshInstance3D:
		var mm := (g as MultiMeshInstance3D).multimesh
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for i in mm.instance_count:
			st.append_from(mm.mesh, 0, mm.get_instance_transform(i))
		mesh = st.commit()
	elif g is MeshInstance3D:
		mesh = (g as MeshInstance3D).mesh
	if mesh == null:
		return null
	var out := MeshInstance3D.new()
	out.mesh = mesh
	out.transform = xf
	var mat := StandardMaterial3D.new()
	var src := g.material_override
	if src is ShaderMaterial and (src as ShaderMaterial).get_shader_parameter("tone") != null:
		mat.albedo_color = (src as ShaderMaterial).get_shader_parameter("tone")
	elif src is BaseMaterial3D:
		mat.albedo_color = (src as BaseMaterial3D).albedo_color
		if (src as BaseMaterial3D).emission_enabled:
			mat.emission_enabled = true
			mat.emission = (src as BaseMaterial3D).emission
			mat.emission_energy_multiplier = (src as BaseMaterial3D).emission_energy_multiplier
	out.material_override = mat
	return out
