extends GdUnitTestSuite
## E2E (#1828): the player switch for engine-executed move/attack verbs (Charge, Advance & Shoot,
## Rush). Off by default on a fresh profile; toggled in Settings > Gameplay; persisted through
## GraphicsSettings; reset by Reset this page. Online, the verbs appear only when the player
## switched them on AND the room is Automatic or co-op (never on by default or in a Manual room).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const AUTO_IDS := ["solo_auto_charge", "solo_auto_advance", "solo_auto_rush"]
const TOGGLE_LABEL := "Assisted Move and Attack"
const SETTING_FIELD := "auto_action_verbs"
const OPEN_AT := Vector2(960, 520)

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: Node
var _had_setting := false
var _saved_setting := false


func _has_setting(obj: Object) -> bool:
	for p: Dictionary in obj.get_property_list():
		if str(p.get("name", "")) == SETTING_FIELD:
			return true
	return false


func before_test() -> void:
	_had_setting = _has_setting(GraphicsSettings)
	_saved_setting = bool(GraphicsSettings.get(SETTING_FIELD)) if _had_setting else false
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1


func after_test() -> void:
	if _had_setting:
		GraphicsSettings.set(SETTING_FIELD, _saved_setting)
		GraphicsSettings.save_settings()
	if _main != null:
		CoreActivation.reset_all(_main)
	_end_session()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _end_session() -> void:
	if _main != null and _real_net != null:
		_main.network_manager = _real_net
	if _net != null:
		_net.free()
		_net = null


