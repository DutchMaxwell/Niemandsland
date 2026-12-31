extends GdUnitTestSuite
## E2E proof for co-op C6b (partner opt-in boost question):
## - P1 casts with 0 own spare tokens while partner P2 (remote peer) holds 2 tokens within 18":
##   no boost card opens for P1; P2 is asked ONCE via owner choice ("boost:0:<caster>:2"); P2 answers "1"
##   and only P2's caster spends 1 token, improving the cast roll 4+ -> 3+.
## - Partner declining ("0") or absent leaves P2's tokens untouched and resolves at 4+.
## - Both P1 and P2 boosting each answer ONCE on their own card/machine; combined boost improves 4+ -> 2+.
## - Non-co-op control never asks P2 to boost P1's cast.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RulesFacade := preload("res://test/support/coop_rules_facade.gd")
const INCH := 0.0254
const HOST_PEER := 1
const GUEST_PEER := 42
const AI_SLOT := 3


class FakeNet extends "res://scripts/network_manager.gd":
	var my_slot := 1
	var my_peer := HOST_PEER
	var active := true
	var human_slots: Array[int] = [1, 2]
	var sent: Array = []

	func is_multiplayer_active() -> bool:
		return active

	func _validate_rpc_ready(_context: String = "") -> bool:
		return active

	func slot_has_human_peer(slot: int) -> bool:
		return human_slots.has(slot)

	func get_my_peer_id() -> int:
		return my_peer

	func get_my_player_slot() -> int:
		return my_slot

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append([type, payload, target_peer])
		return true

	func _remote_call(_method: String, _args: Array, _target_peer: int = 0) -> void:
		pass


var _runner: GdUnitSceneRunner
var _main: Node
var _real_net: Node
var _fake: FakeNet
var _root_before: Array
var _epoch_before: int


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_epoch_before = AiActRecorder.rules_epoch
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_fake = auto_free(FakeNet.new())
	_fake.is_host = true
	_fake.peer_to_slot = {HOST_PEER: 1, GUEST_PEER: 2}
	_fake.player_names = {HOST_PEER: "Host", GUEST_PEER: "Guest"}
	_fake.army_manager = _main.opr_army_manager
	_main.network_manager = _fake
	_main.radial_menu_controller.network_manager = _fake
	_main.object_manager._network_manager = _fake
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.solo_ai_slots = {AI_SLOT: true}
	_main.solo_coop_table = true
	SoloHarness.start(_main, [AI_SLOT], 1)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	AiActRecorder.rules_epoch = 199


func after_test() -> void:
	if is_instance_valid(_main):
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		_main.radial_menu_controller.network_manager = _real_net
		_main.object_manager._network_manager = _real_net
	AiActRecorder.rules_epoch = _epoch_before
	await E2EBoot.settle(get_tree())
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _make_caster(pid: int, uname: String, x_in: float, tokens: int) -> GameUnit:
	var rules: Array = ["Caster(%d)" % maxi(tokens, 1)] if tokens > 0 else []
	var u := ParityTable._make_unit(_main, {
		"player": pid, "name": uname, "models": 1, "tough": 1,
		"quality": 4, "defense": 4, "x_in": x_in, "z_step_in": 1.2,
		"game_system": "aof", "faction_folder": "dwarves", "rules": rules,
	}, {})
	(u.models[0] as ModelInstance).node.global_position = Vector3(x_in * INCH, 0.0, 0.0)
	u.casts_current = tokens
	return u


func _choice_frames() -> Array:
	var out: Array = []
	for f in _fake.sent:
		if f is Array and str(f[0]) == "request_roll" and f[1] is Dictionary:
			var p: Dictionary = f[1]
			if p.get("ask", {}) is Dictionary and (p["ask"] as Dictionary).has("choice"):
				out.append({"to": int(f[2]), "p": p})
	return out


func _boost_card() -> PromptCard:
	for n in _main.get_children():
		if n is InterferenceDialog and not n.is_queued_for_deletion():
			for c in n.get_children():
				if c is PromptCard and (c as PromptCard).title == "Boost your cast?":
					return c
	return null


func _log_since(start: int) -> String:
	var t := ""
	for e in _main.battle_log.entries().slice(start):
		t += str((e as Dictionary)["text"]) + "\n"
	return t


