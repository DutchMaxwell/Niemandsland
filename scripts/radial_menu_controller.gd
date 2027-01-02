extends Node
class_name RadialMenuController
## Controller that manages the radial menu integration with the game.
## Handles context detection, menu opening, and action execution.

## Record the activation in its own round. The existing unit_activated signal follows handover.
signal activation_committed(game_unit: GameUnit)
signal unit_activated(game_unit: GameUnit)
signal unit_deactivated(game_unit: GameUnit)
signal model_deleted(model_instance: ModelInstance)
signal unit_deleted(game_unit: GameUnit)
## Plain (non-unit) objects hard-deleted by delete_objects — no model_deleted / unit_deleted fires for those.
signal objects_deleted(nodes: Array)
## The player has set or taken back a Fatigued or Shaken mark, in the radial menu or on the card.
signal state_marked_by_hand

## Reference to the radial menu UI
var radial_menu: RadialMenu = null

## Reference to the object manager for selection info
var object_manager: Node = null
var _selected_trays: Array[RegimentTray] = []

## Reference to the undo/redo history (injected by main.gd)
var undo_manager: UndoManager = null

## Reference to the OPR army manager
var army_manager: OPRArmyManager = null
var match_finished: Callable = func() -> bool: return false
var places_at_cursor := DisplayServer.get_name() != "headless"   # without a screen a unit gets out at the first free spot
var copy_refuses: Callable = func() -> bool: return false   # set by main: this table is only to look at, the player is told so

## Reference to OPR stats tooltip
var stats_tooltip: Node = null

## Reference to coherency visualizer
var coherency_visualizer: CoherencyVisualizer = null

## Reference to unit boundary visualizer (for unit-wide tokens)
var boundary_visualizer: Node3D = null:  # UnitBoundaryVisualizer
	set(value):
		if boundary_visualizer and boundary_visualizer.has_signal("boundary_updated"):
			if boundary_visualizer.is_connected("boundary_updated", _on_boundary_updated):
				boundary_visualizer.disconnect("boundary_updated", _on_boundary_updated)
		if boundary_visualizer and boundary_visualizer.has_signal("boundary_lost"):
			if boundary_visualizer.is_connected("boundary_lost", _on_boundary_lost):
				boundary_visualizer.disconnect("boundary_lost", _on_boundary_lost)
		if boundary_visualizer and boundary_visualizer.has_signal("boundary_gained"):
			if boundary_visualizer.is_connected("boundary_gained", _on_boundary_gained):
				boundary_visualizer.disconnect("boundary_gained", _on_boundary_gained)
		boundary_visualizer = value
		if boundary_visualizer and boundary_visualizer.has_signal("boundary_updated"):
			boundary_visualizer.connect("boundary_updated", _on_boundary_updated)
		if boundary_visualizer and boundary_visualizer.has_signal("boundary_lost"):
			boundary_visualizer.connect("boundary_lost", _on_boundary_lost)
		if boundary_visualizer and boundary_visualizer.has_signal("boundary_gained"):
			boundary_visualizer.connect("boundary_gained", _on_boundary_gained)

## Reference to wounds dialog
var wounds_dialog: WoundsDialog = null

## Reference to casts dialog
var casts_dialog: CastsDialog = null

## Reference to marker dialog
var marker_dialog: MarkerDialog = null

## Reference to network manager for broadcasting state changes
var network_manager: Node = null

## Reference to the terrain overlay (for objective capture / recolor)
var terrain_overlay: Node = null

## Reusable library of user-defined custom tokens (color/effect/is_counter,
## keyed by name). Source of truth for custom-token color + effect.
var token_library := TokenLibrary.new()

## Display names for the player-owner choices in the objective capture menu,
## matching OPRArmyManager.PLAYER_COLORS.
const PLAYER_COLOR_NAMES := {1: "Blue", 2: "Red", 3: "Green", 4: "Gold"}
## Solo: why the player's wheel cannot activate or remove a unit NACHTMAHR plays (shown as a refusal and as the tooltip
## of the greyed entries).
const AI_UNIT_ACTIVATE_REFUSAL := "NACHTMAHR plays this unit. Use the Activated chip on its card to correct the marker."
const AI_UNIT_REMOVE_REFUSAL := "NACHTMAHR plays this unit. Its casualties come from the rules."
const AI_UNIT_REINFORCE_REFUSAL := "NACHTMAHR plays this unit. Its Reinforcement is the computer's choice."
## AoF:R v3.5.1 p.6 Unit Formations: a player re-forms their own unit.
const AI_UNIT_FRONTAGE_REFUSAL := "NACHTMAHR plays this unit. It sets its own formation."
const AI_UNIT_TRANSPORT_REFUSAL := "NACHTMAHR plays this unit. Getting in and out of a transport is the computer's choice."

## The menu's verbs that take a figure off or bring one back.
const WOUND_VERBS: PackedStringArray = ["revive_fallen", "revive_dead", "revive_unit_dead", "revive_selected", "delete_model", "delete_unit"]

## Current selection context
var _current_selection: Array = []

## Regiment wound-dialog state: when non-null, the wounds dialog is editing a
## regiment's pooled-wound counter (not a per-model wound). Set by
## _open_regiment_wounds_dialog; checked by _on_wounds_changed.
var _regiment_wound_dialog_tray: Node3D = null
var _regiment_wound_dialog_pool_max: int = 0
## Plan 2.8: the wounds dialog edits the model BEFORE it emits, so the "from" wounds are kept here.
var _wounds_edit_model: ModelInstance = null
var _wounds_edit_from: int = 0
## The unit whose figure the open wounds card edits (per-model or pooled regiment); null while closed.
var _wounds_dialog_unit: GameUnit = null
var _ending_fallen_units: Dictionary = {}

## Is the radial menu scene loaded
var _menu_scene: PackedScene = null

## Lazily-loaded font shared by the curved arc labels (see ARC_FONT_PATH).
var _arc_font: Font = null

## Runtime token configs for dialog markers (node_name -> {color, label, letter,
## priority}). Lets arbitrary MarkerDialog markers reuse the same token engine as
## the built-in TOKEN_TYPES without hardcoding them.
var _dynamic_token_configs: Dictionary = {}

## Priority for dialog marker tokens - placed after the built-in status tokens.
const MARKER_TOKEN_PRIORITY := 100

## Special-weapon ring: an automatic per-model flat base ring + curved label
## naming the weapons that deviate from the unit's standard loadout (e.g.
## "Shredding Gun + Gauntlets"). Derived from loadout data, so no flag/save/MP.
## The ring uses the base/player colour (see _unit_base_color).
const SPECIAL_WEAPON_RING_NODE := "SpecialWeaponRing"

## Token layout constants
const TOKEN_RADIUS = 0.010  # 10mm radius = 20mm diameter disc
const TOKEN_HEIGHT = 0.003  # 3mm thick
const TOKEN_GAP = 0.001  # 1mm gap between tokens

## Draw token discs slightly ahead of opaque geometry so a token resting on a
## terrain surface is not z-fought by it (boundary tokens ride per-token terrain).
const TOKEN_RENDER_PRIORITY := 1

## Token type definitions with colors and labels
const TOKEN_TYPES = {
	"WoundMarker": {"color": Color(0.9, 0.15, 0.15), "label": "WOUNDS", "letter": "W", "priority": 1},
	"CasterMarker": {"color": Color(0.6, 0.3, 0.9), "label": "CASTS", "letter": "C", "priority": 2},
	"ShakenMarker": {"color": Color(0.3, 0.5, 0.9), "label": "SHAKEN", "letter": "S", "priority": 3},
	"FatiguedMarker": {"color": Color(0.85, 0.45, 0.1), "label": "FATIGUED", "letter": "F", "priority": 4},
	"ActivatedMarker": {"color": Color(0.1, 0.5, 0.2), "label": "ACTIVATED", "letter": "A", "priority": 5},
}

## Curved token/weapon labels are measured AND rendered with this font so the
## per-glyph spacing matches; the spacing factor adds air for the arc rotation.
const ARC_FONT_PATH := "res://assets/ui_glassmorphism/fonts/Inter.ttf"
const ARC_LETTER_SPACING := 1.15


func _ready() -> void:
	# Preload the menu scene
	_menu_scene = load("res://scenes/radial_menu.tscn")


## Initializes the controller with required references.
func initialize(p_object_manager: Node, p_army_manager: OPRArmyManager) -> void:
	object_manager = p_object_manager
	army_manager = p_army_manager
	# By signal, not by class: the `-s` tools compile this file before the autoloads exist (see core_activation.gd).
	if object_manager != null and object_manager.has_signal("selection_changed") \
			and not object_manager.selection_changed.is_connected(_show_selected_trays):
		object_manager.selection_changed.connect(_show_selected_trays)

	# J9: parked-model token cleanup runs off ONE choke-point signal (see _on_loose_model_dead_changed),
	# so the MP receive path + save/late-join restore get it too — not just the local call sites.
	if army_manager and not army_manager.loose_model_dead_changed.is_connected(_on_loose_model_dead_changed):
		army_manager.loose_model_dead_changed.connect(_on_loose_model_dead_changed)
	# NML-105: the destroyed-transport cargo spill (state in the army manager) gets its Shaken
	# marker, MP broadcast and battle-log line here.
	if army_manager and not army_manager.transport_cargo_spilled.is_connected(_on_transport_cargo_spilled):
		army_manager.transport_cargo_spilled.connect(_on_transport_cargo_spilled)

	# Create radial menu instance if not exists
	# Get UI CanvasLayer (node is named "UI")
	var ui_layer = get_tree().root.find_child("UI", true, false)
	var ui_parent = ui_layer if ui_layer else get_tree().root

	if not radial_menu:
		radial_menu = _menu_scene.instantiate() as RadialMenu
		ui_parent.add_child(radial_menu)
		radial_menu.action_selected.connect(_on_action_selected)

	# Create wounds dialog
	if not wounds_dialog:
		wounds_dialog = WoundsDialog.create_simple()
		ui_parent.add_child(wounds_dialog)
		wounds_dialog.wounds_changed.connect(_on_wounds_changed)
		wounds_dialog.refuses = _wounds_card_refuses
		wounds_dialog.dialog_closed.connect(_on_wounds_dialog_closed)

	# Create casts dialog
	if not casts_dialog:
		casts_dialog = CastsDialog.create_simple()
		ui_parent.add_child(casts_dialog)
		casts_dialog.casts_changed.connect(_on_casts_changed)

	# Create marker dialog
	if not marker_dialog:
		marker_dialog = MarkerDialog.create_simple()
		ui_parent.add_child(marker_dialog)
		marker_dialog.marker_added.connect(_on_marker_dialog_marker_added)
		marker_dialog.marker_removed.connect(_on_marker_dialog_marker_removed)
		marker_dialog.marker_value_changed.connect(_on_marker_dialog_value_changed)
		marker_dialog.marker_edited.connect(_on_marker_dialog_marker_edited)
		marker_dialog.token_library = token_library


## Only change trays entering or leaving the selection, preserving a manual F toggle.
func _show_selected_trays(objects: Array[Node3D]) -> void:
	var trays: Array[RegimentTray] = []
	for obj in objects:
		if not is_instance_valid(obj):
			continue
		var tray := obj as RegimentTray if obj is RegimentTray else RegimentTray.host_tray(obj)
		if tray and not trays.has(tray):
			trays.append(tray)
			if not _selected_trays.has(tray):
				tray.turn_selected = true
	for tray in _selected_trays:
		if is_instance_valid(tray) and not trays.has(tray):
			tray.turn_selected = false
	_selected_trays = trays


## Opens the radial menu for the current selection at the given position.
func open_menu(screen_position: Vector2, selected_objects: Array) -> void:
	if not radial_menu or copy_refuses.call() or match_finished.call():
		return

	_current_selection = selected_objects

	if selected_objects.is_empty():
		return

	# Determine context and create appropriate menu
	var items: Array[RadialMenu.RadialMenuItem] = []
	var context: Dictionary = {}

	# Check if all selected are from the same unit
	var first_obj = selected_objects[0] as Node3D
	if not first_obj:
		return

	# Mission objectives are pickable bodies carrying an objective_index meta;
	# they have no GameUnit, so detect them first.
	if first_obj.has_meta("objective_index"):
		var obj_index := int(first_obj.get_meta("objective_index"))
		context["objective_index"] = obj_index
		var spots: Array = terrain_overlay.get_objectives() if terrain_overlay != null and terrain_overlay.has_method("get_objectives") else []
		context["objective_spot"] = spots[obj_index] if obj_index >= 0 and obj_index < spots.size() else first_obj.global_position
		radial_menu.open(screen_position, _create_objective_menu(), context)
		return

	# Army tray: offer to return this player's fully-destroyed (casualty-wiped) units, which have
	# no clickable model of their own, and Reinforcement for a destroyed carrier. Their hidden
	# model nodes revive at their last spot.
	if first_obj.is_in_group("army_tray"):
		var tray_player: int = int(first_obj.get_meta("player_id", 0))
		var tray_items: Array[RadialMenu.RadialMenuItem] = RadialMenu.create_army_tray_menu(_returnable_units_for_player(tray_player))
		if army_manager != null:
			for item in tray_items:
				if item.id.begins_with("reinforce_unit_"):
					_apply_reinforcement_refusal(army_manager.get_game_unit_by_id(item.id.trim_prefix("reinforce_unit_")), [item])
		radial_menu.open(screen_position, tray_items, {"army_tray_player": tray_player})
		return

	# A DEAD loose model parked on the tray: revive (whole unit when fully destroyed, otherwise just
	# this model) and, for a Reinforcement carrier, the rule's own entry. (Regiment casualties never
	# reach here — they stay in the block, not parked as clickable dead models.)
	# Gate on dead_slot (J3): revive is offered ONLY on a genuinely tray-parked model, never on a
	# delete-hidden wrapper or a blood stain that raycast through to one.
	if bool(first_obj.get_meta("deleted", false)) and first_obj.has_meta("dead_slot"):
		var dead_unit = UnitUtils.get_game_unit(first_obj)
		if dead_unit != null:
			context["revive_unit"] = dead_unit
			context["revive_model"] = UnitUtils.get_model_instance(first_obj)
			context["game_unit"] = dead_unit
			# Multi-revive (G3): offer "revive this unit's N dead" and "revive N selected dead".
			var unit_dead: int = 0
			for m in (dead_unit as GameUnit).models:
				if not m.is_alive:
					unit_dead += 1
			var sel_dead: Array = []
			for o in selected_objects:
				if is_instance_valid(o) and bool(o.get_meta("deleted", false)):
					sel_dead.append(o)
			context["selection_dead"] = sel_dead
			var dead_items := RadialMenu.create_dead_model_menu(unit_dead, sel_dead.size())
			dead_items.append_array(RadialMenu.reinforcement_items(dead_unit))
			_apply_reinforcement_refusal(dead_unit, dead_items)
			radial_menu.open(screen_position, dead_items, context)
		return

	# An EMBARKED model parked on the tray (NML-105): the only action is disembarking its unit —
	# the exact mirror of the dead-model gate above.
	if bool(first_obj.get_meta("embarked", false)):
		var emb_unit = UnitUtils.get_game_unit(first_obj)
		if emb_unit != null and army_manager != null:
			var emb_ride: GameUnit = emb_unit
			var emb_tr: GameUnit = army_manager.transport_of(emb_ride)
			if emb_tr == null and emb_unit.is_attached():
				var emb_host := emb_unit.get_attached_to() as GameUnit
				if emb_host != null:
					emb_ride = emb_host
					emb_tr = army_manager.transport_of(emb_ride)
			if emb_tr != null:
				context["disembark_unit"] = emb_ride
				var emb_items: Array = RadialMenu.create_embarked_model_menu(
					str(emb_tr.unit_properties.get("name", "transport")), RulesRegistry.system_of_unit(emb_ride))
				_apply_unit_refusals(emb_ride, emb_items)
				_apply_foreign_unit_refusal(emb_ride, emb_items)
				radial_menu.open(screen_position, emb_items, context)
		return

	var game_unit = UnitUtils.get_game_unit(first_obj)

	if game_unit:
		context["game_unit"] = game_unit
		context["selection"] = selected_objects

		# Age of Fantasy: Regiments — a regiment model resolves to its movement-tray
		# block. Tough(1) units use the pooled-wound counter (back-rank casualties,
		# AoF:R v3.5.1 p.9); Tough(X>1) units keep the classic per-model wound
		# tracking, so they fall through to the standard model/unit menu.
		if first_obj.has_meta(RegimentTray.MEMBER_META):
			var tray := RegimentTray.host_tray(first_obj)
			if tray != null and army_manager:
				var regiment: Regiment = tray.get_meta("regiment") if tray.has_meta("regiment") else null
				var toughs: Array = []
				if regiment and regiment.game_unit:
					for m in (regiment.game_unit as GameUnit).models:
						toughs.append(maxi((m as ModelInstance).wounds_max, 1))
				if Regiment.is_pooled_tough1(toughs):
					context["regiment_tray"] = tray
					var readout: Dictionary = army_manager.regiment_wound_readout(tray)
					items = RadialMenu.create_regiment_menu(game_unit, int(readout["remaining"]), int(readout["pool_max"]))
					if _solo_combat_available(game_unit):
						# Regiment trays never passed game_unit here (Cast/Spot/Speed-Feat/Pass stay
						# absent, unchanged) — only auto_ok is new.
						var solo_items := RadialMenu.solo_combat_items(null, _solo_auto_available(game_unit))
						_apply_attack_refusal(game_unit, solo_items)
						for si in range(solo_items.size()):
							items.insert(si, solo_items[si])
					_apply_unit_refusals(game_unit, items)   # this branch opens its own wheel
					_append_second_wind(game_unit, items)
					_apply_foreign_unit_refusal(game_unit, items)
					_apply_not_started_refusal(game_unit, items)
					radial_menu.open(screen_position, items, context)
					return

		# Check if entire unit is selected
		var all_models = UnitUtils.get_all_unit_models(first_obj)
		var is_full_unit = all_models.size() == selected_objects.size()

		for model in all_models:
			if model not in selected_objects:
				is_full_unit = false
				break

		context["is_full_unit"] = is_full_unit

		# For single-model units, use model menu to show wounds option
		# For multi-model units with full selection, use unit menu
		var model_instance = UnitUtils.get_model_instance(first_obj)
		var is_single_model_unit = all_models.size() == 1

		if is_full_unit and not is_single_model_unit:
			# Multi-model unit fully selected - show unit menu
			items = RadialMenu.create_unit_menu(game_unit, _solo_combat_available(game_unit), _solo_auto_available(game_unit), _undo_offered(game_unit),
				_speed_feat_offered(game_unit))
			_append_transport_items(game_unit, context, items)
		elif model_instance:
			# Single model or partial selection - show model menu (includes wounds)
			context["model_instance"] = model_instance
			items = RadialMenu.create_model_menu(model_instance)
			# Solo P8: attacking is a UNIT action — offer Shoot/Fight on ANY selection shape that lands
			# here (single model clicked, partial selection, lone hero), not only the full-unit menu.
			# The resolution always fights with the whole unit + its attached heroes anyway.
			if game_unit != null and _solo_combat_available(game_unit):
				# Pass the unit so the Cast entry appears here too (maintainer 2026-07-22: a LONE
				# caster hero always lands in this model-menu path — Cast was unreachable).
				var solo_items := RadialMenu.solo_combat_items(game_unit, _solo_auto_available(game_unit), _undo_offered(game_unit),
					_speed_feat_offered(game_unit))
				for si in range(solo_items.size()):
					items.insert(si, solo_items[si])
			# Reinforcement reaches the model-menu path too: a DESTROYED carrier has no full-unit
			# selection left, only its parked casualties — and that is exactly when the rule fires.
			if game_unit != null:
				items.append_array(RadialMenu.reinforcement_items(game_unit))
			_append_transport_items(game_unit, context, items)
		_apply_attack_refusal(game_unit, items)
		_append_second_wind(game_unit, items)
		_apply_unit_refusals(game_unit, items)
		_apply_foreign_unit_refusal(game_unit, items)
		_apply_not_started_refusal(game_unit, items)
	elif UnitUtils.is_terrain(first_obj):
		context["terrain"] = first_obj
		items = RadialMenu.create_terrain_menu()
	else:
		# Generic object - minimal menu
		items.append(RadialMenu.RadialMenuItem.new("delete", "Delete", "🗑️"))
		context["object"] = first_obj

	if not items.is_empty():
		radial_menu.open(screen_position, items, context)


