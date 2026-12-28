extends GdUnitTestSuite
## E2E — Co-op Re-Deployment on the REAL main.tscn: computer on seat 3 projects to side 2 via
## `side_for_slot`, human partners on seats 1 and 2 share side 1, zone and alternation run by side,
## and non-co-op 2-seat tables stay unchanged.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Setup := preload("res://test/support/redeploy_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _answer := true
var _asked: Array = []
var _hold := false


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.child_entered_tree.connect(_answer_prompt)
	_asked = []
	_answer = true
	_hold = false


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _answer_prompt(node: Node) -> void:
	if node is PromptCard and (node as PromptCard).title == "Re-Deployment":
		_asked.append((node as PromptCard).title)
		if not _hold:
			node.call_deferred("resolve", _answer)


func _unit(pid: int, unit_name: String, at: Vector3, rules: Array = []) -> GameUnit:
	var u: GameUnit = E2EBoot.make_unit(_main, pid, unit_name, [at])
	u.unit_properties.merge({"special_rules": rules, "game_system": "gff", "faction_folder": "battle_brothers"}, true)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _start_coop() -> void:
	_main.solo_coop_table = true
	SoloHarness.start(_main, [3])


func _press_start() -> void:
	Setup.press_start(_main)
	await _runner.simulate_frames(6)


func _playing() -> bool:
	return int(_main.opr_army_manager.game_phase) == int(OPRArmyManager.GamePhase.PLAYING)


func _count(needle: String) -> int:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(needle)).size()


## Online co-op start transition: computer on seat 3 (side 2) redeploys inside its recorded zone and
## respects partner 2's human units (side 1) as enemies rather than skipping seat 3.
func test_coop_seat_3_ai_redeploys_within_recorded_zone_and_avoids_partner_2(timeout := 120000) -> void:
	_start_coop()
	Setup.objective_at(_main, Vector2(0.0, 0.0))
	Setup.roll_off(_main, {"winner_is_ai": true, "phase": "done"})
	_unit(1, "HostGuard", Vector3(-0.6, 0, 0.0))
	var partner := _unit(2, "PartnerGuard", Vector3(0.22, 0, 0.0))
	var charlie := _unit(3, "Charlie", Vector3(0.8, 0, 0.4), ["Re-Deployment"])
	var zone := Rect2(0.20, -0.5, 0.7, 1.0)
	Setup.record_zone(_main, charlie, zone)
	var before_dist: float = _main.solo_controller.unit_centre(charlie).length()
	Setup.run_start_redeployment(_main)
	var after_pos: Vector3 = _main.solo_controller.unit_centre(charlie)
	assert_int(_count("Re-Deployment: Charlie is removed and deployed again")).override_failure_message(
		"computer on seat 3 must redeploy in co-op").is_equal(1)
	assert_float(after_pos.length()).override_failure_message("must move nearer the marker").is_less(before_dist - 0.05)
	assert_float(after_pos.x).override_failure_message("must stay inside seat 3 recorded zone").is_greater_equal(zone.position.x - 0.02)
	assert_float(after_pos.distance_to(_main.solo_controller.unit_centre(partner))).override_failure_message(
		"must not land on partner 2 unit").is_greater(0.05)