func test_partner_is_asked_once_to_boost_p1_cast_and_pays_only_own_token(timeout := 120000) -> void:
	_main.seed_tray_rng(5)
	var p1 := _make_caster(1, "P1 Seer", 0.0, 1)
	var p2 := _make_caster(2, "P2 Ally", 6.0, 2)
	var foe := _make_caster(AI_SLOT, "P3 Foe", 12.0, 0)
	var since: int = _main.battle_log.entries().size()
	var local_boost_cards := 0
	var done := [false]
	(func() -> void:
		await E2EBoot.start_activation(_main, p1)
		await SoloHarness.cast(_main, p1, {"name": "Rune of Spite", "threshold": 1}, [foe])
		done[0] = true).call()
	var answered := {}
	for _i in 300:
		if done[0]:
			break
		var card := _boost_card()
		if card != null:
			local_boost_cards += 1
			card.resolve(0)
		for f in _choice_frames():
			var p: Dictionary = f["p"]
			if not answered.has(int(p["req"])):
				answered[int(p["req"])] = true
				SoloHarness.owner_roll_result(_main, int(p["req"]), ["1"])
		await get_tree().process_frame
	var text := _log_since(since)
	assert_bool(done[0]).override_failure_message("cast did not resolve:\n%s" % text).is_true()
	assert_int(local_boost_cards).override_failure_message("P1 had 0 spare tokens so no local boost card may open").is_equal(0)
	var asked := _choice_frames()
	var ids: Array = asked.map(func(f: Dictionary) -> String: return str(((f["p"] as Dictionary)["ask"]["choice"] as Dictionary)["id"]))
	assert_array(ids).override_failure_message("partner P2 must be asked exactly once for boost: %s" % str(ids)) \
		.is_equal(["boost:0:%s:2" % p1.unit_id])
	if not asked.is_empty():
		assert_int(int(asked[0]["to"])).is_equal(GUEST_PEER)
	assert_int(p1.casts_current).is_equal(0)
	assert_int(p2.casts_current).override_failure_message("partner P2's caster should spend 1 token:\n%s" % text).is_equal(1)
	assert_str(text).contains("needs 3+ (1 token, +1 boost)")


func test_partner_declining_or_absent_leaves_partner_tokens_untouched(timeout := 120000) -> void:
	_main.seed_tray_rng(9)
	var p1 := _make_caster(1, "P1 Seer", 0.0, 1)
	var p2 := _make_caster(2, "P2 Ally", 6.0, 2)
	var foe := _make_caster(AI_SLOT, "P3 Foe", 12.0, 0)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	(func() -> void:
		await E2EBoot.start_activation(_main, p1)
		await SoloHarness.cast(_main, p1, {"name": "Rune of Spite", "threshold": 1}, [foe])
		done[0] = true).call()
	var answered := {}
	for _i in 300:
		if done[0]:
			break
		for f in _choice_frames():
			var p: Dictionary = f["p"]
			if not answered.has(int(p["req"])):
				answered[int(p["req"])] = true
				SoloHarness.owner_roll_result(_main, int(p["req"]), ["0"])
		await get_tree().process_frame
	var text := _log_since(since)
	assert_bool(done[0]).is_true()
	assert_int(_choice_frames().size()).is_equal(1)
	assert_int(p2.casts_current).is_equal(2)
	assert_str(text).contains("needs 4+ (1 token)")


func test_both_partners_boost_each_asked_once_for_combined_bonus(timeout := 120000) -> void:
	_main.seed_tray_rng(11)
	var p1 := _make_caster(1, "P1 Seer", 0.0, 2)
	var p2 := _make_caster(2, "P2 Ally", 6.0, 2)
	var foe := _make_caster(AI_SLOT, "P3 Foe", 12.0, 0)
	var since: int = _main.battle_log.entries().size()
	var local_cards := 0
	var done := [false]
	(func() -> void:
		await E2EBoot.start_activation(_main, p1)
		await SoloHarness.cast(_main, p1, {"name": "Rune of Spite", "threshold": 1}, [foe])
		done[0] = true).call()
	var answered := {}
	for _i in 300:
		if done[0]:
			break
		var card := _boost_card()
		if card != null:
			local_cards += 1
			card.resolve(1)
		for f in _choice_frames():
			var p: Dictionary = f["p"]
			if not answered.has(int(p["req"])):
				answered[int(p["req"])] = true
				SoloHarness.owner_roll_result(_main, int(p["req"]), ["1"])
		await get_tree().process_frame
	var text := _log_since(since)
	assert_bool(done[0]).is_true()
	assert_int(local_cards).override_failure_message("P1 must be asked locally once").is_equal(1)
	assert_int(_choice_frames().size()).override_failure_message("P2 must be asked remotely once").is_equal(1)
	assert_int(p1.casts_current).is_equal(0)
	assert_int(p2.casts_current).is_equal(1)
	assert_str(text).contains("needs 2+ (1 token, +2 boost)")