func _apply_attack_refusal(unit: GameUnit, items: Array) -> void:
	for item in items:
		if item.id in ["solo_shoot", "solo_fight", "solo_auto_charge"]:
			var reason := CoreActivation.attack_refusal(get_node("/root/Main"), unit, item.id != "solo_shoot")
			if not reason.is_empty():
				item.enabled = false
				item.tooltip = reason


## Solo (acceptance 0.3.16): NACHTMAHR plays its own units, so its wheel offers no Activate, no Remove, no Frontage and, once the
## battle runs, no way into or out of a transport. The entries stay in place, greyed, with the reason as their tooltip; the Activated chip on the unit card still corrects the marker.
func _apply_unit_refusals(unit: GameUnit, items: Array) -> void:
	_apply_reinforcement_refusal(unit, items)
	if unit != null and army_manager != null and army_manager.regiments.has(unit.unit_id) and not _may_retire_regiment(unit):
		for item in items:
			if item.id == "delete_unit":
				item.enabled = false
				item.tooltip = "Only the owner can remove this regiment."
	if unit == null or not _is_ai_unit(unit):
		return
	var by_hand := HandWounds.is_open(get_node_or_null("/root/Main"), unit)
	for item in items:
		if item.id == "toggle_activate":
			item.enabled = false
			item.tooltip = AI_UNIT_ACTIVATE_REFUSAL
		elif item.id == "delete_unit" or (item.id == "delete_model" and not by_hand):
			item.enabled = false
			item.tooltip = AI_UNIT_REMOVE_REFUSAL
		elif item.id == "regiment_frontage":
			item.enabled = false
			item.tooltip = AI_UNIT_FRONTAGE_REFUSAL
		elif _computers_passenger(unit) and (item.id in ["disembark", "stay_embarked"] or item.id.begins_with("embark_")
				or item.id.begins_with("unload_cargo_")):
			item.enabled = false
			item.tooltip = AI_UNIT_TRANSPORT_REFUSAL


## Solo, outside a numbered room: the player never withdraws the computer's unit for Reinforcement, and no target leaves
## while the computer is playing (it would vanish in the computer's attack). The entry stays greyed with the reason.
func _apply_reinforcement_refusal(unit: GameUnit, items: Array) -> void:
	if unit == null:
		return
	var main_node := get_node_or_null("/root/Main")
	var ai_unit := _is_ai_unit(unit)
	var computer_plays: bool = main_node != null and bool(main_node.get("_solo_ai_busy"))
	if not ai_unit and not computer_plays:
		return
	var reason: String = AI_UNIT_REINFORCE_REFUSAL if ai_unit else ActionReservation.COMPUTER_PLAYS
	for item in items:
		if item.id == "reinforce" or item.id.begins_with("reinforce_unit_"):
			item.enabled = false
			item.tooltip = reason


## Online, only the unit's own seat may start, end or mark its activation. The entries stay in
## place, greyed with the same reason the transport gate uses; taking a mark back stays open.
func _apply_foreign_unit_refusal(unit: GameUnit, items: Array) -> void:
	if unit == null or not _foreign_activation_refused(unit):
		return
	var reason := _foreign_activation_reason(unit)
	var marking := not CoreActivation.acting(unit).is_activated
	for item in items:
		if item.id == "toggle_activate":
			if marking:
				item.enabled = false
				item.tooltip = reason
		elif item.id in ["solo_shoot", "solo_fight", "solo_auto_charge", "solo_auto_advance", "solo_auto_rush",
				"solo_cast", "solo_spot", "solo_speed_feat", "solo_pass", "solo_second_wind",
				"disembark", "stay_embarked"] or item.id.begins_with("embark_") or item.id.begins_with("unload_cargo_"):
			item.enabled = false
			item.tooltip = reason


## Online, during deployment the battle is not running yet: every activation verb is greyed with the reason.
func _apply_not_started_refusal(unit: GameUnit, items: Array) -> void:
	if unit == null or not _battle_not_started_refused():
		return
	var reason := str(get_node("/root/Main").call("_battle_not_started_reason"))
	var marking := not CoreActivation.acting(unit).is_activated
	for item in items:
		if item.id == "toggle_activate":
			if marking:
				item.enabled = false
				item.tooltip = reason
		elif item.id in ["solo_shoot", "solo_fight", "solo_auto_charge", "solo_auto_advance", "solo_auto_rush",
				"solo_cast", "solo_spot", "solo_speed_feat", "solo_pass", "solo_second_wind"]:
			item.enabled = false
			item.tooltip = reason


func _battle_not_started_refused() -> bool:
	var main_node := get_node_or_null("/root/Main")
	return main_node != null and main_node.has_method("_online_deployment_running") \
		and bool(main_node.call("_online_deployment_running"))


func _refuse_not_started_activation() -> bool:
	var main_node := get_node_or_null("/root/Main")
	return main_node != null and main_node.has_method("_refuse_not_started_activation") \
		and bool(main_node.call("_refuse_not_started_activation"))


## Acceptance 0.3.16: the doors past the wheel (the B key's re-form, the Delete key) refuse a unit NACHTMAHR plays as the
## wheel greys it: `objs` without the computer units' models and trays; the first refused unit says why once (log, toast).
func drop_computer_units(objs: Array, refusal: String) -> Array:
	var out: Array = []
	var refused: GameUnit = null
	for obj in objs:
		var unit: GameUnit = null
		if obj is RegimentTray and obj.has_meta("regiment"):
			unit = (obj.get_meta("regiment") as Regiment).game_unit
		elif obj is Node3D and is_instance_valid(obj):
			unit = UnitUtils.get_game_unit(obj)
		if unit != null and _is_ai_unit(unit):
			refused = unit if refused == null else refused
		else:
			out.append(obj)
	var main_node := get_node_or_null("/root/Main")
	if refused != null and main_node != null:
		var text := "%s: %s" % [refused.get_name(), refusal]
		main_node._log_rule_event(BattleLog.Category.GENERAL, text)
		main_node._show_toast(text)
	return out


## Closes the radial menu.
func close_menu() -> void:
	if radial_menu and radial_menu.is_open():
		radial_menu.close()


func close_dialogs() -> void:
	for dialog: Control in [wounds_dialog, casts_dialog, marker_dialog]:
		if dialog != null and dialog.visible:
			dialog.close()


## Checks if the menu is currently open.
func is_menu_open() -> bool:
	return radial_menu and radial_menu.is_open()


# ===== Action Handlers =====

func _on_action_selected(action_id: String, context: Dictionary) -> void:
	if match_finished.call():
		return
	if _wounded_by(action_id, context).any(_wounds_refused):
		return
	# Objective owner actions are dynamic ("set_owner_<player_id>").
	if action_id.begins_with("set_owner_"):
		_set_objective_owner(context, action_id)
		return

	# Return-destroyed-unit actions from the army-tray menu are dynamic ("return_unit_<unit_id>").
	if action_id.begins_with("return_unit_"):
		_return_destroyed_unit(action_id.trim_prefix("return_unit_"))
		return

	# Reinforcement of a destroyed carrier from the army tray ("reinforce_unit_<unit_id>").
	if action_id.begins_with("reinforce_unit_"):
		var reinforce_unit = army_manager.get_game_unit_by_id(action_id.trim_prefix("reinforce_unit_")) if army_manager != null else null
		if reinforce_unit != null:
			ActionReservation.reinforcement(get_node("/root/Main"), reinforce_unit, _begin_reinforcement.bind({"game_unit": reinforce_unit}))
		return

	# Transport unload entries are dynamic too ("unload_cargo_<index>", NML-105).
	if action_id.begins_with("unload_cargo_"):
		var cargo_list: Array = context.get("cargo_units", [])
		var ci := int(action_id.trim_prefix("unload_cargo_"))
		if ci >= 0 and ci < cargo_list.size():
			if not _refuse_computers_passenger(cargo_list[ci]) and await _solo_activation_rules(cargo_list[ci] as GameUnit, "unload"):   # the CARGO's activation (step 62)
				_begin_disembark_ghost(cargo_list[ci] as GameUnit)
		return

	# Embark entries are per-TRANSPORT ("embark_<index>") — with several reachable transports
	# the player picks the vehicle, mirroring the per-cargo unload list (maintainer find).
	if action_id.begins_with("embark_"):
		var embark_list: Array = context.get("embark_targets", [])
		var ei := int(action_id.trim_prefix("embark_"))
		if ei >= 0 and ei < embark_list.size():
			context["embark_target"] = embark_list[ei]
			var boarding := CoreActivation.acting(_get_game_unit_from_context(context))
			if not _refuse_computers_passenger(boarding) and await _solo_activation_rules(boarding):
				_embark_unit(context)
		return

	match action_id:
		"solo_shoot":
			_solo_begin_targeting(context, false)
		"solo_fight":
			_solo_begin_targeting(context, true)
		"solo_auto_charge":
			_solo_begin_auto(context, AiDecision.Action.CHARGE)
		"solo_auto_advance":
			_solo_begin_auto(context, AiDecision.Action.ADVANCE)
		"solo_auto_rush":
			_solo_begin_auto(context, AiDecision.Action.RUSH)
		"solo_cast":
			_solo_begin_cast(context)
		"solo_spot":
			_solo_begin_spot(context)
		"solo_pass":
			_solo_begin_pass(context)
		"solo_second_wind":   # offered by Main only, so Main is there; `restart` judges the unit
			get_node("/root/Main").solo_begin_second_wind(context.get("game_unit") as GameUnit)
		"solo_speed_feat":
			_solo_spend_speed_feat(context)
		"reinforce":
			ActionReservation.reinforcement(get_node("/root/Main"), _get_game_unit_from_context(context), _begin_reinforcement.bind(context))
		"select_unit":
			_select_entire_unit(context)
		"wounds":
			_open_wounds_dialog(context)
		"casts":
			_open_casts_dialog(context)
		"add_marker":
			_open_marker_dialog(context)
		"toggle_activate":
			_toggle_activation(context)
		"toggle_fatigued":
			_toggle_fatigued(context, true)
		"toggle_shaken":
			_toggle_shaken(context, true)
		"regiment_wounds":
			_open_regiment_wounds_dialog(context)
		"regiment_frontage":
			_regiment_frontage(context)
		"delete_model":
			_delete_model(context)
		"revive_fallen":
			_revive_fallen(context)
		"revive_dead":
			_revive_dead(context)
		"revive_unit_dead":
			_revive_unit_dead(context)
		"revive_selected":
			_revive_selected_dead(context)
		"disembark":
			var rider := context.get("disembark_unit") as GameUnit
			if not _refuse_computers_passenger(rider) and await _solo_activation_rules(rider, "disembark"):
				if RegimentExitTable.is_block(army_manager, rider):   # a block is placed as a whole, from this menu too
					_begin_disembark_ghost(rider)
				else:
					_disembark_unit(rider)
		"stay_embarked":
			_stay_embarked(context.get("disembark_unit") as GameUnit)
		"delete_unit":
			_delete_unit(context)
		"delete_terrain":
			_delete_terrain(context)
		"delete":
			_delete_generic(context)


## Builds the flat objective-capture ring: Neutral plus one item per active
## player (army slot). Player count caps cleanly at the defined PLAYER_COLORS.
func _create_objective_menu() -> Array[RadialMenu.RadialMenuItem]:
	var items: Array[RadialMenu.RadialMenuItem] = []
	items.append(RadialMenu.RadialMenuItem.new("set_owner_0", "Neutral", "N", true, "Set objective to neutral (gold)"))

	for pid in _active_player_ids():
		var pname: String = PLAYER_COLOR_NAMES.get(pid, "Player %d" % pid)
		items.append(RadialMenu.RadialMenuItem.new(
			"set_owner_%d" % pid, pname, str(pid), true, "Captured by %s" % pname))

	return items


## Distinct, sorted player ids (> 0) that currently have units on the table. Unions the
## imported-armies dict with the live game_units, because `armies` is only populated on the
## LOCAL import path — on a joined or RECONNECTED peer it is empty, which used to leave the
## objective-capture menu with no players to seize for (issue #70). game_units is restored on
## every load / state-sync / reconnect, so it is the reliable source of player ownership.
func _active_player_ids() -> Array[int]:
	var ids := {}
	if army_manager:
		for pid in army_manager.armies.keys():
			if int(pid) > 0:
				ids[int(pid)] = true
		for gu in army_manager.game_units.values():
			var unit := gu as GameUnit
			if unit == null:
				continue
			var pid := int(unit.unit_properties.get("player_id", 0))
			if pid > 0:
				ids[pid] = true
	var sorted_ids: Array[int] = []
	for k in ids.keys():
		sorted_ids.append(int(k))
	sorted_ids.sort()
	return sorted_ids


## Sets the owner of the objective in the context, recolors it, and syncs it.
func _set_objective_owner(context: Dictionary, action_id: String) -> void:
	var owner_id := int(action_id.substr("set_owner_".length()))
	var spot: Variant = context.get("objective_spot")
	if spot is Vector3 and terrain_overlay and terrain_overlay.has_method("objective_index_near"):
		if network_manager != null and network_manager.is_multiplayer_active() and not network_manager.is_host:
			network_manager.send_command("objective_capture", {"spot": [(spot as Vector3).x, (spot as Vector3).y, (spot as Vector3).z], "owner": owner_id}, 1)
			return
		var resolved: int = terrain_overlay.objective_index_near(terrain_overlay.get_objectives(), spot as Vector3)
		if resolved >= 0:
			terrain_overlay.set_objective_owner(resolved, owner_id)
			if network_manager:
				network_manager.broadcast_objective_owner(resolved, owner_id)
		return

	var index: int = context.get("objective_index", -1)
	if index < 0:
		return

	if terrain_overlay and terrain_overlay.has_method("set_objective_owner"):
		terrain_overlay.set_objective_owner(index, owner_id)

	if network_manager:
		network_manager.broadcast_objective_owner(index, owner_id)


func _select_entire_unit(context: Dictionary) -> void:
	var game_unit = context.get("game_unit") as GameUnit
	if not game_unit:
		return

	if object_manager and object_manager.has_method("select_objects"):
		var all_models = []
		for model in game_unit.models:
			if model.node and is_instance_valid(model.node):
				all_models.append(model.node)
		object_manager.select_objects(all_models)


func _open_wounds_dialog(context: Dictionary) -> void:
	var model = context.get("model_instance") as ModelInstance
	if not model:
		return
	_wounds_edit_model = model
	_wounds_edit_from = model.wounds_current
	_wounds_dialog_unit = model.unit as GameUnit if model.unit is GameUnit else null

	if wounds_dialog:
		wounds_dialog.open(model)
	else:
		push_warning("Wounds dialog not available")


func _open_casts_dialog(context: Dictionary) -> void:
	var game_unit = context.get("game_unit") as GameUnit
	if not game_unit:
		# Try to get unit from model
		var model = context.get("model_instance") as ModelInstance
		if model and model.unit and model.unit is GameUnit:
			game_unit = model.unit as GameUnit

	if not game_unit:
		return

	if casts_dialog:
		casts_dialog.open(game_unit)
	else:
		push_warning("Casts dialog not available")


func _open_marker_dialog(context: Dictionary) -> void:
	if not marker_dialog:
		push_warning("Marker dialog not available")
		return

	var game_unit = context.get("game_unit") as GameUnit
	var model = context.get("model_instance") as ModelInstance

	if model:
		marker_dialog.open_for_model(model)
	elif game_unit:
		marker_dialog.open_for_unit(game_unit)


func _toggle_activation(context: Dictionary, marker_correction := false) -> void:
	if match_finished.call():
		return
	var game_unit := CoreActivation.acting(context.get("game_unit") as GameUnit)
	if not game_unit:
		return

	var coordinating := false
	var ended := false   # one-core P3 step 52c: this press ended an activation (a round end below refreshes the flag)
	if game_unit.is_activated:
		var table := get_node_or_null("/root/Main")
		if table != null and table.has_method("coordinate_is_asked") and table.coordinate_is_asked(game_unit):
			return
		# Same asymmetry the deployment gate's undo had: activate() also marks every attached hero, so
		# clearing only the host's flag left a joined hero spent after the player un-toggled.
		game_unit.deactivate()
		_update_activated_markers(game_unit)
		unit_deactivated.emit(game_unit)
	else:
		var main_node := get_node_or_null("/root/Main")
		# A computer unit has no human Start session. Only the explicit marker may mark it spent.
		if not marker_correction and _is_ai_unit(game_unit):
			var reason := AI_UNIT_ACTIVATE_REFUSAL
			main_node.hotseat_log_refusal(reason)
			main_node._solo_show_toast(reason)
			return
		if _refuse_foreign_activation(game_unit):
			return
		if _refuse_not_started_activation():
			return
		# Step 2.T2a: on a hotseat Automatic table only the side on turn may activate.
		var slot: int = int(game_unit.unit_properties.get("player_id", 1))
		if main_node != null and main_node.has_method("hotseat_turn_refusal"):
			var refusal: String = main_node.call("hotseat_turn_refusal", slot)
			if refusal != "":
				main_node.call("hotseat_log_refusal", refusal)
				return
		# One-core P3 step 29 (O9): with the flag on, "Activate" STARTS a lifecycle unit's activation and nothing else
		# happens here (true = handled); with a session open it answers false, so this same branch ENDS the activation.
		if main_node != null and main_node.has_method("core_activation_start") \
				and await main_node.call("core_activation_start", game_unit):
			return
		# One-core P3 step 69b: EVERY door that ends a core unit's activation (the card's End, the "Activated" chip, the radial
		# toggle) asks the core first - the walked path's Dangerous test; true = the core refused, the activation stays open.
		if main_node != null and main_node.has_method("core_activation_end"):
			var was_shaken: bool = game_unit.is_shaken
			if await main_node.call("core_activation_end", game_unit):
				return
			# Report the recovery only when ending the activation actually cleared the marker.
			if was_shaken and not game_unit.is_shaken:
				main_node._log_rule_event(BattleLog.Category.GENERAL,
					"%s spends its activation idle — recovers from Shaken" % game_unit.get_name())
		if main_node != null and main_node.has_method("table_warn_at_end"):
			main_node.call("table_warn_at_end", game_unit)   # warn and allow (29.11.): End names a rule the unit broke
		# The manual toggle is the catch-all activation door (free dragging has none) — the
		# activation-triggered rules get their shot before the unit counts as spent.
		if not CoreActivation.session_open(game_unit.unit_id):   # an open activation had them at its Start
			await _solo_activation_rules(game_unit)
		game_unit.activate(1)
		ended = true
		activation_committed.emit(game_unit)
		coordinating = await _finish_table_activation(main_node, game_unit, slot)
		if coordinating and not game_unit.is_activated:
			return   # the round ended first: nothing of this End reaches the new round
		_update_activated_markers(game_unit)
		unit_activated.emit(game_unit)

	# Broadcast activation change to remote peers
	if network_manager and not coordinating:
		network_manager.broadcast_unit_activation(game_unit)
	# One-core P3 step 50: the digest check of an ended core activation follows the activation fact (flag on, rooms only).
	var main_tail := get_node_or_null("/root/Main")
	if not coordinating and main_tail != null and main_tail.has_method("core_activation_ended"):
		main_tail.call("core_activation_ended", game_unit, ended)