## Alternation by side: roll-off winner is AI (seat 3 -> side 2), so AI moves one unit first, then
## human side (carrier on P2, redeploying a P1 unit) takes a turn, then AI moves its second unit.
func test_coop_redeploy_alternates_by_side_with_ai_winner_on_seat_3(timeout := 120000) -> void:
	_start_coop()
	Setup.objective_at(_main, Vector2(0.0, 0.0))
	Setup.roll_off(_main, {"winner_is_ai": true, "phase": "done"})
	var host_unit := _unit(1, "HostSquad", Vector3(-0.6, 0, 0.3))
	_unit(2, "PartnerCarrier", Vector3(-0.6, 0, -0.3), ["Re-Deployment"])
	var charlie := _unit(3, "Charlie", Vector3(0.8, 0, 0.4), ["Re-Deployment"])
	var delta := _unit(3, "Delta", Vector3(0.8, 0, -0.4))
	_hold = true
	await _press_start()
	assert_bool(_playing()).is_false()
	assert_int(_count("is removed and deployed again")).override_failure_message(
		"side 2 (seat 3 AI) opens with exactly one redeploy before human side is asked").is_equal(1)
	assert_int(_asked.size()).override_failure_message("human side asked after AI first move").is_equal(1)
	_hold = false
	for card in _main.get_children():
		if card is PromptCard and (card as PromptCard).title == "Re-Deployment":
			(card as PromptCard).resolve(true)
	await _runner.simulate_frames(4)
	E2EBoot.place_unit_at(host_unit, Vector3(-0.6, 0, 0.0))
	_answer = false   # human side passes on its second turn
	await _press_start()
	assert_int(_count("Re-Deployment: P1 removes HostSquad and deploys it again")).override_failure_message(
		"human side can redeploy partner 1 unit when partner 2 carries the rule").is_equal(1)
	assert_int(_count("is removed and deployed again")).override_failure_message(
		"side 2 (seat 3 AI) takes its second turn after human first move").is_equal(2)
	assert_float(_main.solo_controller.unit_centre(charlie).length()).is_less(0.85)
	assert_float(_main.solo_controller.unit_centre(delta).length()).is_less(0.85)
	await _press_start()
	assert_bool(_playing()).is_true()


## Human side opens when roll-off winner is human: AI on seat 3 waits until human passes, then moves.
func test_coop_redeploy_human_winner_opens_then_seat_3_ai_takes_its_turns(timeout := 120000) -> void:
	_start_coop()
	Setup.objective_at(_main, Vector2(0.0, 0.0))
	Setup.roll_off(_main, {"winner_is_ai": false, "phase": "done"})
	_unit(1, "HostCarrier", Vector3(-0.6, 0, 0.0), ["Re-Deployment"])
	_unit(2, "PartnerUnit", Vector3(-0.6, 0, 0.3))
	_unit(3, "Charlie", Vector3(0.8, 0, 0.4), ["Re-Deployment"])
	_hold = true
	await _press_start()
	assert_int(_count("is removed and deployed again")).override_failure_message(
		"human side won roll-off: seat 3 AI must wait").is_equal(0)
	assert_int(_asked.size()).is_equal(1)
	_hold = false
	_answer = false
	for card in _main.get_children():
		if card is PromptCard and (card as PromptCard).title == "Re-Deployment":
			(card as PromptCard).resolve(false)
	await _runner.simulate_frames(6)
	assert_int(_count("Re-Deployment: Charlie is removed and deployed again")).is_equal(1)
	await _press_start()
	assert_bool(_playing()).is_true()


## Both human partners carrying Re-Deployment still share side 1's single cap of 2 units.
func test_coop_both_human_partners_share_one_side_cap_of_two(timeout := 120000) -> void:
	_start_coop()
	Setup.roll_off(_main, {"winner_is_ai": false, "phase": "done"})
	var u1 := _unit(1, "HostCarrier", Vector3(-0.6, 0, 0.3), ["Re-Deployment"])
	var u2 := _unit(2, "PartnerCarrier", Vector3(-0.6, 0, -0.3), ["Re-Deployment"])
	_unit(3, "Enemy", Vector3(0.6, 0, 0.0))
	await _press_start()
	assert_int(_asked.size()).is_equal(1)
	E2EBoot.place_unit_at(u1, Vector3(-0.6, 0, 0.1))
	await _press_start()
	assert_int(_asked.size()).is_equal(2)
	E2EBoot.place_unit_at(u2, Vector3(-0.6, 0, -0.1))
	await _press_start()
	assert_int(_count("Re-Deployment: P2 removes PartnerCarrier and deploys it again")).override_failure_message(
		"moving partner 2's unit must name P2, not side 1").is_equal(1)
	assert_int(_asked.size()).override_failure_message("side 1 cap is 2, not 4").is_equal(2)
	assert_bool(_playing()).is_true()