func test_non_coop_never_asks_other_player_to_boost(timeout := 120000) -> void:
	_main.solo_coop_table = false
	_main.solo_ai_slots = {2: true}
	SoloHarness.start(_main, [2], 1)
	var p1 := _make_caster(1, "P1 Seer", 0.0, 1)
	var p2 := _make_caster(2, "P2 Enemy", 6.0, 2)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	(func() -> void:
		await E2EBoot.start_activation(_main, p1)
		await SoloHarness.cast(_main, p1, {"name": "Rune of Spite", "threshold": 1}, [p2])
		done[0] = true).call()
	for _i in 300:
		if done[0]:
			break
		await get_tree().process_frame
	var text := _log_since(since)
	assert_bool(done[0]).is_true()
	assert_array(_choice_frames()).is_empty()
	assert_bool(text.contains("Boost:")).is_false()


func test_p1_battery_reaches_through_partner_p2_caster_without_spending_p2_tokens() -> void:
	# P1 Caster at 0", P2 Caster relay at 14" (within 18" of P1 Caster), P1 Battery at 22" (out of 12" of P1 Caster,
	# but within 12" of friendly P2 Caster). P1's own _aura_casters must include P1 Battery via the friendly relay
	# while NEVER including P2 Caster as a payer.
	var p1_caster := _make_caster(1, "P1 Seer", 0.0, 1)
	var p2_relay := _make_caster(2, "P2 Relay", 14.0, 2)
	var p1_battery := ParityTable._make_unit(_main, {
		"player": 1, "name": "P1 Battery", "models": 1, "tough": 1,
		"quality": 4, "defense": 4, "x_in": 22.0, "z_step_in": 1.2,
		"game_system": "aof", "faction_folder": "dwarves", "rules": ["Spell Accumulator"],
	}, {})
	(p1_battery.models[0] as ModelInstance).node.global_position = Vector3(22.0 * INCH, 0.0, 0.0)
	p1_battery.casts_current = 2
	var lenders: Array = RulesFacade.aura_casters(_main.solo_controller, 1, p1_caster, p1_caster)
	assert_bool(lenders.any(func(d: Dictionary) -> bool: return d.get("unit") == p1_battery)).override_failure_message(
		"P1 Spell Accumulator within 12\" of friendly partner P2 caster must relay into P1's own pool: %s" % str(lenders)).is_true()
	assert_bool(lenders.any(func(d: Dictionary) -> bool: return d.get("unit") == p2_relay)).override_failure_message(
		"partner P2 relay caster must never appear as a payer in P1's own pool").is_false()


func test_attached_partner_hero_pays_only_for_own_seat() -> void:
	# Saved link: a Hero owned by P2 attached to a P1 host must only appear as a payer for P2, never for P1.
	var p1_caster := _make_caster(1, "P1 Seer", 0.0, 1)
	var p1_host := ParityTable._make_unit(_main, {
		"player": 1, "name": "P1 Host", "models": 1, "tough": 1,
		"quality": 4, "defense": 4, "x_in": 6.0, "z_step_in": 1.2,
		"game_system": "aof", "faction_folder": "dwarves", "rules": [],
	}, {})
	var p2_hero := ParityTable._make_unit(_main, {
		"player": 2, "name": "P2 Attached Hero", "models": 1, "tough": 1,
		"quality": 4, "defense": 4, "x_in": 6.0, "z_step_in": 1.2,
		"game_system": "aof", "faction_folder": "dwarves", "rules": ["Hero", "Caster(2)"],
	}, {})
	p2_hero.casts_current = 2
	EquipmentDistributor.attach_hero_to_unit(p2_hero, p1_host)
	var p1_lenders: Array = RulesFacade.aura_casters(_main.solo_controller, 1, p1_caster, p1_caster)
	assert_bool(p1_lenders.any(func(d: Dictionary) -> bool: return d.get("unit") == p2_hero)).override_failure_message(
		"P2 hero attached to P1 host must NOT pay for P1: %s" % str(p1_lenders)).is_false()
	var p2_lenders: Array = RulesFacade.aura_casters(_main.solo_controller, 2, p1_caster, p1_caster)
	assert_bool(p2_lenders.any(func(d: Dictionary) -> bool: return d.get("unit") == p2_hero)).override_failure_message(
		"P2 hero attached to P1 host must still pay for its own seat P2: %s" % str(p2_lenders)).is_true()


