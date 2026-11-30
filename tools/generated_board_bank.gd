extends SceneTree
## Banks the generated skirmish boards (Tiefwerk for Grimdark Future: Firefight, the ruined town for AoF: Skirmish) in the
## act-header terrain shape self-play reads (`selfplay.load_board`): one `board_<seed>.json` per seed, written by the same
## recorder call a table game makes (`AiActRecorder._terrain_line`), so a soak plays the boards players play. A board that
## comes out empty is refused - an empty bank would prove nothing about cover, sight or ledges.
## Run: godot --headless -s res://tools/generated_board_bank.gd -- out=<dir> theme=tiefwerk|ruintown [from=1] [to=24]

func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var opts := {"out": "", "theme": "tiefwerk", "from": "1", "to": "24"}
	for a in OS.get_cmdline_user_args():
		var kv := str(a).split("=", true, 1)
		if kv.size() == 2:
			opts[kv[0]] = kv[1]
	if str(opts["out"]).is_empty():
		push_error("generated_board_bank: out=<dir> is required")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(str(opts["out"]))
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 4:
		await process_frame
	var id := "ruined_town" if str(opts["theme"]).to_lower() == "ruintown" else "tiefwerk"
	var written := 0
	for seed_value in range(int(opts["from"]), int(opts["to"]) + 1):
		main._set_table_size(Vector2(4, 4))   # the menu's path: table, map layout and terrain overlay all learn 4 x 4 ft
		main.apply_generated_board(GeneratedBoard.resolve(id, seed_value))
		for i in 2:
			await process_frame
		# The recorder reads the table's terrain overlay off the callback's owner; main owns it (no solo game is needed).
		var line: Variant = AiActRecorder._terrain_line(Callable(main, "_ready"))
		var carries := func(k: String) -> bool: return line is Dictionary and not ((line as Dictionary).get(k, []) as Variant).is_empty()
		if not (carries.call("cells") or carries.call("sandbox") or carries.call("tiers") or carries.call("solid_cells")):
			push_error("generated_board_bank: %s seed %d came out empty - refused" % [id, seed_value])
			quit(1)
			return
		var f := FileAccess.open("%s/board_%d.json" % [opts["out"], seed_value], FileAccess.WRITE)
		f.store_string(JSON.stringify({"terrain": line, "pieces": [], "seed": seed_value, "board": id}))
		written += 1
	print("generated_board_bank: %d %s boards in %s" % [written, id, opts["out"]])
	quit(0)