## End and transport moves both settle withdrawal before offering a follow-up.
## A pending Coordinate choice owns the handover and the activation broadcast. True: the caller hands over nothing.
func _finish_table_activation(main_node: Node, unit: GameUnit, slot: int) -> bool:
	if main_node == null:
		return false
	if main_node.has_method("hotseat_offer_ambush_redeploy"):
		await main_node.call("hotseat_offer_ambush_redeploy", unit)
		if not unit.is_activated:   # the round moved on under the question and cleared the activation
			return true
	if main_node.has_method("hotseat_offer_coordinate") and main_node.hotseat_offer_coordinate(unit):
		return true
	if main_node.has_method("hotseat_record_activation"):
		await main_node.call("hotseat_record_activation", slot)
	return false


## Step 2.T2a-ext: the manual Shaken/Fatigued toggles obey the same off-turn gate as Activate. On a
## hotseat Automatic table (no AI seat) a unit whose owner is not the side on turn may not be marked or
## cleared by hand; hotseat_turn_refusal already returns "" on every other table. Engine callers pass
## manual=false, so the rules keep writing markers on either side.
func _hotseat_manual_toggle_refused(game_unit: GameUnit) -> bool:
	var main_node := get_node_or_null("/root/Main")
	if main_node == null or not main_node.has_method("hotseat_turn_refusal"):
		return false
	var slot: int = int(game_unit.unit_properties.get("player_id", 1))
	var refusal: String = main_node.call("hotseat_turn_refusal", slot)
	if refusal == "":
		return false
	main_node.call("hotseat_log_refusal", refusal)
	return true


func _toggle_fatigued(context: Dictionary, manual: bool = false) -> void:
	var game_unit = _get_game_unit_from_context(context)
	if not game_unit:
		return
	if manual and _hotseat_manual_toggle_refused(game_unit):
		return

	var on: bool = not game_unit.is_fatigued
	for member: GameUnit in _marked_by(game_unit, manual):
		member.is_fatigued = on
		_update_fatigued_markers(member)
		# Broadcast fatigued change to remote peers
		if network_manager:
			network_manager.broadcast_unit_marker(member, "FatiguedMarker", on)
	if manual:
		_log_manual_toggle(CoreActivation.acting(game_unit), "Fatigued", on)
		state_marked_by_hand.emit()


func _toggle_shaken(context: Dictionary, manual: bool = false) -> void:
	var game_unit = _get_game_unit_from_context(context)
	if not game_unit:
		return
	if manual and _hotseat_manual_toggle_refused(game_unit):
		return

	var on: bool = not game_unit.is_shaken
	for member: GameUnit in _marked_by(game_unit, manual):
		member.is_shaken = on
		_update_shaken_markers(member)
		# Broadcast shaken change to remote peers
		if network_manager:
			network_manager.broadcast_unit_marker(member, "ShakenMarker", on)
	if manual:
		_log_manual_toggle(CoreActivation.acting(game_unit), "Shaken", on)
		state_marked_by_hand.emit()


## A mark set by hand is the whole unit's, a joined Hero with it (it is Shaken and Fatigued with its unit); the rules mark each member.
func _marked_by(unit: GameUnit, manual: bool) -> Array:
	var whole := CoreActivation.acting(unit)
	return [whole] + whole.get_attached_heroes() if manual else [unit]


## Plan 2.8: in an Automatic game one "Manual: ..." line via the channel owner's _log_rule_event (main).
func _log_manual_correction(text: String) -> void:
	if army_manager == null or army_manager.rules_automation != RulesAutomation.Level.AUTOMATIC:
		return
	var n: Node = self
	while n != null and not n.has_method("_log_rule_event"):
		n = n.get_parent()
	if n == null:
		n = get_node_or_null("/root/Main")
	if n != null and n.has_method("_log_rule_event"):
		n._log_rule_event(BattleLog.Category.GENERAL, "Manual: " + text, false)


func _log_manual_toggle(game_unit: GameUnit, status: String, on: bool) -> void:
	var pid: int = int(game_unit.unit_properties.get("player_id", 1))
	_log_manual_correction("P%d %s %s %s" % [pid, "marks" if on else "clears", game_unit.get_name(), status])


func _log_manual_revive(game_unit: GameUnit, scope: String) -> void:
	var pid: int = int(game_unit.unit_properties.get("player_id", 1))
	_log_manual_correction("P%d revives %s%s" % [pid, scope, game_unit.get_name()])
	var main_node := get_node_or_null("/root/Main")
	if main_node != null and main_node.has_method("reinforcement_taken_back"):
		main_node.reinforcement_taken_back(game_unit)


## Helper to get GameUnit from context (supports both unit and model selection)
## Solo (goal 001 P8): Shoot/Fight appear on a unit's menu when a Solo-AI opponent exists and the unit
## is NOT the AI's own — main owns the targeting mode + resolution.
## A spent Second Wind carrier gets its "Second Wind" entry wherever the table says it may be offered.
func _append_second_wind(game_unit: GameUnit, items: Array) -> void:
	var table := get_node_or_null("/root/Main")
	if table != null and game_unit != null and table.has_method("second_wind_offered") and table.second_wind_offered(game_unit):
		items.append(RadialMenu.second_wind_item())


func _solo_combat_available(game_unit: GameUnit) -> bool:
	var main_node := get_node_or_null("/root/Main")
	if main_node == null or game_unit == null:
		return false
	return bool(main_node.call("solo_combat_available", game_unit)) if main_node.has_method("solo_combat_available") else false


## One-core release: the unit's activation has the explicit Cancel (it is a lifecycle unit of this table), so its
## Speed Feat tooltip may say the spend can be undone until the first die. False with the kill switch on.
func _undo_offered(game_unit: GameUnit) -> bool:
	var main_node := get_node_or_null("/root/Main")
	return main_node != null and game_unit != null and CoreActivation.is_lifecycle_unit(main_node, game_unit)


## D22: the wheel's Speed Feat entry — the core holds the unit's one feat open for the player.
func _speed_feat_offered(game_unit: GameUnit) -> bool:
	var main_node := get_node_or_null("/root/Main")
	return main_node != null and main_node.has_method("solo_speed_feat_open") and main_node.solo_speed_feat_open(CoreActivation.acting(game_unit))


## Radial gate for the engine-executed verbs (Charge / Advance & Shoot / Rush) — delegates to
## main.solo_auto_available (GraphicsSettings.auto_action_verbs plus solo_auto_eligible: solo after
## Activate, co-op and agreed online Automatic rooms for own units, and hotseat Automatic tables on turn).
func _solo_auto_available(game_unit: GameUnit) -> bool:
	var main_node := get_node_or_null("/root/Main")
	if main_node == null or game_unit == null:
		return false
	if SoloController.auto_move_spent(main_node, game_unit):
		return false
	return bool(main_node.call("solo_auto_available", game_unit)) if main_node.has_method("solo_auto_available") else false


## PRE-hook for activation-triggered solo rules (Reanimation): the doors that START a unit's
## activation without going through main's own combat entries — the manual activation toggle and the
## transport embark/disembark actions — announce the activation here first, through main's ONE door
## (begin_activation, D23), so whichever door opens first completes its rule choices before movement
## or activation proceeds. One-core P3 step 62: false when main refuses the door first (a lifecycle unit whose
## activation is not open, O14 (1b)); the caller stops and nothing is spent. Step 68 (O16): a non-empty `commit` (the
## doors that take a unit out of its transport) commits the unit's open activation BEFORE begin_activation runs, so what
## runs inside it (Spawn, Reanimation) is past Cancel too.
func _solo_activation_rules(unit: GameUnit, commit := "") -> bool:
	if unit == null:
		return true
	if _refuse_foreign_activation(unit):
		return false
	var main_node := get_node_or_null("/root/Main")
	if main_node != null and main_node.has_method("core_door_refused") and main_node.call("core_door_refused", unit):
		return false
	if commit != "":
		if RegimentExitTable.no_room(main_node, unit, army_manager.transport_of(unit)):   # it stays aboard: nothing begins, nothing is spent
			return false
		CoreActivation.note_commit(main_node, unit, commit)   # one-core P3 step 68 (O16): the unit leaves its transport - Cancel is gone
	if main_node != null and main_node.has_method("begin_activation"):
		var start := {}
		await main_node.call("begin_activation", unit, start)
		return not start.has("cut")
	return true


func _solo_begin_targeting(context: Dictionary, melee: bool) -> void:
	var unit := _get_game_unit_from_context(context)
	var main_node := get_node_or_null("/root/Main")
	if unit != null and main_node != null and main_node.has_method("solo_begin_targeting"):
		main_node.call("solo_begin_targeting", unit, melee)


func _solo_begin_auto(context: Dictionary, verb: int) -> void:
	var unit := _get_game_unit_from_context(context)
	var main_node := get_node_or_null("/root/Main")
	if unit != null and main_node != null and main_node.has_method("solo_begin_auto"):
		main_node.call("solo_begin_auto", unit, verb)


func _solo_begin_cast(context: Dictionary) -> void:
	var unit := _get_game_unit_from_context(context)
	var main_node := get_node_or_null("/root/Main")
	if unit != null and main_node != null and main_node.has_method("solo_begin_cast"):
		main_node.call("solo_begin_cast", unit)


func _solo_begin_spot(context: Dictionary) -> void:
	var unit := _get_game_unit_from_context(context)
	var main_node := get_node_or_null("/root/Main")
	if unit != null and main_node != null and main_node.has_method("solo_begin_spot"):
		main_node.call("solo_begin_spot", unit)


## D22 (NML-984): the once-per-game Speed Feat — main owns the spend (flag, move bonus, log line, rings). An aura hands it to the
## joined Hero too: one spend for the whole unit.
func _solo_spend_speed_feat(context: Dictionary) -> void:
	var unit := CoreActivation.acting(_get_game_unit_from_context(context))
	var main_node := get_node_or_null("/root/Main")
	if unit != null and main_node != null and main_node.has_method("solo_spend_speed_feat"):
		main_node.call("solo_spend_speed_feat", unit)


## Reinforcement (army-book v3.5.3): the owner takes the unit off the table as destroyed and is
## promised a fresh copy next round. main owns the whole step — the refusal reason, the casualty
## seam and the arrival beat all live there.
func _begin_reinforcement(context: Dictionary) -> void:
	var unit := _get_game_unit_from_context(context)
	var main_node := get_node_or_null("/root/Main")
	if unit != null and main_node != null and main_node.has_method("solo_begin_reinforcement"):
		await main_node.call("solo_begin_reinforcement", unit)


## Delayed Action / "Pass Turn" (wave 5). Deliberately NOT routed through _toggle_activation: a pass
## must leave the unit un-activated ("may still be activated later"), so main owns the whole step.
func _solo_begin_pass(context: Dictionary) -> void:
	var unit := _get_game_unit_from_context(context)
	var main_node := get_node_or_null("/root/Main")
	if unit != null and main_node != null and main_node.has_method("solo_begin_pass"):
		main_node.call("solo_begin_pass", unit)


func _get_game_unit_from_context(context: Dictionary) -> GameUnit:
	var game_unit = context.get("game_unit") as GameUnit
	if game_unit:
		return game_unit

	# Try to get from model
	var model = context.get("model_instance") as ModelInstance
	if model and model.unit and model.unit is GameUnit:
		return model.unit as GameUnit

	return null


## Deletes (hides) a set of selected objects as one undoable action.
##
## Unit models use casualty semantics (is_alive=false, wounds=0, hidden) and sync
## to peers via NetworkManager.broadcast_model_wounds(). Plain nodes (custom minis
## / terrain) are hidden locally only — matching the existing, non-networked
## generic/terrain delete. Nothing is freed, so the whole batch stays undoable.
func delete_objects(objects: Array) -> void:
	if objects.is_empty():
		return
	if objects.any(func(o: Variant) -> bool: return is_instance_valid(o) and UnitUtils.get_game_unit(o as Node3D) != null \
			and _wounds_refused(UnitUtils.get_game_unit(o as Node3D))):
		return

	var park_targets: Array = []   # loose OPR unit models → parked on the tray (J1)
	var nodes: Array[Node3D] = []  # non-unit objects (terrain, props, tokens) → hard delete

	for obj in objects:
		if not (obj is Node3D) or not is_instance_valid(obj):
			continue
		# Age of Fantasy: Regiments — a selected tray deletes the WHOLE unit (mirrors
		# the radial menu's "Delete" action); individual regiment models are never
		# deleted on their own (casualties come from the back via the wound counter,
		# AoF:R v3.5.1 p.9). Skip member models; expand trays to their unit.
		if obj is RegimentTray:
			_delete_whole_regiment(obj as RegimentTray)
			continue
		if obj.has_meta(RegimentTray.MEMBER_META):
			continue
		var model: ModelInstance = UnitUtils.get_model_instance(obj)
		var game_unit: GameUnit = UnitUtils.get_game_unit(obj)
		if model != null and game_unit != null:
			park_targets.append({"model": model, "unit": game_unit})
		else:
			nodes.append(obj)

	# J1: the Delete key parks loose OPR unit models exactly like the radial "Remove" (grey-out, tray
	# slot, death-spot stain, MP broadcast). Recovery is via right-click Revive — the park IS the
	# recoverable state, consistent with radial Remove (there is no separate Ctrl+Z for parked models).
	for t in park_targets:
		_kill_loose_to_tray(t["model"] as ModelInstance, t["unit"] as GameUnit)

	if nodes.is_empty():
		return

	# Non-unit objects keep the hard delete + Ctrl+Z undo. DeleteAction.redo() performs the initial
	# deletion (hide + broadcast), so the deletion logic lives in exactly one place.
	var del_peer: int = network_manager.get_my_peer_id() if network_manager else 0
	var no_models: Array[ModelInstance] = []
	var no_wounds: Array[int] = []
	var no_alive: Array[bool] = []
	var action := UndoManager.DeleteAction.new(no_models, no_wounds, no_alive, nodes, network_manager, del_peer)
	action.redo()

	if undo_manager:
		undo_manager.push(action)
	objects_deleted.emit(nodes)


func _may_retire_regiment(unit: GameUnit) -> bool:
	if network_manager == null or not network_manager.is_multiplayer_active():
		return true
	var owner := int(unit.unit_properties.get("player_id", 0))
	return owner > 0 and owner == network_manager.get_my_player_slot()


## The Delete key and radial Remove both retire only the host and its tray.
func _delete_whole_regiment(tray: RegimentTray) -> void:
	var regiment: Regiment = tray.get_meta("regiment") if tray.has_meta("regiment") else null
	var game_unit: GameUnit = regiment.game_unit if regiment else null
	if game_unit == null:
		tray.queue_free()
		return
	if not _may_retire_regiment(game_unit):
		return
	for model in game_unit.models:
		model.is_alive = false
		model.wounds_current = 0
		if is_instance_valid(model.node):
			if object_manager:
				object_manager.deselect_object(model.node)
			model.node.queue_free()
	unit_deleted.emit(game_unit)
	if army_manager:
		army_manager.retire_regiment(game_unit)
	else:
		tray.release_absent_members()
		tray.queue_free()
	if network_manager:
		network_manager.broadcast_unit_delete(game_unit)


func _delete_model(context: Dictionary) -> void:
	var model = context.get("model_instance") as ModelInstance
	if not model or not model.node:
		return
	# "Remove" a killed model → it does NOT vanish: a LOOSE army model is parked (desaturated) on
	# its owner's tray, revivable by right-click. Non-model objects (terrain, rulers) still delete.
	# Applies to the whole current selection; falls back to the single clicked model.
	var targets: Array = _current_selection.duplicate() if not _current_selection.is_empty() else [model.node]
	var to_delete: Array = []
	for node in targets:
		var mi := UnitUtils.get_model_instance(node) if node != null else null
		var gu := UnitUtils.get_game_unit(node) if node != null else null
		if mi != null and gu != null and not node.has_meta(RegimentTray.MEMBER_META):
			_kill_loose_to_tray(mi, gu)
		else:
			to_delete.append(node)
	if not to_delete.is_empty():
		delete_objects(to_delete)
	if object_manager and object_manager.has_method("deselect_all"):
		object_manager.deselect_all()


## Mark a loose model dead and park it (desaturated) on its owner's army tray — the shared path for
## both "Remove" and a Wounds-dialog kill. Revive brings it back (right-click on the tray model).
func _kill_loose_to_tray(model: ModelInstance, game_unit: GameUnit) -> void:
	model.is_alive = false
	model.wounds_current = 0
	HandWounds.note_removed(get_node_or_null("/root/Main"), game_unit)
	var pid: int = int(game_unit.unit_properties.get("player_id", 1))
	if army_manager != null:
		army_manager.set_loose_model_dead(model.node, pid, true, game_unit.unit_id)
	# Token cleanup on park now runs off the set_loose_model_dead choke-point signal (J9).
	# (No _reform_regiment_for_model here — this path only runs for LOOSE models; it would be a no-op.)
	model_deleted.emit(model)
	if network_manager:
		network_manager.broadcast_model_wounds(model)
	_end_fallen_units_activation.call_deferred(game_unit)


func _delete_unit(context: Dictionary) -> void:
	var game_unit = context.get("game_unit") as GameUnit
	if not game_unit:
		return
	var tray := RegimentTray.host_tray(game_unit.models[0].node) if not game_unit.models.is_empty() else null
	if tray != null and not _may_retire_regiment(game_unit):
		return

	# NML-105: deleting a LOADED transport is table admin, not rules destruction — the cargo
	# disembarks cleanly first (no Shaken, no test), so no unit ever vanishes inside a wreck.
	if army_manager != null and army_manager.transport_capacity(game_unit) > 0:
		for cu in army_manager.cargo_units(game_unit):
			if army_manager.set_unit_embarked(cu as GameUnit, null, false):
				# Before the transport's own end is told: the other table would take it for destroyed with its cargo aboard.
				SoloController.tell_embarked(network_manager, cu as GameUnit, game_unit, false)
				_travel_transport_log("%s is unloaded (transport removed from the table)" % str((cu as GameUnit).unit_properties.get("name", "unit")))

	# A LOOSE unit is not destroyed permanently: every model is parked (desaturated) on the tray,
	# revivable as a whole by right-clicking any of them. A regiment keeps the old permanent delete.
	if tray != null:
		_delete_whole_regiment(tray)
		return
	for model in game_unit.models:
		if is_instance_valid(model.node):
			_kill_loose_to_tray(model, game_unit)


func _delete_terrain(context: Dictionary) -> void:
	var terrain = context.get("terrain") as Node3D
	if terrain:
		_delete_plain_object(terrain)


## Radial Delete on a non-unit object runs the SAME path as the Delete key (undoable, hidden not freed,
## visibility broadcast to the other table) — a bare queue_free() left no undo entry and vanished on one screen.
func _delete_plain_object(obj: Node3D) -> void:
	delete_objects([obj])
	if object_manager and object_manager.has_method("deselect_all"):
		object_manager.deselect_all()


func _delete_generic(context: Dictionary) -> void:
	var obj = context.get("object") as Node3D
	if obj:
		_delete_plain_object(obj)