func test_unit_whose_only_caster_is_partners_hero_has_no_cast_in_wheel_and_refuses_with_reason() -> void:
	var p1_host := ParityTable._make_unit(_main, {
		"player": 1, "name": "P1 Host", "models": 1, "tough": 1,
		"quality": 4, "defense": 4, "x_in": 0.0, "z_step_in": 1.2,
		"game_system": "aof", "faction_folder": "dwarves", "rules": [],
	}, {})
	var p2_hero := ParityTable._make_unit(_main, {
		"player": 2, "name": "P2 Hero", "models": 1, "tough": 1,
		"quality": 4, "defense": 4, "x_in": 0.0, "z_step_in": 1.2,
		"game_system": "aof", "faction_folder": "dwarves", "rules": ["Hero", "Caster(1)"],
	}, {})
	p2_hero.casts_current = 1
	EquipmentDistributor.attach_hero_to_unit(p2_hero, p1_host)
	var items := RadialMenu.solo_combat_items(p1_host)
	assert_bool(items.any(func(it: RadialMenu.RadialMenuItem) -> bool: return it.id == "solo_cast")).override_failure_message(
		"unit whose only caster belongs to partner P2 must have no Cast in the wheel").is_false()
	var since: int = _main.battle_log.entries().size()
	await E2EBoot.start_activation(_main, p1_host)
	_main.solo_begin_cast(p1_host)
	var text := _log_since(since)
	assert_str(text).contains("P2 Hero belongs to P2")
	assert_int(p2_hero.casts_current).is_equal(1)


func test_partner_boost_skips_ai_seat_and_does_not_double_log_ai_shaken_accumulator(timeout := 120000) -> void:
	_main.seed_tray_rng(11)
	var p1 := _make_caster(1, "P1 Seer", 0.0, 1)
	var p3_ai_bat := ParityTable._make_unit(_main, {
		"player": 3, "name": "P3 AI Battery", "models": 1, "tough": 1,
		"quality": 4, "defense": 4, "x_in": 10.0, "z_step_in": 1.2,
		"game_system": "aof", "faction_folder": "dwarves", "rules": ["Spell Accumulator"],
	}, {})
	(p3_ai_bat.models[0] as ModelInstance).node.global_position = Vector3(10.0 * INCH, 0.0, 0.0)
	p3_ai_bat.casts_current = 2
	p3_ai_bat.is_shaken = true
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	(func() -> void:
		await E2EBoot.start_activation(_main, p1)
		await SoloHarness.cast(_main, p1, {"name": "Rune of Spite", "threshold": 1}, [p3_ai_bat])
		done[0] = true).call()
	for _i in 300:
		if done[0]:
			break
		await get_tree().process_frame
	var text := _log_since(since)
	assert_bool(done[0]).override_failure_message("cast did not finish:\n%s" % text).is_true()
	assert_int(text.count("Spell Accumulator: P3 AI Battery is Shaken")).override_failure_message(
		"AI Shaken accumulator must be logged at most once (never in the human partner boost loop):\n%s" % text).is_equal(1)
	assert_array(_choice_frames()).is_empty()


