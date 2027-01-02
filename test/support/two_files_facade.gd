extends RefCounted
## Two saved games that meet: the door a player uses, and what the table holds afterwards.

const LOOK := "user://two_files_facade_look.nml"


## A file picked in the Load dialog, as its `file_selected` signal runs it.
static func pick_file(main: Node, path: String) -> void:
	main._on_load_file_selected(path)


## What a lost relay link does to everything that is being built.
static func lose_the_link(main: Node) -> void:
	main.save_manager.reset_restore_lock()


## The table as the player and the next save find it, by name.
static func picture(main: Node) -> Dictionary:
	var sc: SoloController = main.solo_controller
	var guide: Dictionary = main._solo_deploy_fsm
	main.save_manager.save_game(LOOK)   # what an autosave would write now
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LOOK))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(LOOK))
	if saved["setup"] is Dictionary and saved["setup"].has("deploy_fsm"):
		saved["setup"]["deploy_fsm"].erase("step")   # a number this program counts on with every guide it opens
	return {"guide": str(guide.get("phase", "")), "guide's strip": main._solo_deploy_ui != null and main._solo_deploy_ui.visible,
		"roll-off to be made again": main._checkpoint.lost, "lists locked": main._deploy_guide_runs(), "seats of the computer": main.solo_ai_slots.keys(),
		"on turn": main._hotseat_side_on_turn(), "computer plays": main._solo_ai_busy, "answers of Re-Deployment": main._redeploy_setup.snapshot(),
		"reserves": [] if sc == null else sc.ambush_reserve.map(func(u: GameUnit) -> String: return u.unit_id),
		"still to set up": 0 if sc == null or guide.is_empty() else sc.deploy_pending(),
		"units": main.opr_army_manager.get_all_game_units().size(), "turn button": [main.next_round_btn.text, main.next_round_btn.disabled],
		"objects in a save": saved["objects"].size(), "guide in a save": JSON.stringify(saved["setup"], "", true),
		"game in a save": JSON.stringify(saved["game_state"], "", true)}


## The import dialog hands a list over, and the player answers "Replace the army?" with yes.
static func import_over(main: Node, army: OPRApiClient.OPRArmy, player: int) -> void:
	main._on_opr_army_imported(army, player, true)
	for card: Node in main.get_tree().root.get_children():
		if card is PromptCard and card.title == "Replace the army?":
			card.animate = false
			card.resolve(card.ok_value)