## Revive a unit's destroyed models — special rules that return/revive fallen models. Brings the
## hidden dead model nodes back (visible + collision + boundary) at their last position; a pooled
## Tough(1) regiment resets its wound counter to 0 (back-rank casualties re-rank in). Manual tool.
func _revive_fallen(context: Dictionary) -> void:
	var game_unit = context.get("game_unit") as GameUnit
	if game_unit == null:
		return
	# Pooled Tough(1) regiment: reset the pool to 0 casualties (revives + re-ranks the block).
	var tray = context.get("regiment_tray")
	if tray != null and is_instance_valid(tray) and army_manager:
		var regiment: Regiment = tray.get_meta("regiment") if tray.has_meta("regiment") else null
		if regiment != null:
			var from_taken: int = regiment.wounds_taken
			if from_taken != 0 and undo_manager != null:
				var move_peer: int = network_manager.get_my_peer_id() if network_manager else 0
				undo_manager.push(UndoManager.RegimentWoundAction.new(regiment, from_taken, 0, army_manager, network_manager, move_peer))
			army_manager.apply_regiment_wounds(regiment, 0)
			if from_taken != 0:
				_log_manual_revive(game_unit, "")
		return
	# Standard path (loose models + Tough(X>1) units): revive each dead model in place.
	_revive_unit_models(game_unit)


## Revive every dead model of a unit in place (visible + collision + boundary + wounds), broadcast.
func _revive_unit_models(game_unit: GameUnit) -> void:
	var reg := army_manager.regiments.get(game_unit.unit_id) as Regiment if army_manager != null else null
	if reg != null and is_instance_valid(reg.tray) and Regiment.is_pooled_tough1(_collect_toughs(game_unit)):
		_revive_fallen({"game_unit": game_unit, "regiment_tray": reg.tray})
		return
	var pid: int = int(game_unit.unit_properties.get("player_id", 1))
	var revived := 0
	for model in game_unit.models:
		if model.is_alive:
			continue
		revived += 1
		model.reset_wounds()
		# Loose models come back from the tray (restore material + spot); regiment models un-hide.
		if RegimentTray.host_tray(model.node) != null:
			OPRArmyManager.set_model_alive_state(model.node, true)
		elif army_manager != null:
			army_manager.set_loose_model_dead(model.node, pid, false)
		_update_wound_marker(model)
		_reform_regiment_for_model(model)
		_tell_hand_wounds(model)
	if revived > 0:
		_log_manual_revive(game_unit, "")
	# Token re-derivation on revive now runs off the set_loose_model_dead choke-point signal (J9).


## Revive from a right-click on a dead loose model — the ONLY action a dead model allows. A fully
## destroyed unit revives whole; otherwise just the clicked model comes back from the tray.
func _revive_dead(context: Dictionary) -> void:
	var unit = context.get("revive_unit")
	if unit == null or not (unit is GameUnit):
		return
	if (unit as GameUnit).is_destroyed():
		_revive_unit_models(unit)
		return
	var model = context.get("revive_model")
	if model != null and model is ModelInstance and not (model as ModelInstance).is_alive:
		_revive_single_model(model as ModelInstance, unit as GameUnit)
		_log_manual_revive(unit as GameUnit, "a model of ")


## Revive ALL of a unit's dead models at once (partial-casualty multi-revive from the dead menu, G3).
func _revive_unit_dead(context: Dictionary) -> void:
	var unit = context.get("revive_unit")
	if unit != null and unit is GameUnit:
		_revive_unit_models(unit as GameUnit)


## Revive every dead model in the current box-selection (may span several units), G3. Each
## _revive_single_model broadcasts, so MP needs no new RPC.
func _revive_selected_dead(context: Dictionary) -> void:
	var sel = context.get("selection_dead", [])
	if not (sel is Array):
		return
	for node in sel:
		if not is_instance_valid(node) or not bool(node.get_meta("deleted", false)):
			continue
		var gu = UnitUtils.get_game_unit(node)
		var mi = UnitUtils.get_model_instance(node)
		if gu is GameUnit and mi is ModelInstance and not (mi as ModelInstance).is_alive:
			_revive_single_model(mi as ModelInstance, gu as GameUnit)
			_log_manual_revive(gu as GameUnit, "a model of ")


## Revive one dead loose model (partial-casualty case): reset wounds, un-park from the tray
## (material + spot restored), refresh marker/coherency, and broadcast.
func _revive_single_model(model: ModelInstance, game_unit: GameUnit, broadcast := true) -> void:
	var pid: int = int(game_unit.unit_properties.get("player_id", 1))
	model.reset_wounds()
	if RegimentTray.host_tray(model.node) != null:
		OPRArmyManager.set_model_alive_state(model.node, true)
	elif army_manager != null:
		army_manager.set_loose_model_dead(model.node, pid, false)
	_update_wound_marker(model)
	_reform_regiment_for_model(model)
	if broadcast:
		_tell_hand_wounds(model)


# === Public entry points for the unit-card dock — mirror the radial-menu actions (markers + MP) ===

func card_toggle_activation(unit: GameUnit) -> void:
	if unit != null:
		await _toggle_activation({"game_unit": unit}, true)


## The primary action starts a player's turn. The separate Activated chip corrects a marker.
func card_can_start_activation(unit: GameUnit) -> bool:
	return unit != null and not CoreActivation.acting(unit).is_activated and not match_finished.call() \
		and not _is_ai_unit(unit) and not _foreign_activation_refused(unit)


func _foreign_activation_refused(unit: GameUnit) -> bool:
	return object_manager != null and object_manager.has_method("_activation_owner_refused") \
		and bool(object_manager.call("_activation_owner_refused", unit))


func _foreign_activation_reason(unit: GameUnit) -> String:
	return "%s belongs to the other player" % unit.get_name()


func _refuse_foreign_activation(unit: GameUnit) -> bool:
	var main_node := get_node_or_null("/root/Main")
	return main_node != null and main_node.has_method("_refuse_foreign_activation") \
		and bool(main_node.call("_refuse_foreign_activation", unit))


## D23 stage 2: the card's "Activate" button — the committed start (main.begin_activation, then the unit
## counts as spent). Not a toggle: a unit that already started does nothing here.
func card_start_activation(unit: GameUnit) -> void:
	if card_can_start_activation(unit):
		await _toggle_activation({"game_unit": unit})


## One-core P3 step 36: the card's "End activation" - the one door that ends an activation (a unit already spent is left).
func card_end_activation(unit: GameUnit) -> void:
	if unit != null and not CoreActivation.acting(unit).is_activated:
		if _refuse_foreign_activation(unit):
			return
		await _toggle_activation({"game_unit": unit})   # step 69b: the door asks the core (CoreActivation.end) itself


## One-core P3 step 36: the card's "Cancel" - the table takes the unit back to its start (main.core_activation_cancel).
func card_cancel_activation(unit: GameUnit) -> void:
	var main_node := get_node_or_null("/root/Main")
	if unit != null and main_node != null and main_node.has_method("core_activation_cancel"):
		main_node.call("core_activation_cancel", CoreActivation.acting(unit))


## Plan step 27c-3: the card's "Place for me" after a fall - the core's 1 in placer (CoreActivation.place_for_me).
func card_place_for_me(unit: GameUnit) -> void:
	var main_node := get_node_or_null("/root/Main")
	if unit != null and main_node != null:
		CoreActivation.place_for_me(main_node, CoreActivation.acting(unit))


func card_toggle_fatigued(unit: GameUnit, manual: bool = false) -> void:
	if unit != null:
		_toggle_fatigued({"game_unit": unit}, manual)


func card_toggle_shaken(unit: GameUnit, manual: bool = false) -> void:
	if unit != null:
		_toggle_shaken({"game_unit": unit}, manual)


func card_open_casts(unit: GameUnit) -> void:
	if unit != null:
		_open_casts_dialog({"game_unit": unit})


func card_revive(unit: GameUnit) -> void:
	if unit != null and not _wounds_refused(unit):
		var m0 = unit.models[0] if not unit.models.is_empty() else null
		_revive_dead({"revive_unit": unit, "revive_model": m0})


## Open the wounds control for a unit's card: the pooled counter for a Tough(1) regiment, else the
## per-model dialog on the first alive model. Same gate as the radial route (Regiment.is_pooled_tough1):
## a Tough(X>1) regiment tracks wounds per model, so the pool would read a stale counter and heal it.
func card_open_wounds(unit: GameUnit) -> void:
	if unit == null or unit.models.is_empty():
		return
	var reg := army_manager.regiments.get(unit.unit_id) as Regiment if army_manager != null else null
	if reg != null and is_instance_valid(reg.tray) and Regiment.is_pooled_tough1(_collect_toughs(unit)):
		_open_regiment_wounds_dialog({"regiment_tray": reg.tray})
		return
	var target: ModelInstance = null
	for m in unit.models:
		if m.is_alive:
			target = m
			break
	if target == null:
		target = unit.models[0]
	_open_wounds_dialog({"game_unit": unit, "model_instance": target})


## A player's fully-destroyed units that can be returned — casualty-wiped (their model nodes are
## hidden, not freed). Returns [{"id": String, "name": String}]. A Deleted unit's nodes are gone.
func _returnable_units_for_player(player_id: int) -> Array:
	var out: Array = []
	if army_manager == null:
		return out
	for game_unit in army_manager.get_game_units_for_player(player_id):
		# Revivable if at least one model node still exists (hidden/parked, not queue_free'd) AND at
		# least one model is dead. Fully-destroyed units revive whole; partially-destroyed units are
		# ALSO listed and revive just their dead models (G3).
		var has_node := false
		var dead_count := 0
		for model in game_unit.models:
			if model.node != null and is_instance_valid(model.node):
				has_node = true
				if not model.is_alive:
					dead_count += 1
		if not has_node or dead_count == 0:
			continue
		var uname: String = UnitUtils.get_unit_display_name(game_unit.models[0].node) if not game_unit.models.is_empty() and game_unit.models[0].node else game_unit.get_name()
		if not game_unit.is_destroyed():
			uname = "%s — revive %d dead" % [uname, dead_count]
		var entry := {"id": game_unit.unit_id, "name": uname}
		if game_unit.is_destroyed():
			var reinforce_items: Array = RadialMenu.reinforcement_items(game_unit)
			if not reinforce_items.is_empty():
				entry["reinforce"] = true
				entry["reinforce_tooltip"] = (reinforce_items[0] as RadialMenu.RadialMenuItem).tooltip
		out.append(entry)
	return out


## Return a fully-destroyed unit (by id) — revive all its (hidden) models at their last spot.
func _return_destroyed_unit(unit_id: String) -> void:
	if army_manager == null:
		return
	var game_unit = army_manager.get_game_unit_by_id(unit_id)
	if game_unit != null:
		_revive_unit_models(game_unit)


## Every unit whose figures the menu's `action_id` takes off or brings back: a whole selection may hold several.
func _wounded_by(action_id: String, context: Dictionary) -> Array:
	if action_id.begins_with("return_unit_") and army_manager != null:
		return [army_manager.get_game_unit_by_id(action_id.trim_prefix("return_unit_"))]
	if action_id not in WOUND_VERBS:
		return []
	var picked: Array = _current_selection if action_id == "delete_model" else context.get("selection_dead", []) if action_id == "revive_selected" else []
	var units: Array = picked.filter(is_instance_valid).map(UnitUtils.get_game_unit) + [context.get("game_unit", context.get("revive_unit"))]
	return units.filter(func(u: GameUnit) -> bool: return u != null)


## No wound changes by hand while an attack is open here (`HandWounds.refused`).
func _wounds_refused(unit: GameUnit) -> bool:
	return HandWounds.refused(get_node_or_null("/root/Main"), unit)


## The same for a press on the wounds card. A block's card edits a stand-in for its pool: that one takes over what has landed since.
func _wounds_card_refuses(model: ModelInstance) -> bool:
	if _regiment_wound_dialog_tray != null and is_instance_valid(_regiment_wound_dialog_tray):
		model.wounds_current = _regiment_wound_dialog_pool_max - (_regiment_wound_dialog_tray.get_meta("regiment") as Regiment).wounds_taken
		model.is_alive = model.wounds_current > 0
	elif model == _wounds_edit_model:
		_wounds_edit_from = model.wounds_current   # the log names this press, not what an attack took meanwhile
	return _wounds_refused(model.unit as GameUnit)


## Called when wounds are changed via the wounds dialog.
func _on_wounds_changed(model: ModelInstance, new_wounds: int) -> void:
	# Regiment pooled-wound dialog: the proxy model's wounds_current tracks the
	# remaining pool; convert to wounds_taken and apply to the regiment (removes/revives
	# models from the back rank, AoF:R v3.5.1 p.9).
	if _regiment_wound_dialog_tray != null and is_instance_valid(_regiment_wound_dialog_tray):
		var regiment: Regiment = _regiment_wound_dialog_tray.get_meta("regiment") if _regiment_wound_dialog_tray.has_meta("regiment") else null
		if regiment != null and army_manager:
			var taken: int = _regiment_wound_dialog_pool_max - new_wounds
			# Push one undoable action covering the full delta.
			var from_taken: int = regiment.wounds_taken
			if taken != from_taken and undo_manager != null:
				var move_peer: int = network_manager.get_my_peer_id() if network_manager else 0
				undo_manager.push(UndoManager.RegimentWoundAction.new(regiment, from_taken, taken, army_manager, network_manager, move_peer))
			army_manager.apply_regiment_wounds(regiment, taken)
		return

	# Plan 2.8: one "Manual" log line per real change (the dialog only ever edits through here).
	var from_wounds: int = _wounds_edit_from if model == _wounds_edit_model else new_wounds
	_wounds_edit_model = model
	_wounds_edit_from = new_wounds
	if from_wounds != new_wounds and model.unit is GameUnit:
		var owner_unit := model.unit as GameUnit
		_log_manual_correction("P%d sets %s wounds %d → %d" % [int(owner_unit.unit_properties.get("player_id", 1)), owner_unit.get_name(), from_wounds, new_wounds])

	# Per-model wound path (loose models + Tough(X>1) regiments):
	# Update visual wound marker
	_update_wound_marker(model)

	# On death/revive: a REGIMENT model keeps AoF:R rank-removal in the block (hidden + reform); a
	# LOOSE model is parked desaturated on its owner's army tray (revive-only) instead of hidden.
	var in_regiment: bool = RegimentTray.host_tray(model.node) != null
	var pid: int = int(model.unit.unit_properties.get("player_id", 1)) if model.unit != null else 1
	if new_wounds <= 0 and not model.is_alive:
		if in_regiment:
			OPRArmyManager.set_model_alive_state(model.node, false)
		elif army_manager != null:
			army_manager.set_loose_model_dead(model.node, pid, true, model.unit.unit_id if model.unit != null else "")
		model_deleted.emit(model)
	# Show model if revived — only a model that was parked before the change may return to the table;
	# a wound step on a living model must not announce a revival or close a landing ring.
	elif new_wounds > 0:
		if in_regiment:
			OPRArmyManager.set_model_alive_state(model.node, true)
		elif army_manager != null and model.node != null and is_instance_valid(model.node) \
				and bool(model.node.get_meta("deleted", false)):
			army_manager.set_loose_model_dead(model.node, pid, false)
		# (Token park/revive cleanup runs off the set_loose_model_dead choke-point signal — J9.)

	# Regiments (AoF:R): close ranks on a casualty, re-open on revive.
	_reform_regiment_for_model(model)
	_tell_hand_wounds(model)


## A hand has changed the wounds of one figure: a block is counted anew here, as every table that is told does, and the others are told.
func _tell_hand_wounds(model: ModelInstance) -> void:
	if army_manager != null and model.unit is GameUnit:
		army_manager.refresh_regiment_pool((model.unit as GameUnit).unit_id)
	if network_manager:
		network_manager.broadcast_model_wounds(model)


## Called when the wounds dialog closes. Clears the regiment-pooled-wound state so
## subsequent per-model wound edits don't get misrouted.
func _on_wounds_dialog_closed() -> void:
	_regiment_wound_dialog_tray = null
	_regiment_wound_dialog_pool_max = 0
	var edited := _wounds_dialog_unit
	_wounds_dialog_unit = null
	if edited != null:
		_end_fallen_units_activation(edited)


## A unit whose last figure fell by the wounds card during its own open activation has no living figure left to press
## End. The table that took the figure ends the activation once the card is closed; Plus in the open card may give the
## figure back first. A card still open on the unit or a result still running waits first; a seat in the
## lost-connection settlement waits for that settlement to clear and is then ended here if its activation is
## still open, so a fallen unit is never left without an End. Online only its own player's table ends it.
func _end_fallen_units_activation(unit: GameUnit) -> void:
	var game_unit := CoreActivation.acting(unit)
	if game_unit == null or _ending_fallen_units.has(game_unit.unit_id):
		return
	var unit_id := game_unit.unit_id
	_ending_fallen_units[unit_id] = true
	var main_node := get_node_or_null("/root/Main")
	while main_node != null and is_instance_valid(main_node) \
			and (_wounds_card_on(game_unit) or CoreActivation.result_open(main_node)):
		await main_node.get_tree().process_frame
	if main_node == null or not is_instance_valid(main_node) or not is_instance_valid(game_unit) \
			or not CoreActivation.session_open(unit_id) or game_unit.is_activated \
			or not SoloController.unit_gone(game_unit) or _foreign_activation_refused(game_unit):
		_ending_fallen_units.erase(unit_id)
		return
	await card_end_activation(game_unit)
	_ending_fallen_units.erase(unit_id)


func _wounds_card_on(game_unit: GameUnit) -> bool:
	return wounds_dialog != null and wounds_dialog.visible and _wounds_dialog_unit != null \
		and CoreActivation.acting(_wounds_dialog_unit) == game_unit


## If the model belongs to a regiment movement-tray block, re-rank the block so the
## ranks close on a casualty (or re-open on revive). No-op for loose skirmish models.
func _reform_regiment_for_model(model: ModelInstance) -> void:
	if model == null or model.node == null or not is_instance_valid(model.node):
		return
	var tray := RegimentTray.host_tray(model.node)
	if tray != null:
		tray.reform_from_unit(model.unit)


## Open the wounds dialog for a regiment's pooled-wound counter. Creates a proxy
## ModelInstance whose wounds_max = pool_max and wounds_current = remaining, so the
## standard WoundsDialog (+/- / Heal Full / Kill) works unchanged. On wounds_changed,
## the delta is applied to the regiment pool via OPRArmyManager.apply_regiment_wounds
## (which removes/revives models from the back rank, AoF:R v3.5.1 p.9).
func _open_regiment_wounds_dialog(context: Dictionary) -> void:
	var tray = context.get("regiment_tray", null)
	if tray == null or not is_instance_valid(tray) or not army_manager:
		return
	var regiment: Regiment = tray.get_meta("regiment") if tray.has_meta("regiment") else null
	if regiment == null or regiment.game_unit == null:
		return
	var gu := regiment.game_unit as GameUnit
	var pool := Regiment.pool_max(_collect_toughs(gu))
	var remaining := pool - regiment.wounds_taken
	# Build a proxy model whose wounds represent the regiment pool.
	var proxy := ModelInstance.new()
	proxy.wounds_max = pool
	proxy.wounds_current = remaining
	proxy.is_alive = remaining > 0
	proxy.unit = gu
	proxy.properties["name"] = gu.get_name()
	# Stash the tray + pool so the wounds_changed handler can resolve back to the regiment.
	_regiment_wound_dialog_tray = tray
	_regiment_wound_dialog_pool_max = pool
	_wounds_dialog_unit = gu
	if wounds_dialog:
		wounds_dialog.open(proxy)
	else:
		push_warning("Wounds dialog not available")


## Collect per-model Tough values (wounds_max) for a regiment's GameUnit.
func _collect_toughs(gu: GameUnit) -> Array:
	var toughs: Array = []
	for m in gu.models:
		toughs.append(maxi((m as ModelInstance).wounds_max, 1))
	return toughs