func _fake_session(my_slot: int, host: bool) -> void:
	_end_session()
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func get_my_player_slot() -> int:\n\treturn %d\n" % my_slot \
		+ "func _validate_rpc_ready(_context: String = \"\") -> bool:\n\treturn true\n" \
		+ "func _remote_call(_method: String, _args: Array, _target_peer: int = 0) -> void:\n\tpass\n" \
		+ "func send_command(_type: String, _payload: Variant = {}, _target_peer: int = 0) -> bool:\n\treturn true\n"
	assert_int(src.reload()).is_equal(OK)
	_net = src.new()
	_net.is_host = host
	_net.army_manager = _main.opr_army_manager
	_main.network_manager = _net


func _unit(pid: int, unit_name: String, at: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [at, at + Vector3(0.03, 0.0, 0.0)])
	for m in u.models:
		(m as ModelInstance).node.set_meta("model_instance", m)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _nodes(u: GameUnit) -> Array:
	var out: Array = []
	for m in u.models:
		out.append((m as ModelInstance).node)
	return out


func _open_radial_ids(u: GameUnit) -> Array:
	_main.object_manager.context_menu_requested.emit(OPEN_AT, _nodes(u))
	await get_tree().create_timer(0.2).timeout
	await _runner.simulate_frames(2)
	var m: RadialMenu = _main.radial_menu_controller.radial_menu
	var out: Array = []
	for it in m._items:
		out.append(str((it as RadialMenu.RadialMenuItem).id))
	var tier = m.get("_tier")
	for it in (tier if tier != null else []):
		out.append(str((it as RadialMenu.RadialMenuItem).id))
	m.close()
	await _runner.simulate_frames(2)
	return out


func test_fresh_profile_defaults_to_off_and_persists_round_trip() -> void:
	var fresh: Object = (GraphicsSettings.get_script() as Script).new()
	var exists := _has_setting(fresh)
	var default_val := bool(fresh.get(SETTING_FIELD)) if exists else true
	fresh.free()
	assert_bool(exists).override_failure_message("GraphicsSettings has no %s field" % SETTING_FIELD).is_true()
	assert_bool(default_val).override_failure_message("fresh profile must default %s to false" % SETTING_FIELD).is_false()
	if not exists:
		return
	GraphicsSettings.set(SETTING_FIELD, true)
	GraphicsSettings.save_settings()
	GraphicsSettings.set(SETTING_FIELD, false)
	GraphicsSettings.load_settings()
	assert_bool(bool(GraphicsSettings.get(SETTING_FIELD))) \
		.override_failure_message("%s did not persist across save/load" % SETTING_FIELD).is_true()
	GraphicsSettings.set(SETTING_FIELD, false)
	GraphicsSettings.save_settings()
	GraphicsSettings.set(SETTING_FIELD, true)
	GraphicsSettings.load_settings()
	assert_bool(bool(GraphicsSettings.get(SETTING_FIELD))) \
		.override_failure_message("%s=false did not persist across save/load" % SETTING_FIELD).is_false()


func test_setting_off_hides_verbs_everywhere(timeout := 120000) -> void:
	if _had_setting:
		GraphicsSettings.set(SETTING_FIELD, false)
	var squad := _unit(1, "Wardens", Vector3(-0.3, 0.0, 0.0))
	_unit(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	# Solo after Activate
	SoloHarness.start(_main, [2])
	assert_bool(await E2EBoot.start_activation(_main, squad)).is_true()
	assert_bool(_main.solo_auto_eligible(squad)).is_true()
	assert_bool(_main.solo_auto_available(squad)).override_failure_message("off in solo must hide verbs").is_false()
	var solo_ids := await _open_radial_ids(squad)
	for id: String in AUTO_IDS:
		assert_bool(solo_ids.has(id)).override_failure_message("off in solo still offered %s" % id).is_false()
	CoreActivation.reset_all(_main)
	# Online agreed Automatic room
	_main.solo_ai_slots = {}
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_fake_session(1, true)
	assert_bool(_main.solo_auto_eligible(squad)).is_true()
	assert_bool(_main.solo_auto_available(squad)) \
		.override_failure_message("off in online Automatic room must hide verbs").is_false()
	var mp_ids := await _open_radial_ids(squad)
	for id: String in AUTO_IDS:
		assert_bool(mp_ids.has(id)).override_failure_message("off in online room still offered %s" % id).is_false()
	# Online Manual room
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	assert_bool(_main.solo_auto_available(squad)).is_false()
	_end_session()
	# Hotseat Automatic table
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	assert_bool(_main.solo_auto_eligible(squad)).is_true()
	assert_bool(_main.solo_auto_available(squad)) \
		.override_failure_message("off in hotseat Automatic must hide verbs").is_false()


func test_setting_on_in_solo_offers_the_three_verbs_on_the_radial(timeout := 120000) -> void:
	assert_bool(_had_setting).override_failure_message("GraphicsSettings has no %s field" % SETTING_FIELD).is_true()
	if not _had_setting:
		return
	GraphicsSettings.set(SETTING_FIELD, true)
	var squad := _unit(1, "Wardens", Vector3(-0.3, 0.0, 0.0))
	_unit(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	SoloHarness.start(_main, [2])
	# Still gated on Activate in local solo
	assert_bool(_main.solo_auto_available(squad)) \
		.override_failure_message("Activate must still be required before offering verbs in solo").is_false()
	assert_bool(await E2EBoot.start_activation(_main, squad)).is_true()
	assert_bool(_main.solo_auto_available(squad)) \
		.override_failure_message("setting ON + solo after Activate must offer verbs").is_true()
	var offered := await _open_radial_ids(squad)
	for id: String in AUTO_IDS:
		assert_bool(offered.has(id)).override_failure_message("solo radial missing %s (got %s)" % [id, str(offered)]).is_true()
	# Switching back OFF immediately hides them
	GraphicsSettings.set(SETTING_FIELD, false)
	assert_bool(_main.solo_auto_available(squad)).is_false()
	var hidden := await _open_radial_ids(squad)
	for id: String in AUTO_IDS:
		assert_bool(hidden.has(id)).override_failure_message("switching off still offered %s" % id).is_false()


func test_setting_on_online_room_requires_automatic_or_coop(timeout := 120000) -> void:
	assert_bool(_had_setting).override_failure_message("GraphicsSettings has no %s field" % SETTING_FIELD).is_true()
	if not _had_setting:
		return
	GraphicsSettings.set(SETTING_FIELD, true)
	var mine := _unit(1, "Wardens", Vector3(-0.3, 0.0, 0.0))
	var other := _unit(2, "Raiders", Vector3(0.3, 0.0, 0.0))
	_main.solo_ai_slots = {}
	_fake_session(1, true)
	# Online room that is NOT Automatic (Manual) -> NO verbs even when setting is ON
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	assert_bool(_main.solo_auto_available(mine)) \
		.override_failure_message("online Manual room must never offer verbs even with setting ON").is_false()
	var manual_ids := await _open_radial_ids(mine)
	for id: String in AUTO_IDS:
		assert_bool(manual_ids.has(id)).override_failure_message("online Manual room offered %s" % id).is_false()
	# Online agreed Automatic room -> own units offered, opponent's never
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	assert_bool(_main.solo_auto_available(mine)) \
		.override_failure_message("online Automatic room with setting ON must offer own unit").is_true()
	assert_bool(_main.solo_auto_available(other)) \
		.override_failure_message("online Automatic room must never offer opponent unit").is_false()
	var auto_ids := await _open_radial_ids(mine)
	for id: String in AUTO_IDS:
		assert_bool(auto_ids.has(id)).override_failure_message("online Automatic radial missing %s" % id).is_true()
	# Online co-op (AI seat present) -> own unit offered, other human's not
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_main.solo_ai_slots = {3: true}
	_unit(3, "Drones", Vector3(0.5, 0.0, 0.0))
	assert_bool(_main.solo_auto_available(mine)).is_true()
	assert_bool(_main.solo_auto_available(other)).is_false()
	_end_session()


func test_settings_gameplay_toggle_switches_persists_and_resets() -> void:
	var panel: Node = _main.lighting_panel
	var page: Node = panel._page("Gameplay")
	var toggle: CheckButton = null
	for n: Node in page.find_children("*", "CheckButton", true, false):
		if (n as Button).text == TOGGLE_LABEL:
			toggle = n as CheckButton
	assert_object(toggle).override_failure_message("Settings > Gameplay has no '%s' toggle" % TOGGLE_LABEL).is_not_null()
	if toggle == null:
		return
	var help: Dictionary = panel.get_script().get_script_constant_map().get("HELP", {})
	var help_text := str(help.get(TOGGLE_LABEL, ""))
	assert_str(help_text).override_failure_message("no HELP line for '%s'" % TOGGLE_LABEL).is_not_empty()
	assert_str(help_text.to_lower()).override_failure_message("HELP line must mention Automatic online rooms: %s" % help_text) \
		.contains("automatic")
	for surface: String in [toggle.text, toggle.tooltip_text, help_text]:
		assert_str(surface.to_lower()).override_failure_message("working name 'Automodus' leaked into UI text: %s" % surface) \
			.not_contains("automodus")
	# Default OFF -> toggle ON -> persists -> reset_page("Gameplay") restores OFF
	GraphicsSettings.set(SETTING_FIELD, false)
	toggle.button_pressed = false
	toggle.button_pressed = true
	assert_bool(bool(GraphicsSettings.get(SETTING_FIELD))) \
		.override_failure_message("toggling '%s' ON did not update GraphicsSettings" % TOGGLE_LABEL).is_true()
	var cfg := ConfigFile.new()
	assert_int(cfg.load("user://graphics_settings.cfg")).is_equal(OK)
	assert_bool(bool(cfg.get_value("graphics", SETTING_FIELD, false))) \
		.override_failure_message("toggling '%s' ON did not save to config" % TOGGLE_LABEL).is_true()
	panel.reset_page("Gameplay")
	assert_bool(bool(GraphicsSettings.get(SETTING_FIELD))) \
		.override_failure_message("reset_page('Gameplay') did not restore %s to false" % SETTING_FIELD).is_false()
	assert_bool(toggle.button_pressed).is_false()