## Co-op wording: pass names "your side", and when our side is on turn while only the partner still
## has a unit on the tray, refuses_start says "Re-Deployment: every unit must be on the table first."
func test_coop_wording_names_side_for_pass_and_wait_toast_and_keeps_non_coop_p1_p2(timeout := 120000) -> void:
	_start_coop()
	Setup.roll_off(_main, {"winner_is_ai": false, "phase": "done"})
	_unit(1, "HostCarrier", Vector3(-0.6, 0, 0.0), ["Re-Deployment"])
	var partner := _unit(2, "PartnerOnTray", Vector3(4.0, 0, 0.0))
	_unit(3, "Enemy", Vector3(0.6, 0, 0.0))
	# Host (P1) and NACHTMAHR (P3) are on the table, only partner (P2) still has a unit off-table on tray.
	assert_bool(Setup.refuses_start(_main, 1)).is_true()
	assert_str(Setup.last_toast(_main)).override_failure_message(
		"when our side is on turn and partner still has a unit on tray, toast must say every unit must be on the table first") \
		.is_equal("Re-Deployment: every unit must be on the table first.")
	E2EBoot.place_unit_at(partner, Vector3(-0.6, 0, 0.3))
	_answer = false
	await _press_start()
	assert_int(_count("Re-Deployment: your side passes")).override_failure_message(
		"co-op pass line must name 'your side', not P1").is_equal(1)
	assert_int(_count("Re-Deployment: P1 passes")).is_equal(0)


## Control: outside co-op, seat 2 AI redeploys as before and a stray seat 3 carrier is ignored.
func test_non_coop_keeps_two_seat_behavior_and_ignores_seat_3(timeout := 120000) -> void:
	_main.solo_coop_table = false
	SoloHarness.start(_main, [2])
	Setup.objective_at(_main, Vector2(0.0, 0.0))
	Setup.roll_off(_main, {"winner_is_ai": true, "phase": "done"})
	_unit(1, "Friend", Vector3(-0.6, 0, 0.0))
	_unit(2, "Charlie", Vector3(0.8, 0, 0.4), ["Re-Deployment"])
	_unit(3, "Stray", Vector3(0.8, 0, -0.4), ["Re-Deployment"])
	Setup.run_start_redeployment(_main)
	assert_int(_count("Re-Deployment: Charlie is removed and deployed again")).is_equal(1)
	assert_int(_count("Re-Deployment: Stray is removed and deployed again")).is_equal(0)


## Name collision: computer on seat 3 and partner on seat 2 share the exact same displayed name
## and size, with the partner imported last. Computer Re-Deployment must move its own seat 3 unit
## by unit_id, leave the partner's unit untouched, and keep the displayed name in log/decision text.
func test_coop_ai_redeploy_matches_by_unit_id_not_name_when_partner_shares_name(timeout := 120000) -> void:
	_start_coop()
	Setup.objective_at(_main, Vector2(0.0, 0.0))
	Setup.roll_off(_main, {"winner_is_ai": true, "phase": "done"})
	_unit(1, "HostGuard", Vector3(-0.6, 0, -0.3))
	var ai_unit := _unit(3, "Vanguard", Vector3(0.8, 0, 0.4), ["Re-Deployment"])
	var partner_unit := _unit(2, "Vanguard", Vector3(-0.6, 0, 0.3))   # same name & size, imported last
	var zone := Rect2(0.20, -0.5, 0.7, 1.0)
	Setup.record_zone(_main, ai_unit, zone)
	var before_ai: Vector3 = _main.solo_controller.unit_centre(ai_unit)
	var before_partner: Vector3 = _main.solo_controller.unit_centre(partner_unit)
	Setup.run_start_redeployment(_main)
	var after_ai: Vector3 = _main.solo_controller.unit_centre(ai_unit)
	var after_partner: Vector3 = _main.solo_controller.unit_centre(partner_unit)
	assert_float(after_ai.length()).override_failure_message(
		"seat 3 AI unit must move nearer the objective even when partner shares its name").is_less(before_ai.length() - 0.05)
	assert_float(after_partner.distance_to(before_partner)).override_failure_message(
		"partner's same-named unit imported last must not be moved by seat 3 AI Re-Deployment").is_less(0.001)
	assert_int(_count("Re-Deployment: Vanguard is removed and deployed again")).is_equal(1)
	var evs: Array = _main.solo_controller.decision_log.filter(
		func(e: Dictionary) -> bool: return str(e.get("kind", "")) == "deploy")
	assert_int(evs.size()).is_equal(1)
	assert_str(str(evs[0].get("unit", ""))).override_failure_message(
		"decision log must carry displayed unit name, not raw unit_id").is_equal("Vanguard")