## Cycle the regiment's frontage (mirrors B).
func _regiment_frontage(context: Dictionary) -> void:
	var tray = context.get("regiment_tray", null)
	if tray == null or not is_instance_valid(tray) or not army_manager:
		return
	var main_node := get_node_or_null("/root/Main")
	var trays: Array = [tray]
	if main_node != null and main_node.has_method("core_rerank_gate"):
		trays = main_node.call("core_rerank_gate", trays)   # one-core P3 step 65b: not re-ranked without a Start
	army_manager.cycle_selected_regiment_frontage(trays)


## Updates or creates a wound marker (red disc with border) next to a model.
## Choke point for parked-model tokens (J9): fired by OPRArmyManager.set_loose_model_dead on EVERY
## path — local remove/Delete/wounds dialog, the MP receive path (sync_model_wounds), and the
## save-load / late-join restore. On park, clear this model's wound/status/caster/custom tokens so
## none linger on the tray; on revive, re-derive the unit's tokens from its state.
func _on_loose_model_dead_changed(node: Node3D, dead: bool) -> void:
	var gu := UnitUtils.get_game_unit(node)
	if gu == null:
		return
	if dead:
		_clear_unit_status_tokens(node, gu)
	else:
		_redraw_unit_tokens(gu)
	_update_caster_marker(gu)


func _update_wound_marker(model: ModelInstance) -> void:
	if not model.node or not is_instance_valid(model.node):
		return

	var wounds_taken = model.wounds_max - model.wounds_current
	# A parked casualty shows no wound token; otherwise ANY _update_wound_marker caller would re-draw
	# the red marker onto the tray — notably the MP receive path via _on_remote_wounds_updated (J9).
	var is_active = _wound_token_active(wounds_taken, model.node)

	var unit = model.unit as GameUnit if model.unit else null
	_update_token(model.node, unit, "WoundMarker", is_active, wounds_taken)


## A wound token shows only for a wounded, NON-parked model — a model parked on the tray (deleted +
## dead_slot) never shows one, so no caller re-draws it onto the tray (J9). Pure/static → testable.
static func _wound_token_active(wounds_taken: int, node: Node3D) -> bool:
	if node == null:
		return wounds_taken > 0
	var parked: bool = node.has_meta("dead_slot") and bool(node.get_meta("deleted", false))
	return wounds_taken > 0 and not parked


## Called when casts are changed via the casts dialog.
func _on_casts_changed(unit: GameUnit, _new_casts: int) -> void:
	# Update visual caster marker if needed
	_update_caster_marker(unit)

	# Broadcast casts change to remote peers
	if network_manager:
		network_manager.broadcast_unit_casts(unit)


## Updates or creates the caster point marker (purple disc) on the chosen Caster Group model, or the first model of
## every other caster unit.
func _update_caster_marker(unit: GameUnit) -> void:
	if unit.models.is_empty():
		return

	var is_active = unit.is_caster()
	var chosen: ModelInstance = null
	if is_active and unit.caster_group_eligible():
		chosen = CasterGroupPick.bearer_model(unit)
	if is_active and (chosen == null or chosen.node == null or not is_instance_valid(chosen.node)):
		var alive := unit.get_alive_models()
		chosen = alive[0] if not alive.is_empty() else null
	for model in unit.models:
		if model.node and is_instance_valid(model.node) and model != chosen:
			_update_token(model.node, unit, "CasterMarker", false)
	if not is_active or chosen == null or not chosen.node or not is_instance_valid(chosen.node):
		return
	_update_token(chosen.node, unit, "CasterMarker", true, unit.casts_current)


## Public method to initialize caster marker for a unit after import.
## Call this for each caster unit after spawning to show the initial caster token.
func initialize_caster_marker_for_unit(game_unit: GameUnit) -> void:
	if game_unit and game_unit.is_caster():
		_update_caster_marker(game_unit)


# ===== Status Token Markers (Fatigue, Shaken, Activated) =====
# These are unit-wide markers - placed on boundary for multi-model units

## Gets the node to attach unit-wide tokens to.
## Routes by the visualizer's authoritative has_boundary() (which tracks the ALIVE
## model count), NOT the total model count — so a unit reduced to its last model
## (boundary gone) hands its tokens to that lone survivor instead of an orphaned
## boundary container. Falls back to the first alive model (then any model).
func _get_unit_token_node(unit: GameUnit) -> Node3D:
	# Multi-model unit that currently HAS a boundary -> use the boundary container.
	if boundary_visualizer and boundary_visualizer.has_boundary(unit):
		return boundary_visualizer.get_token_container(unit)

	# Single-model unit (incl. one reduced to its last model): use that model.
	var model: ModelInstance = _lone_token_model(unit)
	if not model or not model.node or not is_instance_valid(model.node):
		return null
	return model.node


## The model a single-model unit's tokens belong to: the first ALIVE model, or the
## first model as a fallback when none are alive (e.g. a fully wiped unit mid-cleanup).
func _lone_token_model(unit: GameUnit) -> ModelInstance:
	if unit.models.is_empty():
		return null
	for model in unit.models:
		if model.is_alive and model.node and is_instance_valid(model.node):
			return model
	return unit.models[0]


## A joined hero shares its HOST's unit state (GF v3.5.1 p.14: it acts as part of the unit) — the
## host's boundary token already covers the hero's model, so the hero shows NO second marker while
## the host still fields own models (maintainer 2026-07-22: duplicate Fatigue token). The hero's
## FLAG stays untouched (melee groups read member.is_fatigued per member).
func _hero_marker_suppressed(unit: GameUnit) -> bool:
	if unit == null or not unit.has_method("is_attached") or not unit.is_attached():
		return false
	var host: GameUnit = unit.get_attached_to()
	return host != null and host.get_alive_count() > 0


## Updates fatigued markers for a unit.
func _update_fatigued_markers(unit: GameUnit) -> void:
	var token_node = _get_unit_token_node(unit)
	if not token_node:
		return
	_update_token(token_node, unit, "FatiguedMarker", unit.is_fatigued and not _hero_marker_suppressed(unit))


## Updates shaken markers for a unit.
func _update_shaken_markers(unit: GameUnit) -> void:
	var token_node = _get_unit_token_node(unit)
	if not token_node:
		return
	_update_token(token_node, unit, "ShakenMarker", unit.is_shaken and not _hero_marker_suppressed(unit))


## Updates activated markers for a unit.
func _update_activated_markers(unit: GameUnit) -> void:
	var token_node = _get_unit_token_node(unit)
	if not token_node:
		return
	_update_token(token_node, unit, "ActivatedMarker", unit.is_activated and not _hero_marker_suppressed(unit))


## Updates the regiment pooled-wound marker for a unit. The token sits on the unit
## boundary (same as Fatigued/Shaken), so it reads as "this regiment has taken N
## casualties". `wounds_taken` is the count to display on the token (counting UP, not
## the remaining pool). AoF:R v3.5.1 p.9. Hidden when wounds_taken == 0.
func update_regiment_wound_token(unit: GameUnit, wounds_taken: int) -> void:
	var token_node = _get_unit_token_node(unit)
	if not token_node:
		return
	var is_active: bool = wounds_taken > 0
	_update_token(token_node, unit, "WoundMarker", is_active, wounds_taken)


## Public method to initialize status markers for a unit after import.
func initialize_status_markers_for_unit(game_unit: GameUnit) -> void:
	if game_unit.is_fatigued:
		_update_fatigued_markers(game_unit)
	if game_unit.is_shaken:
		_update_shaken_markers(game_unit)
	if game_unit.is_activated:
		_update_activated_markers(game_unit)


## Public method to initialize wound markers for all models in a unit after load.
func initialize_wound_markers_for_unit(game_unit: GameUnit) -> void:
	for model in game_unit.models:
		if model.wounds_current < model.wounds_max:
			_update_wound_marker(model)


## Called when a unit's boundary is updated (models moved/rearranged).
## Repositions tokens along the new boundary shape.
func _on_boundary_updated(game_unit: GameUnit) -> void:
	if not boundary_visualizer:
		return

	# Get the token container for this unit
	var container = boundary_visualizer.get_token_container(game_unit)
	if not container or not is_instance_valid(container):
		return

	# Get active tokens on the container
	var tokens = _get_active_tokens(container)
	if tokens.is_empty():
		return

	# Reposition tokens along the updated boundary
	_reposition_tokens_boundary(container, game_unit, tokens)


## Called when a unit drops to its last alive model: the boundary (and its token
## rail) is gone, so migrate the unit-wide status/marker tokens from the orphaned
## boundary container onto the lone survivor. We clear the container's tokens and
## re-drive them from unit state — _get_unit_token_node now routes to the model
## (has_boundary() is false), so they land in circular mode on the survivor and
## follow it from then on. Idempotent and cheap (a handful of tokens).
func _on_boundary_lost(game_unit: GameUnit) -> void:
	if not boundary_visualizer or game_unit == null:
		return
	var container = boundary_visualizer.get_token_container(game_unit)
	if container and is_instance_valid(container):
		_clear_unit_status_tokens(container, game_unit)
	_redraw_unit_tokens(game_unit)


## Symmetric to _on_boundary_lost: a unit regained a boundary (e.g. a revive), so
## pull the unit-wide tokens off the lone model back onto the container. We clear
## them from every model node, then re-drive — _get_unit_token_node now routes to
## the container (has_boundary() is true), and boundary_updated lays them out.
func _on_boundary_gained(game_unit: GameUnit) -> void:
	if not boundary_visualizer or game_unit == null:
		return
	for model in game_unit.models:
		if model.node and is_instance_valid(model.node):
			_clear_unit_status_tokens(model.node, game_unit)
	_redraw_unit_tokens(game_unit)


## Sort Table has reset `game_unit`: no status, wound or marker is left to show, on its boundary or on a figure.
func take_discs_off(game_unit: GameUnit) -> void:
	for node: Variant in [_get_unit_token_node(game_unit)] + game_unit.models.map(func(m: ModelInstance) -> Variant: return m.node):
		if is_instance_valid(node):
			_clear_unit_status_tokens(node, game_unit)


## Removes every active unit-wide token from a node (boundary container OR a model
## node). Snapshots the names first: removing a token re-lays out the rest, which
## mutates the live child list mid-iteration.
func _clear_unit_status_tokens(node: Node3D, game_unit: GameUnit) -> void:
	for token_name in _get_active_tokens(node):
		_update_token(node, game_unit, token_name, false)


## Re-draws the unit-wide tokens (built-in status + dialog/custom markers) from
## unit state. They land on whatever node _get_unit_token_node currently resolves
## to (boundary container or lone model), so this drives both migration directions.
func _redraw_unit_tokens(game_unit: GameUnit) -> void:
	# Built-in status tokens (no-ops when the flag is inactive).
	_update_activated_markers(game_unit)
	_update_shaken_markers(game_unit)
	_update_fatigued_markers(game_unit)

	# Dialog/custom markers the unit carries, each at its correct scope.
	var seen: Dictionary = {}
	for model in game_unit.models:
		for marker_name in model.markers:
			if seen.has(marker_name):
				continue
			seen[marker_name] = true
			_render_token_for_unit_scoped(game_unit, marker_name)


# ===== Unified Token Layout System =====

## Returns the layout/style config for a token node name, looking at the built-in
## TOKEN_TYPES first and then the runtime dialog-marker configs. Null if unknown.
func _token_config(token_name: String) -> Variant:
	if TOKEN_TYPES.has(token_name):
		return TOKEN_TYPES[token_name]
	return _dynamic_token_configs.get(token_name, null)


## Gets all active token markers on a model node.
func _get_active_tokens(model_node: Node3D) -> Array[String]:
	var tokens: Array[String] = []
	for token_name in TOKEN_TYPES.keys() + _dynamic_token_configs.keys():
		if model_node.get_node_or_null(token_name):
			tokens.append(token_name)
	# Sort by priority
	tokens.sort_custom(func(a, b): return _token_config(a)["priority"] < _token_config(b)["priority"])
	return tokens


## Gets the base radius for a unit (in meters).
func _get_base_radius(unit: GameUnit, model_node: Node3D = null) -> float:
	var base_radius = 0.016  # Default 32mm base
	if unit and unit.unit_properties:
		# Use the model's ACTUAL base when a model is given: a per-model Tough upgrade enlarges it
		# (the mesh stays natural-sized), so tokens / equipment rings sit on the base you see.
		var props := OPRArmyManager.model_base_props(unit.unit_properties, UnitUtils.get_model_instance(model_node))
		if props.get("base_is_oval", false) or props.get("base_is_square", false):
			var w := float(props.get("base_width_mm", 0))
			var d := float(props.get("base_depth_mm", 0))
			if w > 0.0 and d > 0.0:
				# Average of width + depth for oval/square bases
				base_radius = ((w + d) / 4.0) * 0.001
			else:
				base_radius = (float(props.get("base_size_round", 32)) / 2.0) * 0.001
		else:
			var base_mm = props.get("base_size_round", 32)
			base_radius = (base_mm / 2.0) * 0.001
	return base_radius


## Calculates positions for tokens around the base edge, centered at 9 o'clock.
## Returns array of angles (in radians) for each token position.
func _calculate_token_angles(token_count: int, base_radius: float) -> Array[float]:
	var angles: Array[float] = []
	if token_count == 0:
		return angles

	# Tokens are placed at this distance from base center
	var token_orbit_radius = base_radius + TOKEN_RADIUS + 0.001

	# Arc length between token centers = diameter + gap
	# arc_length = angle * radius, so angle = arc_length / radius
	var token_angular_width = (2.0 * TOKEN_RADIUS + TOKEN_GAP) / token_orbit_radius

	# Total angular span for all tokens (n tokens, n-1 gaps already included in width)
	var total_span = token_count * token_angular_width - TOKEN_GAP / token_orbit_radius

	# Center position is PI (9 o'clock = left side)
	var center_angle = PI

	# Starting angle: center minus half of total span, offset by half token width
	var start_angle = center_angle - total_span / 2.0 + token_angular_width / 2.0

	for i in range(token_count):
		angles.append(start_angle + i * token_angular_width)

	return angles


## Calculates 3D position for a token at a given angle around the base.
func _angle_to_position(angle: float, base_radius: float) -> Vector3:
	var distance = base_radius + TOKEN_RADIUS + 0.001  # Slight gap from base edge
	return Vector3(cos(angle) * distance, 0, sin(angle) * distance)


## Determines the best side (angle) for tokens to avoid overlapping with other models.
## Returns PI (9 o'clock/left) or 0 (3 o'clock/right).
func _get_best_token_side(model_node: Node3D, unit: GameUnit, base_radius: float, token_count: int) -> float:
	var default_angle = PI  # 9 o'clock (left side)
	var opposite_angle = 0.0  # 3 o'clock (right side)

	if not unit or token_count == 0:
		return default_angle

	var model_pos = model_node.global_position

	# Calculate the farthest token position on the left side
	var angles = _calculate_token_angles(token_count, base_radius)
	if angles.is_empty():
		return default_angle

	# Check if any token would overlap with another model or its tokens
	for other_model in unit.models:
		if not is_instance_valid(other_model) or not is_instance_valid(other_model.node):
			continue
		if other_model.node == model_node:
			continue

		var other_pos = other_model.node.global_position
		var other_base_radius = _get_base_radius(unit, other_model.node)

		# Check each token position on the left side
		for angle in angles:
			var token_local_pos = _angle_to_position(angle, base_radius)
			var token_world_pos = model_pos + token_local_pos

			# Distance from this token to the other model's center
			var dist_to_other = Vector2(token_world_pos.x - other_pos.x, token_world_pos.z - other_pos.z).length()

			# Check if token overlaps with other model's base or its token zone
			# Token zone extends: other_base_radius + TOKEN_RADIUS + small buffer
			var overlap_threshold = other_base_radius + TOKEN_RADIUS + 0.005

			if dist_to_other < overlap_threshold:
				# Left side overlaps, try right side
				# First check if right side is clear
				var right_clear = true
				var right_angles = _calculate_token_angles_at_center(token_count, base_radius, opposite_angle)

				for right_angle in right_angles:
					var right_token_pos = model_pos + _angle_to_position(right_angle, base_radius)
					var right_dist = Vector2(right_token_pos.x - other_pos.x, right_token_pos.z - other_pos.z).length()
					if right_dist < overlap_threshold:
						right_clear = false
						break

				if right_clear:
					return opposite_angle

	return default_angle


## Calculates token angles centered at a specific angle (for overlap avoidance).
func _calculate_token_angles_at_center(token_count: int, base_radius: float, center_angle: float) -> Array[float]:
	var angles: Array[float] = []
	if token_count == 0:
		return angles

	var token_orbit_radius = base_radius + TOKEN_RADIUS + 0.001
	var token_angular_width = (2.0 * TOKEN_RADIUS + TOKEN_GAP) / token_orbit_radius
	var total_span = token_count * token_angular_width - TOKEN_GAP / token_orbit_radius
	var start_angle = center_angle - total_span / 2.0 + token_angular_width / 2.0

	for i in range(token_count):
		angles.append(start_angle + i * token_angular_width)

	return angles


## Repositions all tokens on a model with optional animation.
func _reposition_all_tokens(model_node: Node3D, unit: GameUnit, new_token_name: String = "") -> void:
	var tokens = _get_active_tokens(model_node)
	if tokens.is_empty():
		return

	# Check if this is a boundary token container (unit-wide tokens)
	var is_boundary_container = model_node.name == "UnitTokenContainer"

	if is_boundary_container:
		# Arrange tokens along boundary edge
		_reposition_tokens_boundary(model_node, unit, tokens, new_token_name)
	else:
		# Circular arrangement around base for model-specific tokens
		_reposition_tokens_circular(model_node, unit, tokens, new_token_name)


## Repositions tokens along boundary edge.
## Tokens follow the boundary contour starting from -45° of first model.
func _reposition_tokens_boundary(container: Node3D, unit: GameUnit, tokens: Array[String], new_token_name: String = "") -> void:
	if not boundary_visualizer:
		return

	# Get positions along boundary for all tokens
	var boundary_positions = boundary_visualizer.get_token_positions_on_boundary(unit, tokens.size())

	if boundary_positions.is_empty():
		return

	# Container is at anchor point, calculate relative positions
	var container_pos = container.global_position

	for i in range(tokens.size()):
		var token_name = tokens[i]
		var marker = container.get_node_or_null(token_name)
		if not marker:
			continue

		if i >= boundary_positions.size():
			continue

		# Calculate local position relative to container
		var world_pos = boundary_positions[i]
		var local_pos = world_pos - container_pos

		if token_name == new_token_name:
			# New token: animate in from above
			marker.position = local_pos + Vector3(0, 0.03, 0)
			marker.scale = Vector3(0.01, 0.01, 0.01)

			var tween = marker.create_tween()
			tween.set_parallel(true)
			tween.tween_property(marker, "scale", Vector3(1, 1, 1), 0.3).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK)
			tween.tween_property(marker, "position", local_pos, 0.3).set_ease(Tween.EASE_OUT)
		else:
			# Existing token: animate to new position if changed
			if marker.position.distance_to(local_pos) > 0.001:
				var tween = marker.create_tween()
				tween.set_ease(Tween.EASE_OUT)
				tween.set_trans(Tween.TRANS_CUBIC)
				tween.tween_property(marker, "position", local_pos, 0.4)
			else:
				marker.position = local_pos


