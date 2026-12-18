class_name ScoutSelectionOverlay
extends RefCounted
## deploy-zone-overlays (#4645): whose Scout band the table shows outside the solo Scout stage. On a hotseat or online
## table during deployment, a selected Scout unit of the local player shows that player's band (main's
## `sync_scout_phase_overlay` draws it as in the solo Scout stage). Online the local player is this machine's slot, so
## the other player's screen never shows it; hotseat both seats sit at this screen, so the selected unit's seat counts.
## Display only: the deployment warnings are unchanged.


## The seat whose Scout band `main` shows for its current selection, or 0: during DEPLOYMENT on a table without an AI
## seat, the seat of the first selected Scout unit that belongs to the local player.
static func scout_owner(main: Node) -> int:
	var am: OPRArmyManager = main.opr_army_manager
	if am == null or main.object_manager == null or not (main.solo_ai_slots as Dictionary).is_empty() \
			or int(am.game_phase) != OPRArmyManager.GamePhase.DEPLOYMENT:
		return 0
	var net: Node = main.network_manager
	var online: bool = net != null and net.is_multiplayer_active()
	for node in main.object_manager.get_selected_objects():
		var gu := UnitUtils.get_game_unit(node)
		if gu == null or gu.get_alive_count() <= 0 or not SoloController.unit_has_scout(gu):
			continue
		var seat := int(gu.unit_properties.get("player_id", 1))
		if not online or seat == int(net.get_my_player_slot()):
			return seat
	return 0