func test_partner_boost_card_starts_from_real_cast_target_with_casting_modifier(timeout := 120000) -> void:
	_main.seed_tray_rng(13)
	var p1 := _make_caster(1, "P1 Seer", 0.0, 1)
	p1.unit_properties["spell_records"] = [{"spell": "Test Boon", "casting_mod": 1, "scope": "", "beneficiary": "", "duration": "round"}]
	var p2 := _make_caster(2, "P2 Ally", 6.0, 1)
	var p3 := _make_caster(3, "P3 Foe", 12.0, 0)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	(func() -> void:
		await E2EBoot.start_activation(_main, p1)
		await SoloHarness.cast(_main, p1, {"name": "Rune of Spite", "threshold": 1}, [p3])
		done[0] = true).call()
	var answered := {}
	var seen_base := -1
	var waited := 0.0
	while not done[0] and waited < 10.0:
		for f in _choice_frames():
			var p: Dictionary = f["p"]
			var req := int(p["req"])
			if not answered.has(req):
				seen_base = int(((p["ask"]["choice"] as Dictionary).get("ctx", {}) as Dictionary).get("base", -1))
				answered[req] = true
				SoloHarness.owner_roll_result(_main, req, ["1"])
		await get_tree().create_timer(0.05).timeout
		waited += 0.05
	var text := _log_since(since)
	assert_bool(done[0]).override_failure_message("cast did not finish:\n%s" % text).is_true()
	assert_int(seen_base).override_failure_message("partner boost card must show real cast target 3+, not bare 4+:\n%s" % text).is_equal(3)
	assert_str(text).contains("improves to 2+")
	assert_int(p2.casts_current).is_equal(0)


func test_stale_partner_boost_helper_falls_back_to_zero_with_log_line(timeout := 120000) -> void:
	_main.seed_tray_rng(17)
	var p1 := _make_caster(1, "P1 Seer", 0.0, 1)
	var p2 := _make_caster(2, "P2 Ally", 6.0, 1)
	var p3 := _make_caster(3, "P3 Foe", 12.0, 0)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	(func() -> void:
		await E2EBoot.start_activation(_main, p1)
		await SoloHarness.cast(_main, p1, {"name": "Rune of Spite", "threshold": 1}, [p3])
		done[0] = true).call()
	var answered := {}
	var waited := 0.0
	while not done[0] and waited < 10.0:
		for f in _choice_frames():
			var p: Dictionary = f["p"]
			var req := int(p["req"])
			if not answered.has(req):
				answered[req] = true
				p2.spend_caster_points(1)
				SoloHarness.owner_roll_result(_main, req, ["1"])
		await get_tree().create_timer(0.05).timeout
		waited += 0.05
	var text := _log_since(since)
	assert_bool(done[0]).override_failure_message("cast did not finish:\n%s" % text).is_true()
	assert_str(text).contains("P2 Ally no longer has the spell tokens: no partner boost.")
	assert_bool(text.contains("Boost:")).override_failure_message("stale boost must not apply or log Boost:\n%s" % text).is_false()
	assert_int(p2.casts_current).is_equal(0)


func test_own_shaken_accumulator_is_logged_once_on_own_cast(timeout := 120000) -> void:
	_main.seed_tray_rng(11)
	var p1 := _make_caster(1, "P1 Seer", 0.0, 1)
	var p1_bat := ParityTable._make_unit(_main, {
		"player": 1, "name": "P1 Battery", "models": 1, "tough": 1,
		"quality": 4, "defense": 4, "x_in": 4.0, "z_step_in": 1.2,
		"game_system": "aof", "faction_folder": "dwarves", "rules": ["Spell Accumulator"],
	}, {})
	(p1_bat.models[0] as ModelInstance).node.global_position = Vector3(4.0 * INCH, 0.0, 0.0)
	p1_bat.casts_current = 2
	p1_bat.is_shaken = true
	var p3 := _make_caster(3, "P3 Foe", 12.0, 0)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	(func() -> void:
		await E2EBoot.start_activation(_main, p1)
		await SoloHarness.cast(_main, p1, {"name": "Rune of Spite", "threshold": 1}, [p3])
		done[0] = true).call()
	for _i in 300:
		if done[0]:
			break
		await get_tree().process_frame
	var text := _log_since(since)
	assert_bool(done[0]).override_failure_message("cast did not finish:\n%s" % text).is_true()
	assert_int(text.count("Spell Accumulator: P1 Battery is Shaken")).override_failure_message(
		"own Shaken Spell Accumulator must be logged once, not twice (table + core):\n%s" % text).is_equal(1)