## Repositions tokens in a circle around base (for model tokens).
func _reposition_tokens_circular(model_node: Node3D, unit: GameUnit, tokens: Array[String], new_token_name: String = "") -> void:
	var base_radius = _get_base_radius(unit, model_node)

	# Determine the best side to place tokens (avoids overlapping with other models)
	var best_side = _get_best_token_side(model_node, unit, base_radius, tokens.size())
	var angles = _calculate_token_angles_at_center(tokens.size(), base_radius, best_side)

	# North angle (12 o'clock) for spawn position
	var north_angle = -PI / 2.0

	for i in range(tokens.size()):
		var token_name = tokens[i]
		var marker = model_node.get_node_or_null(token_name)
		if not marker:
			continue

		var target_pos = _angle_to_position(angles[i], base_radius)

		if token_name == new_token_name:
			# New token: spawn at north and animate to position
			var spawn_pos = _angle_to_position(north_angle, base_radius)
			marker.position = spawn_pos
			marker.scale = Vector3(0.01, 0.01, 0.01)  # Start tiny

			# Animate along arc to final position
			_animate_token_to_position(marker, spawn_pos, target_pos, base_radius, north_angle, angles[i])
		else:
			# Existing token: animate to new position
			if marker.position.distance_to(target_pos) > 0.001:
				var tween = marker.create_tween()
				tween.set_ease(Tween.EASE_OUT)
				tween.set_trans(Tween.TRANS_CUBIC)
				tween.tween_property(marker, "position", target_pos, 0.4)


## Animates a token from north along the base edge to its target position.
func _animate_token_to_position(marker: Node3D, _start_pos: Vector3, _end_pos: Vector3, base_radius: float, start_angle: float, end_angle: float) -> void:
	var tween = marker.create_tween()

	# Scale up (pop in effect)
	tween.set_parallel(true)
	tween.tween_property(marker, "scale", Vector3(1, 1, 1), 0.3).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK)

	# Arc movement
	var distance = base_radius + TOKEN_RADIUS + 0.001
	var duration = 0.6

	tween.set_parallel(false)

	# Create smooth arc animation using multiple keyframes
	var steps = 20
	var angle_diff = end_angle - start_angle
	# Ensure we go the shorter way around (left side, so go clockwise from north)
	if angle_diff > PI:
		angle_diff -= 2 * PI
	elif angle_diff < -PI:
		angle_diff += 2 * PI

	var step_duration = duration / steps
	for step in range(1, steps + 1):
		var t = float(step) / steps
		# Ease out cubic
		var eased_t = 1.0 - pow(1.0 - t, 3)
		var current_angle = start_angle + angle_diff * eased_t
		var pos = Vector3(cos(current_angle) * distance, 0, sin(current_angle) * distance)
		tween.tween_property(marker, "position", pos, step_duration)


## Creates a token disc with the unified style.
func _create_token_disc(marker_name: String) -> Node3D:
	var config = _token_config(marker_name)
	if not config:
		return null

	var marker = Node3D.new()
	marker.name = marker_name

	var color = config["color"]
	var label_text = config["label"]

	# Create black base disc (border)
	var border_mesh = MeshInstance3D.new()
	border_mesh.name = "Border"
	var border_cyl = CylinderMesh.new()
	border_cyl.top_radius = TOKEN_RADIUS + 0.001
	border_cyl.bottom_radius = TOKEN_RADIUS + 0.001
	border_cyl.height = TOKEN_HEIGHT
	border_mesh.mesh = border_cyl
	var border_mat = StandardMaterial3D.new()
	border_mat.albedo_color = Color(0.02, 0.02, 0.02)
	border_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	border_mat.render_priority = TOKEN_RENDER_PRIORITY
	border_mesh.material_override = border_mat
	border_mesh.position = Vector3(0, TOKEN_HEIGHT / 2, 0)
	marker.add_child(border_mesh)

	# Create colored disc (main body)
	var disc_mesh = MeshInstance3D.new()
	disc_mesh.name = "Disc"
	var disc_cyl = CylinderMesh.new()
	disc_cyl.top_radius = TOKEN_RADIUS
	disc_cyl.bottom_radius = TOKEN_RADIUS
	disc_cyl.height = TOKEN_HEIGHT + 0.0002
	disc_mesh.mesh = disc_cyl
	var disc_mat = StandardMaterial3D.new()
	disc_mat.albedo_color = color
	disc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	disc_mat.render_priority = TOKEN_RENDER_PRIORITY
	disc_mesh.material_override = disc_mat
	disc_mesh.position = Vector3(0, TOKEN_HEIGHT / 2 + 0.0001, 0)
	marker.add_child(disc_mesh)

	# Create text arc
	_create_token_text_arc(marker, label_text, TOKEN_RADIUS * 0.75, TOKEN_HEIGHT + 0.001, color)

	return marker


## Lazily loads the shared font for the curved arc labels (see ARC_FONT_PATH).
func _get_arc_font() -> Font:
	if _arc_font == null:
		_arc_font = load(ARC_FONT_PATH)
	return _arc_font


## Creates text arc for a token.
func _create_token_text_arc(parent: Node3D, text: String, radius: float, height: float, color: Color) -> void:
	var angle_per_char = PI / 10
	var total_arc = (text.length() - 1) * angle_per_char
	var start_angle = PI / 2 + total_arc / 2

	for i in range(text.length()):
		var char_label = Label3D.new()
		char_label.name = "TokenChar%d" % i
		char_label.text = text[i]
		char_label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		char_label.no_depth_test = false  # occlude when the token sits behind a model
		char_label.font_size = 24
		char_label.outline_size = 2
		char_label.modulate = Color.WHITE
		char_label.outline_modulate = color.darkened(0.4)
		char_label.pixel_size = 0.0001
		char_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

		var angle = start_angle - i * angle_per_char
		var x = cos(angle) * radius
		var z = -sin(angle) * radius
		char_label.position = Vector3(x, height, z)
		char_label.rotation = Vector3(-PI / 2, angle - PI / 2, 0)

		parent.add_child(char_label)


## Adds a number label to a token.
func _add_token_number_label(marker: Node3D, color: Color) -> Label3D:
	var number_label = Label3D.new()
	number_label.name = "NumberLabel"
	number_label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	number_label.no_depth_test = false  # occlude when the token sits behind a model
	number_label.font_size = 72
	number_label.outline_size = 8
	number_label.modulate = Color.WHITE
	number_label.outline_modulate = color.darkened(0.4)
	number_label.pixel_size = 0.00016
	number_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	number_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	number_label.position = Vector3(0, TOKEN_HEIGHT + 0.001, 0.002)
	number_label.rotation = Vector3(-PI / 2, 0, 0)
	marker.add_child(number_label)
	return number_label


## Adds a letter label to a token (for status markers like S, F).
func _add_token_letter_label(marker: Node3D, letter: String, color: Color) -> Label3D:
	var letter_label = Label3D.new()
	letter_label.name = "LetterLabel"
	letter_label.text = letter
	letter_label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	letter_label.no_depth_test = false  # occlude when the token sits behind a model
	letter_label.font_size = 72
	letter_label.outline_size = 8
	letter_label.modulate = Color.WHITE
	letter_label.outline_modulate = color.darkened(0.4)
	letter_label.pixel_size = 0.00016
	letter_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	letter_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	letter_label.position = Vector3(0, TOKEN_HEIGHT + 0.001, 0.002)
	letter_label.rotation = Vector3(-PI / 2, 0, 0)
	marker.add_child(letter_label)
	return letter_label


## Updates a token marker (unified version with animation).
## For tokens with numbers (wounds, casts), pass the value.
## For tokens with letters (shaken, fatigued), pass -1.
func _update_token(model_node: Node3D, unit: GameUnit, marker_name: String, is_active: bool, value: int = -1) -> void:
	var existing_marker = model_node.get_node_or_null(marker_name)

	# Remove marker if inactive (no config needed for removal).
	if not is_active:
		if existing_marker:
			# Remove from tree immediately so _get_active_tokens won't find it
			model_node.remove_child(existing_marker)
			existing_marker.queue_free()
			# Reposition remaining tokens with animation
			_reposition_all_tokens(model_node, unit)
		return

	var config = _token_config(marker_name)
	if not config:
		return

	var is_new = existing_marker == null

	# Create marker if needed
	if not existing_marker:
		var marker = _create_token_disc(marker_name)
		model_node.add_child(marker)
		existing_marker = marker

		# Add appropriate label
		if value >= 0:
			var label = _add_token_number_label(marker, config["color"])
			label.text = str(value)
		else:
			_add_token_letter_label(marker, config["letter"], config["color"])
	else:
		# Update number if applicable
		if value >= 0:
			var label = existing_marker.get_node_or_null("NumberLabel") as Label3D
			if label:
				label.text = str(value)

	# Reposition all tokens (with animation for new tokens)
	if is_new:
		_reposition_all_tokens(model_node, unit, marker_name)
	else:
		_reposition_all_tokens(model_node, unit)
	PhotoView.mark_tree(existing_marker)


# ===== Marker Dialog Network Broadcasts =====

## Called when a marker is added via the marker dialog.
func _on_marker_dialog_marker_added(target: Variant, marker: UnitMarker) -> void:
	# Register/update custom tokens in the reusable library (standard markers stay
	# defined by UnitMarker, not user-editable).
	if not UnitMarker.STANDARD_MARKERS.has(marker.name):
		token_library.define(marker.name, marker.color, marker.is_counter, marker.effect)
		if network_manager:
			network_manager.broadcast_token_define(marker.name, marker.color, marker.is_counter, marker.effect)

	_store_marker_color(target, marker.name, marker.color)
	if marker.is_counter:
		_store_marker_value(target, marker.name, marker.counter_value)
	_apply_marker_token(target, marker.name)

	var value := marker.counter_value if marker.is_counter else -1
	if network_manager:
		if target is ModelInstance:
			network_manager.broadcast_model_marker(target, marker.name, true, marker.color, value)
		elif target is GameUnit:
			network_manager.broadcast_unit_marker(target, marker.name, true, marker.color, value)


## Called when a custom token's definition is edited via the dialog (rename,
## recolor, or effect change). Applies across every instance and syncs it.
func _on_marker_dialog_marker_edited(old_name: String, new_name: String, color: Color, effect: String) -> void:
	apply_token_edit(old_name, new_name, color, effect, true)


## Applies a library token edit everywhere: optional rename (migrates instances),
## then updates color/effect and re-renders every instance.
func apply_token_edit(old_name: String, new_name: String, color: Color, effect: String, do_broadcast: bool) -> void:
	if old_name.is_empty():
		return
	var is_counter := token_library.is_counter(old_name) if token_library.has(old_name) else false

	var final_name := old_name
	if not new_name.is_empty() and new_name != old_name:
		_rename_token_everywhere(old_name, new_name)
		token_library.rename(old_name, new_name)
		final_name = new_name

	token_library.define(final_name, color, is_counter, effect)
	_rerender_token_everywhere(final_name)

	if do_broadcast and network_manager:
		network_manager.broadcast_token_edit(old_name, final_name, color, effect)


## Migrates a custom token from old_name to new_name on every model that has it
## (markers, counter value, stored color, and the rendered token node).
func _rename_token_everywhere(old_name: String, new_name: String) -> void:
	if not army_manager:
		return
	for unit in army_manager.get_all_game_units():
		if not _any_model_has_marker(unit, old_name):
			continue
		# Clear the old token visuals (unit + model nodes) before migrating data.
		_remove_token_renders(unit, old_name)
		for model in unit.models:
			if not model.has_marker(old_name):
				continue
			var was_counter := model.is_counter_marker(old_name)
			var val := model.get_marker_value(old_name)
			model.remove_marker(old_name)  # also clears its counter value
			model.marker_colors.erase(old_name)
			model.add_marker(new_name)
			if was_counter:
				model.set_marker_value(new_name, val)
	# The new-name visuals are drawn by apply_token_edit -> _rerender_token_everywhere.


## Re-renders a custom token on every unit that has it (e.g. after a color edit).
func _rerender_token_everywhere(token_name: String) -> void:
	if not army_manager:
		return
	for unit in army_manager.get_all_game_units():
		if _any_model_has_marker(unit, token_name):
			_render_token_for_unit_scoped(unit, token_name)


## Remote: a peer defined/updated a custom token (color/effect/is_counter).
func receive_token_define(token_name: String, color: Color, is_counter: bool, effect: String) -> void:
	token_library.define(token_name, color, is_counter, effect)
	_rerender_token_everywhere(token_name)


## Called when a marker is removed via the marker dialog.
func _on_marker_dialog_marker_removed(target: Variant, marker_name: String) -> void:
	# The dialog already removed the marker data; re-render clears the visual.
	_apply_marker_token(target, marker_name)
	_clear_marker_color(target, marker_name)

	if network_manager:
		if target is ModelInstance:
			network_manager.broadcast_model_marker(target, marker_name, false)
		elif target is GameUnit:
			network_manager.broadcast_unit_marker(target, marker_name, false)


## Applies a LIBRARY token programmatically (AI spell effects; radial quick-apply) — the same
## data + visual + MP path as the marker dialog. The definition must already be in the library
## (rule/spell tokens are auto-defined at army import). Returns false for unknown tokens.
func apply_library_token(target: Variant, token_name: String) -> bool:
	if token_library == null or not token_library.has(token_name):
		return false
	var color := token_library.get_color(token_name)
	if target is ModelInstance:
		target.add_marker(token_name)
	elif target is GameUnit:
		target.add_marker_to_all(token_name)
	else:
		return false
	_store_marker_color(target, token_name, color)
	_apply_marker_token(target, token_name)
	if network_manager:
		if target is ModelInstance:
			network_manager.broadcast_model_marker(target, token_name, true, color, -1)
		elif target is GameUnit:
			network_manager.broadcast_unit_marker(target, token_name, true, color, -1)
	return true


## Removes a library token again (spell expiry at the end of the round) — data + visual + MP.
func remove_library_token(target: Variant, token_name: String) -> void:
	if target is ModelInstance:
		target.remove_marker(token_name)
	elif target is GameUnit:
		target.remove_marker_from_all(token_name)
	else:
		return
	_apply_marker_token(target, token_name)
	_clear_marker_color(target, token_name)
	if network_manager:
		if target is ModelInstance:
			network_manager.broadcast_model_marker(target, token_name, false)
		elif target is GameUnit:
			network_manager.broadcast_unit_marker(target, token_name, false)


## Called when a counter marker's value is changed via the marker dialog (+/-).
func _on_marker_dialog_value_changed(target: Variant, marker_name: String, value: int) -> void:
	_store_marker_value(target, marker_name, value)
	_apply_marker_token(target, marker_name)

	if network_manager:
		if target is ModelInstance:
			network_manager.broadcast_model_marker_value(target, marker_name, value)
		elif target is GameUnit:
			network_manager.broadcast_unit_marker_value(target, marker_name, value)


## Stores a counter marker's value on the affected models.
func _store_marker_value(target: Variant, marker_name: String, value: int) -> void:
	if target is ModelInstance:
		target.set_marker_value(marker_name, value)
	elif target is GameUnit:
		target.set_marker_value_on_all(marker_name, value)


# ===== Dialog Marker Tokens =====
# Dialog markers reuse the unified token engine: each marker becomes a runtime
# token config (color + center letter) rendered per model via _update_token.

## Node name for a dialog marker's orbit token (kept distinct from TOKEN_TYPES).
## Hash the raw text: validate_node_name() collapses '. : / @ %' all to '_', so
## distinct marker texts (e.g. "Aura: Fear" vs "Aura/Fear") would otherwise share
## one node and corrupt each other's color/removal. The hash is injective enough.
func _marker_token_name(marker_name: String) -> String:
	return "DlgMarker_" + str(marker_name.hash())


## Center letter shown on a dialog marker token (first character, uppercased).
func _marker_token_letter(marker_name: String) -> String:
	if marker_name.is_empty():
		return "?"
	return marker_name.substr(0, 1).to_upper()


## Resolves a marker's display color: standard markers from the UnitMarker defs,
## custom markers from the model's stored color, else a neutral gray.
func _resolve_marker_color(marker_name: String, model: ModelInstance) -> Color:
	if UnitMarker.STANDARD_MARKERS.has(marker_name):
		return UnitMarker.STANDARD_MARKERS[marker_name].color
	# Library is authoritative for custom tokens, so editing a definition's color
	# updates every instance on the next render.
	if token_library.has(marker_name):
		return token_library.get_color(marker_name)
	if model and model.marker_colors.has(marker_name):
		return model.marker_colors[marker_name]
	return Color(0.6, 0.6, 0.6)


## Re-renders the dialog token for `marker_name` from the unit's current data, at
## the right SCOPE: one token on the unit's boundary node if EVERY model carries
## it (like the activation/shaken tokens), otherwise one per carrying model.
func _apply_marker_token(target: Variant, marker_name: String) -> void:
	var unit: GameUnit = null
	if target is ModelInstance:
		unit = target.unit as GameUnit
	elif target is GameUnit:
		unit = target
	if unit:
		_render_token_for_unit_scoped(unit, marker_name)


## Scope-aware (re)render: clears any stale renders, then draws the token once on
## the unit node if all models have it, else per carrying model.
func _render_token_for_unit_scoped(unit: GameUnit, marker_name: String) -> void:
	if not unit:
		return
	_remove_token_renders(unit, marker_name)
	if not _any_model_has_marker(unit, marker_name):
		return
	if _all_models_have_marker(unit, marker_name):
		var rep: ModelInstance = unit.models[0] if not unit.models.is_empty() else null
		_render_dialog_token_on_node(_get_unit_token_node(unit), unit, marker_name, rep, _resolve_marker_color(marker_name, rep))
	else:
		for model in unit.models:
			if model.has_marker(marker_name):
				_render_dialog_token_on_node(model.node, unit, marker_name, model, _resolve_marker_color(marker_name, model))


## Removes every rendered instance of a dialog token (unit node + all model nodes)
## so a scope change (unit-wide <-> per-model) never leaves a stale disc behind.
func _remove_token_renders(unit: GameUnit, marker_name: String) -> void:
	var node_name := _marker_token_name(marker_name)
	var unit_node := _get_unit_token_node(unit)
	if unit_node and is_instance_valid(unit_node):
		_update_token(unit_node, unit, node_name, false)
	for model in unit.models:
		if model.node and is_instance_valid(model.node):
			_update_token(model.node, unit, node_name, false)


func _any_model_has_marker(unit: GameUnit, marker_name: String) -> bool:
	for model in unit.models:
		if model.has_marker(marker_name):
			return true
	return false


func _all_models_have_marker(unit: GameUnit, marker_name: String) -> bool:
	if unit.models.is_empty():
		return false
	for model in unit.models:
		if not model.has_marker(marker_name):
			return false
	return true


## Renders one dialog token disc (counter number or status letter) on a node. The
## value/counter state is read from `value_model` (the representative model).
func _render_dialog_token_on_node(node: Node3D, unit: GameUnit, marker_name: String, value_model: ModelInstance, color: Color) -> void:
	if not node or not is_instance_valid(node):
		return
	var node_name := _marker_token_name(marker_name)
	var value := value_model.get_marker_value(marker_name) if (value_model and value_model.is_counter_marker(marker_name)) else -1
	_dynamic_token_configs[node_name] = {
		"color": color,
		# Full token name curved small around the rim (like "ACTIVATED" on the
		# activation token); the center still shows the letter/counter number.
		"label": marker_name,
		"letter": _marker_token_letter(marker_name),
		"priority": MARKER_TOKEN_PRIORITY,
	}
	_update_token(node, unit, node_name, true, value)
	# _update_token only colors NEW tokens; recolor on re-apply too.
	_recolor_token(node.get_node_or_null(node_name), color)


## Renders or removes a single dialog token on ONE model (low-level; the scope-
## aware path above is preferred). Kept for direct/per-model rendering.
func _render_marker_token(model: ModelInstance, unit: GameUnit, marker_name: String, color: Color, is_active: bool) -> void:
	if not model or not model.node or not is_instance_valid(model.node):
		return
	if is_active:
		_render_dialog_token_on_node(model.node, unit, marker_name, model, color)
	else:
		_update_token(model.node, unit, _marker_token_name(marker_name), false)


