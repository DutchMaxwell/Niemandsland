extends SceneTree
## Packs the venue kit's fetched models into GLBs (openspec/changes/small-tables-in-venues, task 3.1):
##   godot --path . -s <abs>/venue_kit_pack.gd -- <OUT of venue_kit_fetch.py> <abs sources json>
## A real display (headless builds importer meshes and dummy textures). Every model's textures are cut to its max_px and written as lossy WebP (quality 0.85, alpha kept) into OUT/pack/<sha256>.glb, the
## content-addressed name the CDN serves. Writes OUT/pack/venues_manifest.json (the "models" block for assets/venues_manifest.json: url,
## sha256, size, source, license) and, LAST, OUT/pack/UPLOAD.tsv - the list for the person who uploads (file, source, licence, bytes).
## Agents never upload. The script quits itself after 600 s.

const Mesh_ := preload("res://tools/boardgen/venue_kit_mesh.gd")


func _initialize() -> void:
	create_timer(600.0).timeout.connect(func() -> void: printerr("VKPACK_FAIL time cap"); quit(2))
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0]
	var sources: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
	var pack := out.path_join("pack")
	DirAccess.make_dir_recursive_absolute(pack)
	var models := {}
	var rows := PackedStringArray(["file\tasset\tsource\tlicence\tbytes"])
	for model_name: String in sources["models"]:
		var spec: Dictionary = sources["models"][model_name]
		var dir := out.path_join("models").path_join(model_name)
		var state := GLTFState.new()
		if GLTFDocument.new().append_from_file(dir.path_join(model_name + ".gltf"), state, 0, dir) != OK:
			printerr("VKPACK_FAIL cannot read ", model_name)
			quit(1)
			return
		var root := GLTFDocument.new().generate_scene(state)
		get_root().add_child(root)   # (append_from_scene reads the nodes in a tree)
		Mesh_.to_meshes(root, int(spec.get("max_tris", 4000)))
		Mesh_.to_norm(root)
		Mesh_.shrink(root, int(spec.get("max_px", 1024)))
		var doc := GLTFDocument.new()
		doc.image_format = "Lossy WebP"
		doc.lossy_quality = 0.85
		var out_state := GLTFState.new()
		doc.append_from_scene(root, out_state)
		var tmp := pack.path_join(model_name + ".glb")
		doc.write_to_filesystem(out_state, tmp)
		root.free()
		var sha := FileAccess.get_sha256(tmp)
		var file := sha + ".glb"
		DirAccess.rename_absolute(tmp, pack.path_join(file))
		var size := FileAccess.get_file_as_bytes(pack.path_join(file)).size()
		var source := "https://polyhaven.com/a/" + model_name
		models[model_name] = {"url": file, "sha256": sha, "size": size, "source": source, "license": sources["licence"], "author": spec.get("author", "")}
		rows.append("%s\t%s\t%s\t%s\t%d" % [file, model_name, source, sources["licence"], size])
		print("VKPACK ", model_name, " ", size)
	var f := FileAccess.open(pack.path_join("venues_manifest.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"version": 1, "godot_version": "4.6", "base_url": "{cdn}/terrain-source/venues", "models": models}, "\t", false))
	f.close()
	f = FileAccess.open(pack.path_join("UPLOAD.tsv"), FileAccess.WRITE)
	f.store_string("\n".join(rows) + "\n")
	f.close()
	print("VKPACK_DONE ", models.size())
	quit()