## Re-applies a token's color to its disc + letter outline (for color changes on
## an already-rendered token).
func _recolor_token(token: Node, color: Color) -> void:
	if not token:
		return
	var disc := token.get_node_or_null("Disc") as MeshInstance3D
	if disc and disc.material_override is StandardMaterial3D:
		(disc.material_override as StandardMaterial3D).albedo_color = color
	var letter := token.get_node_or_null("LetterLabel") as Label3D
	if letter:
		letter.outline_modulate = color.darkened(0.4)
	var number := token.get_node_or_null("NumberLabel") as Label3D
	if number:
		number.outline_modulate = color.darkened(0.4)


## Stores a custom marker's color on the affected models (standard colors are
## derivable from the marker name, so they are not stored).
func _store_marker_color(target: Variant, marker_name: String, color: Color) -> void:
	if UnitMarker.STANDARD_MARKERS.has(marker_name):
		return
	if target is ModelInstance:
		target.marker_colors[marker_name] = color
	elif target is GameUnit:
		for model in target.models:
			model.marker_colors[marker_name] = color


## Clears a stored custom marker color from the affected models.
func _clear_marker_color(target: Variant, marker_name: String) -> void:
	if target is ModelInstance:
		target.marker_colors.erase(marker_name)
	elif target is GameUnit:
		for model in target.models:
			model.marker_colors.erase(marker_name)


# ===== Special-Weapon Ring =====
# An automatic per-model flat base ring naming each piece of SPECIAL equipment a
# model carries. The ring is split into one segment per item, and the item's
# name is written (curved) from the centre of its segment. Purely derived from
# loadout data, so no per-model flag, save or network sync is needed.

## Renders (or clears) the special-equipment ring on a single model.
func _render_special_weapon_ring(model: ModelInstance) -> void:
	if not model or not model.node or not is_instance_valid(model.node):
		return
	var unit := model.unit as GameUnit
	if not unit:
		return

	# Always rebuild so loadout edits (Sort-Table, re-import) stay correct.
	var existing := model.node.get_node_or_null(SPECIAL_WEAPON_RING_NODE)
	if existing:
		existing.free()

	var items := unit.get_special_equipment_names(model)
	if items.is_empty():
		return

	var base_radius := _get_base_radius(unit, model.node)
	var ring_color := _unit_base_color(unit).lightened(0.25)
	var ring_root := Node3D.new()
	ring_root.name = SPECIAL_WEAPON_RING_NODE

	# FLAT ring lying on the base, same outer radius as the base, in the base/
	# player colour so it reads as a painted rim (not a 3D donut).
	var band := maxf(0.003, base_radius * 0.22)
	var ring := MeshInstance3D.new()
	ring.name = "Ring"
	ring.mesh = MovementRangeController.make_flat_ring_mesh(base_radius - band, base_radius, 48)
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = ring_color
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring.material_override = ring_mat
	ring.position = Vector3(0, 0.005, 0)
	ring_root.add_child(ring)

	# One segment per special item; text is written from the segment centre and
	# auto-shrinks to fit the band + its arc, so it never overruns the ring.
	var text_radius := base_radius - band / 2.0
	var seg := TAU / items.size()
	var divider_color := ring_color.darkened(0.6)
	for i in range(items.size()):
		var center := PI / 2.0 - i * seg  # segment 0 faces the camera (front)
		var seg_node := Node3D.new()
		seg_node.name = "RingSegment%d" % i
		seg_node.set_meta("item", items[i])
		ring_root.add_child(seg_node)
		_create_ring_segment_text(seg_node, items[i], text_radius, center, band, seg * 0.82)
		if items.size() > 1:
			_create_ring_divider(ring_root, base_radius - band, base_radius, center - seg / 2.0, divider_color)

	model.node.add_child(ring_root)
	PhotoView.mark_tree(ring_root)


## Colour of a unit's bases (player colour), used so the ring matches the base.
func _unit_base_color(unit: GameUnit) -> Color:
	var pid: int = unit.unit_properties.get("player_id", 1)
	return OPRArmyManager.army_color(pid, Color(0.5, 0.5, 0.5))


## Writes one item's name as flat, curved text centered on its segment. Sizes the
## glyphs to ~0.78 of the band height and shrinks further if the word is wider
## than max_arc, so the text never overruns the ring (radially or tangentially).
func _create_ring_segment_text(parent: Node3D, text: String, radius: float, center_angle: float, band: float, max_arc: float) -> void:
	var n := text.length()
	if n == 0:
		return
	var font := _get_arc_font()
	var font_size := 48
	var pixel_size := (band * 0.78) / font_size  # glyph height ~ 0.78 * band

	# Real per-glyph advances (incl. kerning) via cumulative substring widths — NOT a
	# constant width — so wide letters (W, M) don't overlap and narrow ones don't gap.
	var total_w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var arc_per_px := pixel_size * ARC_LETTER_SPACING / radius
	var total_arc := total_w * arc_per_px
	if total_arc > max_arc and total_arc > 0.0:
		var s := max_arc / total_arc  # shrink to fit the segment, keeping proportions
		pixel_size *= s
		arc_per_px *= s
		total_arc = max_arc

	for i in range(n):
		var left: float = font.get_string_size(text.substr(0, i), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var right: float = font.get_string_size(text.substr(0, i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var offset_px: float = (left + right) / 2.0 - total_w / 2.0  # glyph centre from text centre
		var angle := center_angle - offset_px * arc_per_px

		var ch := Label3D.new()
		ch.name = "Char%d" % i
		ch.text = text[i]
		ch.font = font  # render with the font we measured -> correct spacing
		ch.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		ch.no_depth_test = false
		ch.font_size = font_size
		ch.outline_size = 8
		ch.modulate = Color.WHITE
		ch.outline_modulate = Color(0.05, 0.05, 0.05)
		ch.pixel_size = pixel_size
		ch.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ch.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ch.position = Vector3(cos(angle) * radius, 0.0065, -sin(angle) * radius)
		ch.rotation = Vector3(-PI / 2, angle - PI / 2, 0)
		parent.add_child(ch)


## Draws a small radial divider tick on the ring at the given boundary angle.
func _create_ring_divider(parent: Node3D, inner: float, outer: float, angle: float, color: Color) -> void:
	var box := MeshInstance3D.new()
	box.name = "Divider"
	var m := BoxMesh.new()
	m.size = Vector3(outer - inner, 0.0012, 0.0008)  # spans the band, thin tangentially
	box.mesh = m
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	box.material_override = mat
	var mid := (inner + outer) / 2.0
	box.position = Vector3(cos(angle) * mid, 0.0055, -sin(angle) * mid)
	box.rotation = Vector3(0, angle, 0)  # align the box's length axis radially
	parent.add_child(box)


## Renders special-weapon rings for every model of a unit (spawn + after load).
func initialize_special_weapon_rings_for_unit(game_unit: GameUnit) -> void:
	for model in game_unit.models:
		_render_special_weapon_ring(model)


## Re-creates all dialog marker tokens for a unit (used after load), each at the
## correct scope (unit-wide vs per-model).
func initialize_marker_tokens_for_unit(game_unit: GameUnit) -> void:
	var seen: Dictionary = {}
	for model in game_unit.models:
		for marker_name in model.markers:
			if seen.has(marker_name):
				continue
			seen[marker_name] = true
			_render_token_for_unit_scoped(game_unit, marker_name)


## Adds/removes a dialog marker token on all models of a unit (remote sync). The
## marker data was already applied by the RPC; this stores color/value + renders.
## value >= 0 marks the marker as a counter and seeds its number on add.
func set_unit_marker_token(game_unit: GameUnit, marker_name: String, add: bool, color: Color = Color.WHITE, value: int = -1) -> void:
	for model in game_unit.models:
		_sync_marker_color_store(model, marker_name, color, add)
		if add and value >= 0:
			model.set_marker_value(marker_name, value)
	_render_token_for_unit_scoped(game_unit, marker_name)


## Adds/removes a dialog marker token on a single model (remote sync).
func set_model_marker_token(model: ModelInstance, marker_name: String, add: bool, color: Color = Color.WHITE, value: int = -1) -> void:
	_sync_marker_color_store(model, marker_name, color, add)
	if add and value >= 0:
		model.set_marker_value(marker_name, value)
	var unit := model.unit as GameUnit
	if unit:
		_render_token_for_unit_scoped(unit, marker_name)


## Updates a counter marker's value on all models of a unit (remote sync).
func set_unit_marker_value(game_unit: GameUnit, marker_name: String, value: int) -> void:
	game_unit.set_marker_value_on_all(marker_name, value)
	_render_token_for_unit_scoped(game_unit, marker_name)


## Updates a counter marker's value on a single model (remote sync).
func set_model_marker_value(model: ModelInstance, marker_name: String, value: int) -> void:
	model.set_marker_value(marker_name, value)
	var unit := model.unit as GameUnit
	if unit:
		_render_token_for_unit_scoped(unit, marker_name)


## Stores (add) or erases (remove) a remote custom-marker color on a model so
## _resolve_marker_color returns it; standard markers derive color from the name.
func _sync_marker_color_store(model: ModelInstance, marker_name: String, color: Color, add: bool) -> void:
	if not model:
		return
	if add and not UnitMarker.STANDARD_MARKERS.has(marker_name):
		model.marker_colors[marker_name] = color
	elif not add:
		model.marker_colors.erase(marker_name)


# === Transport(X) — radial intents (NML-105 S1) =============================================

## The battle log (wired by main like army_manager) — embark/disembark are RULE actions and log
## their line (rules-must-log); null-safe for tests/headless.
var battle_log: BattleLog = null

## "Reached" gate for the sandbox embark intent: the rule's move has already happened on the
## table by hand, so one alive model of the JOINED unit standing within the embark reach of a
## transport model counts as reaching it. The reach is epoch-selected in ONE place:
## OPRArmyManager.embark_reach_m() (1" at epoch 72, 2" from rules 3.6 on).


## Fill the menu context and append the transport items — "Embark" when a reachable friendly
## transport with space exists, one "Unload <unit>" per live cargo unit. Shared by the unit menu
## AND the model menu (a transport is usually a single-model unit).
func _append_transport_items(game_unit: GameUnit, context: Dictionary, items: Array) -> void:
	if army_manager == null or game_unit == null:
		return
	game_unit = CoreActivation.acting(game_unit)   # a joined Hero boards with its unit
	var targets := _embark_targets_for(game_unit)
	var economy := _activation_economy_on()
	# NML-953, the same defect on the other side of the door: a unit that already acted may not also
	# climb IN — right, and the whole Embark block used to disappear for it, so a transport standing
	# right there simply offered nothing. Greyed with the reason instead, and ONE entry rather than
	# one per vehicle: the refusal is about this unit, not about which truck it would have picked.
	if not targets.is_empty() and economy and game_unit.is_activated:
		items.append(RadialMenu.RadialMenuItem.new("embark_spent",
			"Embark — already activated", "▣", false,
			"%s has already used its activation this round, and embarking is a move action (%s). It can board next round." % [str(game_unit.unit_properties.get("name", "This unit")), OPRApiClient.rules_cite(RulesRegistry.system_of_unit(game_unit))]))
	elif not targets.is_empty():
		context["embark_targets"] = targets
		for ti in range(targets.size()):
			var target := targets[ti] as GameUnit
			var tname := str(target.unit_properties.get("name", "transport"))
			if bool(target.unit_properties.get("ambush_reserve", false)):
				# S1.5 (community #160): loading a transport that waits in Ambush reserve — the
				# unit deploys INSIDE and arrives with it.
				items.append(RadialMenu.RadialMenuItem.new("embark_%d" % ti,
					"Load into %s (reserve)" % tname, "▣", true,
					"Load into %s in Ambush reserve — the unit deploys inside and arrives with it (%s Transport)" % [tname, OPRApiClient.rules_cite(RulesRegistry.system_of_unit(game_unit))]))
			else:
				# #209: in a solo game embarking IS the unit's move action — the label says so
				# up front, the click is the confirmation. One entry per reachable transport:
				# the player picks the vehicle (maintainer find).
				items.append(RadialMenu.RadialMenuItem.new("embark_%d" % ti,
					"Embark: %s%s" % [tname, " — ends this unit's activation" if economy else ""], "▣", true,
					"Embark into %s — any move action; only one model needs to reach it (%s Transport)" % [tname, OPRApiClient.rules_cite(RulesRegistry.system_of_unit(game_unit))]))
	var cargo: Array = army_manager.cargo_units(game_unit)
	if not cargo.is_empty():
		context["cargo_units"] = cargo
		for i in range(cargo.size()):
			var cu := cargo[i] as GameUnit
			var cname := str(cu.unit_properties.get("name", "unit"))
			# NML-953 — the entry used to VANISH here. #209 is right that a cargo unit which already
			# spent its move action may not also hop out this round (GF v3.5.1 p.15: "can't both
			# embark/disembark as part of the same activation"), but it was enforced by a bare
			# `continue`: no entry, no reason, nothing. And loading IS the cargo's move action, so the
			# maintainer's own test sequence — embark in round 1 (TC-039), then unload (TC-040) —
			# always lands in this branch: "unload steht nicht im radial menü". A refusal the player
			# cannot see reads as a broken game, so the entry stays, greyed, and says why.
			if economy and cu.is_activated:
				items.append(RadialMenu.RadialMenuItem.new("unload_cargo_%d" % i,
					"Unload %s — already activated" % cname, "▢", false,
					"%s has already used its activation this round — embarking IS its move action, and a unit can't both embark and disembark in one activation (%s). It can exit next round." % [cname, OPRApiClient.rules_cite(RulesRegistry.system_of_unit(cu))]))
				continue
			items.append(RadialMenu.RadialMenuItem.new("unload_cargo_%d" % i,
				"Unload %s%s" % [cname, " — its move action (may shoot after)" if economy else ""], "▢", true,
				"Disembark this unit — an Advance exit: place fully within 6\", the shot window stays open (%s)" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(cu))))


## The transport this unit could embark into RIGHT NOW: same player, capacity gate ok, reached.
## S1.5 (community #160): during DEPLOYMENT the reach gate has a second door — a friendly
## transport set aside in AMBUSH RESERVE may be loaded without table reach ("Transports may
## deploy with units inside" / "units inside Transports are deployed at the same time as the
## Transport", GF v3.5.1 p.15): a reserve transport parks on the tray, so no table-reach is
## ever possible. Deployment-ONLY: in play, a reserve-embark would be a free un-deploy.
func _embark_targets_for(unit: GameUnit) -> Array:
	var out: Array = []
	if army_manager == null or unit == null or army_manager.transport_of(unit) != null:
		return out
	var pid := int(unit.unit_properties.get("player_id", 0))
	var deploying: bool = army_manager.is_deployment_phase()
	for t in army_manager.get_game_units_for_player(pid):
		var tr := t as GameUnit
		if tr == unit or army_manager.transport_capacity(tr) <= 0:
			continue
		if not bool(army_manager.can_embark(unit, tr).get("ok", false)):
			continue
		# ALL candidates, not the first hit — with two trucks in reach the player picks
		# the vehicle (maintainer find), mirroring the per-cargo unload list.
		if _joined_gap_to_m(unit, tr) <= OPRArmyManager.embark_reach_m():
			out.append(tr)
		elif deploying and bool(tr.unit_properties.get("ambush_reserve", false)):
			out.append(tr)
	return out


## Smallest base-edge gap (metres) between any alive model of `unit`'s joined chain and any
## alive model of `other`. INF when either side has no live node.
func _joined_gap_to_m(unit: GameUnit, other: GameUnit) -> float:
	var best := INF
	var chain: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		chain.append_array(unit.get_attached_heroes())
	for c in chain:
		var member := c as GameUnit
		if member == null:
			continue
		for m in member.get_alive_models():
			var mi := m as ModelInstance
			if mi.node == null or not is_instance_valid(mi.node):
				continue
			var ms := SeparationChecker.shape_for_model(mi)
			var mr: float = ms.bounding_radius() if ms != null else 0.0
			for om in other.get_alive_models():
				var oi := om as ModelInstance
				if oi.node == null or not is_instance_valid(oi.node):
					continue
				var os := SeparationChecker.shape_for_model(oi)
				var orr: float = os.bounding_radius() if os != null else 0.0
				best = minf(best, mi.node.global_position.distance_to(oi.node.global_position) - mr - orr)
	return best


func _embark_unit(context: Dictionary) -> void:
	var unit := CoreActivation.acting(context.get("game_unit") as GameUnit)
	var tr := context.get("embark_target") as GameUnit
	if unit == null or tr == null or army_manager == null:
		return
	if _refuse_foreign_activation(unit):
		return
	var gate: Dictionary = army_manager.can_embark(unit, tr)
	if not bool(gate.get("ok", false)):
		_transport_log("%s cannot embark: %s" % [str(unit.unit_properties.get("name", "unit")), str(gate.get("reason", ""))])
		return
	if not _transport_activation_open(unit, "embark"):
		return
	# #209 (p.15): "units can't both embark/disembark as part of the same activation" — an
	# Advance-exit leaves the unit unactivated (shot window open), so the same-round
	# re-embark needs its own gate.
	if _activation_economy_on() and army_manager != null \
			and int(unit.unit_properties.get("disembarked_round", -1)) == army_manager.current_round:
		_transport_log("%s disembarked this round — it can't embark again (one move action per activation, %s)" % [str(unit.unit_properties.get("name", "unit")), OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))])
		return
	if army_manager.set_unit_embarked(unit, tr, true):
		if undo_manager != null:   # aboard: Ctrl+Z cannot put the unit back on the table
			for member: GameUnit in [unit] + unit.get_attached_heroes():
				undo_manager.expire_move_takebacks(member.unit_id)
		if network_manager:
			network_manager.broadcast_unit_embark(unit.unit_id, tr.unit_id, true)
		# Rules 3.6 (EPOCH_73_V36): the line names the 2" reach the offer was made on; a reserve load has none.
		var rule_note := "%s Transport" % OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))
		if AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_73_V36:
			rule_note = "Transport, loaded in reserve" if bool(tr.unit_properties.get("ambush_reserve", false)) \
					else "Transport, a model stood within 2\" of it (base edge to base edge)"
		_travel_transport_log("%s embarks into %s (%d/%d spaces used) — %s" % [
			str(unit.unit_properties.get("name", "unit")), str(tr.unit_properties.get("name", "transport")),
			army_manager.transport_used_spaces(tr), army_manager.transport_capacity(tr), rule_note])
		_consume_transport_activation(unit, "embark")


## #210 (grilled 2026-07-30): the radial "Unload" opens the cursor-placement ghost — the
## unit's formation hangs at the mouse (R rotates, LMB commits inside the 6" zone, RMB/ESC
## keeps it inside). Headless/batch (tests, harness, AI) fall through to the direct placer.
func _begin_disembark_ghost(unit: GameUnit) -> void:
	if unit == null or army_manager == null:
		return
	if _refuse_foreign_activation(unit):
		return
	var tr := army_manager.transport_of(unit)
	if tr == null:
		return
	if not _transport_activation_open(unit, "disembark"):
		return
	if not places_at_cursor:
		_disembark_unit(unit)
		return
	if RegimentExitTable.is_block(army_manager, unit):
		_hang_block(unit, tr)
		return
	var spots: Array = army_manager.disembark_positions(tr, unit)
	if spots.is_empty():
		_disembark_unit(unit)   # no legal formation — the direct path owns its fallback chain
		return
	# The auto-formation as a cursor-relative SHAPE (chain order = assignment order).
	var centroid := Vector3.ZERO
	for p in spots:
		centroid += p as Vector3
	centroid /= float(spots.size())
	var chain: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		chain.append_array(unit.get_attached_heroes())
	var radii: Array = []
	for c in chain:
		var member := c as GameUnit
		if member == null:
			continue
		for m in member.get_alive_models():
			var sh := SeparationChecker.shape_for_model(m as ModelInstance)
			radii.append(sh.bounding_radius() if sh != null else SeparationChecker.DEFAULT_BASE_RADIUS_M)
	var shape: Array = []
	for i in range(mini(spots.size(), radii.size())):
		var sp := spots[i] as Vector3
		shape.append({"off": Vector2(sp.x - centroid.x, sp.z - centroid.z), "r": radii[i]})
	# Zone + blockers + bounds for the live validation.
	var t_model: ModelInstance = null
	for tm in tr.get_alive_models():
		if (tm as ModelInstance).node != null and is_instance_valid((tm as ModelInstance).node):
			t_model = tm as ModelInstance
			break
	if t_model == null:
		_disembark_unit(unit)
		return
	var t_shape := SeparationChecker.shape_for_model(t_model)
	var t_r: float = t_shape.bounding_radius() if t_shape != null else SeparationChecker.DEFAULT_BASE_RADIUS_M
	var zone_m: float = OPRArmyManager.DISEMBARK_ZONE_IN * 0.0254 + t_r
	var main_node := _exit_main()
	var om: Node = main_node.object_manager if main_node != null else null
	var rest: Array = om.enter_rest(true) if om != null else []
	var blockers: Array = []
	for g in army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu == null or chain.has(gu) or SoloController.off_field(gu):
			continue
		for m2 in gu.get_alive_models():
			var mi2 := m2 as ModelInstance
			if mi2.node != null and is_instance_valid(mi2.node) and not bool(mi2.node.get_meta("embarked", false)):
				var s2 := SeparationChecker.shape_for_model(mi2)
				blockers.append({"p": mi2.node.global_position,
					"r": (s2.bounding_radius() if s2 != null else SeparationChecker.DEFAULT_BASE_RADIUS_M)})
	if om != null:
		om.leave_rest(rest)
	var bounds := Rect2(-1000.0, -1000.0, 2000.0, 2000.0)
	if main_node != null and main_node.get("table") != null:
		var w: float = main_node.table.table_size.x * 0.3048
		var dd: float = main_node.table.table_size.y * 0.3048
		bounds = Rect2(-w / 2.0, -dd / 2.0, w, dd)
	var zone_c := RegimentExitTable.carrier_place(tr, main_node)
	var ghost := PlacementGhost.new()
	add_child(ghost)
	ghost.begin(shape, PlacementGhost.circle_zone(zone_c, zone_m), blockers, bounds,
		func(positions: Array) -> void: _disembark_unit(unit, positions), _stays_inside.bind(unit, tr))
	ghost.still_stands = _as_opened(unit)


## The placement at the cursor ends without an exit. Nothing is said when the unit is not aboard any more: its transport went meanwhile.
func _stays_inside(unit: GameUnit, tr: GameUnit) -> void:
	if army_manager.transport_of(unit) == tr:
		_transport_log("%s stays inside %s (placement cancelled)" % [unit.get_name(), tr.get_name()])


## Asked while `unit`'s way out hangs at the cursor: does the table stand as it stands now? The same transport where it is and living models, the
## same files of a block, the same round and open activation, a game that still runs at a table this player may change, and no newer placement.
func _as_opened(unit: GameUnit) -> Callable:
	var main_node := get_node("/root/Main")
	var tr := army_manager.transport_of(unit)
	var lies := func(m: ModelInstance) -> Variant: return m.node.global_transform if is_instance_valid(m.node) else null
	var now := func() -> Array:
		var block: Regiment = army_manager.regiments.get(unit.unit_id)
		return [army_manager.transport_of(unit), tr.get_alive_models().map(lies), block.tray.frontage if block != null and is_instance_valid(block.tray) else 0,
			army_manager.current_round, CoreActivation.session_open(unit.unit_id), match_finished.call(), main_node.hand_waits(), PlacementGhost.begun,
			([unit] + unit.get_attached_heroes()).map(func(u: GameUnit) -> Array: return u.get_alive_models())]
	var opened: Array = now.call()
	return func() -> bool: return now.call() == opened


## An AoF: Regiments block hangs at the cursor as a whole before it gets out. Without room the direct way says so.
func _hang_block(unit: GameUnit, tr: GameUnit) -> void:
	var ghost := RegimentExitGhost.new()
	add_child(ghost)
	if ghost.hang(get_node("/root/Main"), unit, tr, func(spot: Dictionary) -> void: _disembark_unit(unit, [], spot), _stays_inside.bind(unit, tr)):
		ghost.still_stands = _as_opened(unit)
	else:
		ghost.free()
		_disembark_unit(unit)


func _exit_main() -> Node:
	return get_parent() if get_parent() != null and "object_manager" in get_parent() else get_node_or_null("/root/Main")


## `override_spots`: where loose models were placed. `judged`: where the player placed a block, the core's answer (`RegimentExitTable.judge`).
## A block never takes the spots of loose models.
func _disembark_unit(unit: GameUnit, override_spots: Array = [], judged := {}) -> void:
	if unit == null or army_manager == null:
		return
	if _refuse_foreign_activation(unit):
		return
	var tr := army_manager.transport_of(unit)
	if tr == null:
		return
	if not _transport_activation_open(unit, "disembark"):
		return
	if RegimentExitTable.is_block(army_manager, unit):
		var main_node := _exit_main()
		override_spots = RegimentExitTable.leave(main_node, unit, tr) if judged.is_empty() else RegimentExitTable.put(main_node, unit, tr, judged)
		if override_spots.is_empty():
			return
	if army_manager.set_unit_embarked(unit, null, false, Vector3.INF, override_spots):
		var economy := _activation_economy_on()
		# #209 correction (maintainer rules check): exiting is "any move action" (p.15) and an
		# ADVANCE may shoot after moving (p.7) — so the exit leaves the shot window OPEN. The
		# activation ends the normal way (the shot, or the player's hand-over); what the round
		# forbids is embarking again (gate above). Only the exit round is stamped here.
		# The exit is a move of this unit: `exit_move_round` holds until its activation ends (GameUnit.activate).
		for member: GameUnit in [unit] + unit.get_attached_heroes() if economy else []:   # a joined hero got out and moved with it
			for key in TransportExit.MARKS:
				member.unit_properties[key] = army_manager.current_round
		var start := CoreActivation.note_exit(get_node_or_null("/root/Main"), unit, tr)
		if network_manager:
			network_manager.broadcast_unit_embark(unit.unit_id, tr.unit_id, false, TransportExit.of(unit, start))
		if economy:
			_travel_transport_log("%s disembarks from %s (Advance exit, fully within 6\") — it may still shoot this activation (%s)" % [
				str(unit.unit_properties.get("name", "unit")), str(tr.unit_properties.get("name", "transport")), OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))])
		else:
			_travel_transport_log("%s disembarks from %s — %s Transport" % [
				str(unit.unit_properties.get("name", "unit")), str(tr.unit_properties.get("name", "transport")), OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))])


## #209 — whether the transport activation economy is running. Embark/disembark are "any move
## action" then (GF v3.5.1 p.15), so they consume the acting unit's activation; during
## deployment's reserve loading nothing is consumed, like dice and rulers. Solo, MP and a local
## table for two people with rules on Automatic (audit row 48 — the flag is the same bookkeeping
## a player could already set by hand via the manual Activate toggle; no turn-order enforcement
## is implied), but NOT the free offline sandbox: there the transport move stays free, exactly
## as before.
func _activation_economy_on() -> bool:
	if army_manager != null and army_manager.is_deployment_phase():
		return false
	if network_manager != null and network_manager.is_multiplayer_active():
		return true
	var main_node := get_node_or_null("/root/Main")
	return main_node != null and main_node.has_method("_solo_alternation_active") \
			and (main_node._solo_alternation_active() or main_node._solo_engine_automatic())


## The unit may still spend its activation on a transport move (#209). Refusal is logged —
## a silently dead menu entry reads as a bug.
func _transport_activation_open(unit: GameUnit, verb: String) -> bool:
	if _refuse_computers_passenger(unit):
		return false
	if not _activation_economy_on() or not unit.is_activated:
		return true
	_transport_log("%s has already activated this round — %s is a move action (%s)" % [
		str(unit.unit_properties.get("name", "unit")), verb, OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))])
	return false


func _computers_passenger(unit: GameUnit) -> bool:
	return unit != null and _is_ai_unit(unit) and not army_manager.is_deployment_phase()


## The door behind the wheel: said in the log and on the toast, before anything of the activation has begun.
func _refuse_computers_passenger(unit: GameUnit) -> bool:
	if not _computers_passenger(unit):
		return false
	var main_node := get_node_or_null("/root/Main")
	if main_node != null:
		main_node.hotseat_log_refusal(AI_UNIT_TRANSPORT_REFUSAL)
		main_node._solo_show_toast(AI_UNIT_TRANSPORT_REFUSAL)
	return true


## #209 — the transport move WAS the unit's activation: mark it, say it, and hand over (the
## same unit_activated signal the attack flow emits, so the AI's reply turn runs).
func _consume_transport_activation(unit: GameUnit, verb: String) -> void:
	if not _activation_economy_on() or unit.is_activated:
		return
	unit.activate(army_manager.current_round if army_manager != null else 1)
	_transport_log("%s spends its activation to %s (any move action — %s)" % [
		str(unit.unit_properties.get("name", "unit")), verb, OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))])
	activation_committed.emit(unit)
	var main_node := get_node_or_null("/root/Main")
	var slot := int(unit.unit_properties.get("player_id", 1))
	var coordinating := await _finish_table_activation(main_node, unit, slot)
	if coordinating and not unit.is_activated:
		return
	if network_manager and not coordinating:
		network_manager.broadcast_unit_activation(unit)
	unit_activated.emit(unit)


## #338: the passenger spends its activation INSIDE the transport — the legal "do
## nothing, stay embarked" choice. Same economy door as every transport move; outside
## a running game there is nothing to spend and the click just gets its feedback line.
func _stay_embarked(unit: GameUnit) -> void:
	if unit == null or army_manager == null or army_manager.transport_of(unit) == null:
		return
	if _refuse_foreign_activation(unit):
		return
	if not _transport_activation_open(unit, "stay aboard"):
		return
	var main_node := get_node_or_null("/root/Main")   # one-core P3 step 62: staying aboard spends the activation
	if main_node != null and main_node.has_method("core_door_refused") and main_node.call("core_door_refused", unit):
		return
	if _activation_economy_on():
		_consume_transport_activation(unit, "stay aboard")
	else:
		_transport_log("%s stays aboard" % str(unit.unit_properties.get("name", "unit")))


func _transport_log(msg: String) -> void:
	if battle_log != null:
		battle_log.log_event(BattleLog.Category.MOVEMENT, msg, false)


## NML-962: a transport APPLICATION the opponent must read (embark, disembark, unload) goes
## through main's #291 channel. _transport_log above stays the local-only door for the prompt
## lines and for the lines other channels already carry (activation spend, the wreck replay) —
## never re-route it. The hop climbs to the channel owner and fails silent without one (bare
## controller — the wreck guard test pins that).
func _travel_transport_log(msg: String) -> void:
	var n: Node = self
	while n != null and not n.has_method("_log_rule_event"):
		n = n.get_parent()
	if n == null:
		n = get_node_or_null("/root/Main")
	if n != null and n.has_method("_log_rule_event"):
		n._log_rule_event(BattleLog.Category.MOVEMENT, msg, false)
		return
	_transport_log(msg)


## NML-105 — the destroyed-transport spill's VISIBLE half (state happened in the army manager):
## Shaken marker + MP marker broadcast per spilled unit, and the rules-must-log line.
##
## NML-954: the maintainer asked why the game makes HIM roll the dangerous terrain test. It does,
## and it is right to — but the old line only ordered the roll without saying which rule ordered
## it, so the demand read as a quirk of the app instead of as the first of the rule's three. The
## line now QUOTES Transport and names all three consequences in the order the rule lists them,
## and it says who rolls: NACHTMAHR's own cargo is rolled by the engine (nobody else can), yours
## stays in your hand like every other dangerous terrain test in the game.
func _on_transport_cargo_spilled(transport: GameUnit, spilled: Array) -> void:
	for u in spilled:
		var unit := u as GameUnit
		if unit == null:
			continue
		_update_shaken_markers(unit)
		if network_manager:
			network_manager.broadcast_unit_marker(unit, "ShakenMarker", true)
			_tell_spill.call_deferred(transport, unit, network_manager.table_number.sorts)   # behind the wounds: ahead of them the others would unload a whole transport
		var cite_unit := OPRApiClient.rules_cite(RulesRegistry.system_of_unit(unit))
		var cite_transport := OPRApiClient.rules_cite(RulesRegistry.system_of_unit(transport))
		var dice_duty := ("NACHTMAHR rolls its test now (one die per model, Tough(X) rolls X — %s)" % cite_unit) \
			if _is_ai_unit(unit) else ("take a Dangerous Terrain test now (one die per model, Tough(X) rolls X, a 1 wounds — %s)" % cite_unit)
		var msg := ("%s is destroyed — %s Transport: \"units inside must take a dangerous terrain test, " \
			+ "are Shaken, and must be placed fully within 6\" of the transport before it's removed\". " \
			+ "%s: placed fully within 6\" of the wreck, is SHAKEN, %s") % [
			str(transport.unit_properties.get("name", "transport")), cite_transport,
			str(unit.unit_properties.get("name", "unit")), dice_duty]
		# NML-957 step 6: this line stays LOCAL — both machines replay the spill through the
		# wounds sync, so a broadcast copy would arrive twice on every screen (exclusion 1).
		_transport_log(msg)
	var main_node := get_node_or_null("/root/Main")
	var table: Variant = main_node.get("_table_generation") if main_node != null else null
	for u in spilled:
		var unit := u as GameUnit
		if unit == null or _is_ai_unit(unit) or DisplayServer.get_name() == "headless" or RegimentExitTable.is_block(army_manager, unit) \
				or (main_node != null and main_node.get("_table_generation") != table) \
				or (network_manager != null and network_manager.is_multiplayer_active() \
				and int(unit.unit_properties.get("player_id", 1)) != network_manager.get_my_player_slot()):
			continue
		await _offer_spill_ghost(transport, unit)


## Each table has looked for a place beside the wreck by itself, and a base that lies elsewhere there finds another one. Where `unit`
## stands at its own seat's table (the computer's: the host's) holds at all of them. A Sort Table since then (`sorts`) has the last word.
func _tell_spill(transport: GameUnit, unit: GameUnit, sorts: int) -> void:
	if network_manager.table_number.sorts == sorts and network_manager.is_multiplayer_active() and army_manager.transport_of(unit) == null and (network_manager.is_host if _is_ai_unit(unit) \
			else int(unit.unit_properties.get("player_id", 1)) == network_manager.get_my_player_slot()):
		network_manager.broadcast_unit_embark(unit.unit_id, transport.unit_id, false, TransportExit.of(unit))


## #210 — the wreck-spill reposition pass: the standard formation-at-cursor ghost after the auto
## placement; ESC / right-click confirms the auto formation, a legal LMB drop repositions in the 6" ring.
func _offer_spill_ghost(transport: GameUnit, unit: GameUnit) -> void:
	if transport == null or unit == null or army_manager == null:
		return
	var chain: Array = [unit]
	if unit.has_method("get_attached_heroes"):
		chain.append_array(unit.get_attached_heroes())
	var nodes: Array = []
	var shape: Array = []
	for c in chain:
		var member := c as GameUnit
		if member == null:
			continue
		for m in member.get_alive_models():
			var mi := m as ModelInstance
			if mi.node == null or not is_instance_valid(mi.node):
				continue
			var sh := SeparationChecker.shape_for_model(mi)
			nodes.append(mi.node)
			shape.append({"r": (sh.bounding_radius() if sh != null else SeparationChecker.DEFAULT_BASE_RADIUS_M)})
	if nodes.is_empty():
		return
	var t_model = null
	for tm in transport.models:
		if tm.node != null and is_instance_valid(tm.node):
			t_model = tm
			break
	if t_model == null:
		return
	var main_node := _exit_main()
	var anchor := RegimentExitTable.carrier_place(transport, main_node)
	var t_shape := SeparationChecker.shape_for_model(t_model)
	var t_r: float = t_shape.bounding_radius() if t_shape != null else SeparationChecker.DEFAULT_BASE_RADIUS_M
	var centroid := Vector3.ZERO
	for n in nodes:
		centroid += (n as Node3D).global_position
	centroid /= float(nodes.size())
	for i in nodes.size():
		var n := nodes[i] as Node3D
		(shape[i] as Dictionary)["off"] = Vector2(n.global_position.x - centroid.x, n.global_position.z - centroid.z)
	var om: Node = main_node.object_manager if main_node != null else null
	var rest: Array = om.enter_rest(true) if om != null else []
	var blockers: Array = []
	for g in army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu == null or chain.has(gu) or SoloController.off_field(gu):
			continue
		for m2 in gu.get_alive_models():
			var mi2 := m2 as ModelInstance
			if mi2.node != null and is_instance_valid(mi2.node) and not bool(mi2.node.get_meta("embarked", false)):
				var s2 := SeparationChecker.shape_for_model(mi2)
				blockers.append({"p": mi2.node.global_position, "r": (s2.bounding_radius() if s2 != null else SeparationChecker.DEFAULT_BASE_RADIUS_M)})
	if om != null:
		om.leave_rest(rest)
	var tsize: Vector2 = (main_node.table.table_size * 0.3048) if main_node != null and main_node.get("table") != null else Vector2(2000.0, 2000.0)
	var bounds := Rect2(-tsize.x / 2.0, -tsize.y / 2.0, tsize.x, tsize.y)
	var state := {"done": false, "pos": []}
	var table: Variant = main_node.get("_table_generation") if main_node != null else null
	var ghost := PlacementGhost.new()
	add_child(ghost)
	ghost.begin(shape, PlacementGhost.circle_zone(anchor, OPRArmyManager.DISEMBARK_ZONE_IN * 0.0254 + t_r), blockers, bounds,
		func(positions: Array) -> void:
			(state["pos"] as Array).assign(positions)
			state["done"] = true,
		func() -> void: state["done"] = true)
	while not state["done"] and is_inside_tree():
		await PromptCard.next_frame(self)
	if not is_inside_tree() or (main_node != null and main_node.get("_table_generation") != table):
		return   # left the tree (End Battle), or the table is sorted or replaced: nobody stands beside a wreck — keep the automatic formation
	if (state["pos"] as Array).is_empty():
		_transport_log("%s keeps its automatic formation beside the wreck" % str(unit.unit_properties.get("name", "unit")))
		return
	for i in mini(nodes.size(), (state["pos"] as Array).size()):
		var n2 := nodes[i] as Node3D
		n2.global_position = (state["pos"] as Array)[i] as Vector3
		if network_manager != null and network_manager.is_multiplayer_active() and n2.has_meta("network_id"):
			network_manager.broadcast_move(n2.get_meta("network_id"), n2.global_position)
	_transport_log("%s re-forms beside the wreck" % str(unit.unit_properties.get("name", "unit")))


## Whether a unit belongs to the solo AI — asked through the same /root/Main hop
## _activation_economy_on() uses, so this controller keeps knowing nothing about solo internals.
func _is_ai_unit(unit: GameUnit) -> bool:
	var main_node := get_node_or_null("/root/Main")
	return main_node != null and main_node.has_method("_solo_is_ai_unit") \
			and bool(main_node._solo_is_ai_unit(unit))
