class_name SpielschuleLessons
extends RefCounted
## Static lesson data for Game School chapters: the ordered lesson steps (text + completion check)
## and the AI behaviour mode for a chapter's table. See scripts/lesson_checks.gd for check names and
## scripts/lesson_runner.gd for how a chapter's steps are driven.

## Step shape: {id: String, text: String, rule: String ("p.5" or ""), all: Array} — `all` is the
## LessonChecks.passes() check list that completes this step.
## Optional pulse tags name the focus unit first and the explicit target, if any, second.
const _S01_STEPS := [
	{"id": "camera_turn", "text": "Hold the right mouse button on empty ground and drag to turn the camera.",
		"rule": "", "all": [{"check": "camera_turned", "args": {"deg": 20}}]},
	{"id": "camera_zoom", "text": "Roll the mouse wheel to zoom in or out.",
		"rule": "", "all": [{"check": "camera_zoomed", "args": {"ratio": 0.18}}]},
	{"id": "camera_pan", "text": "Press W, A, S or D to slide across the table.",
		"rule": "", "all": [{"check": "camera_panned", "args": {"m": 0.15}}]},
	{"id": "select_whole", "text": "Double-click one of your models: the whole squad is selected.",
		"rule": "", "all": [{"check": "unit_selected_whole", "args": {"tag": "alpha"}}]},
	{"id": "move_squad", "text": "Drag the squad about 6 inches forward and let go.",
		"rule": "", "all": [{"check": "unit_moved", "args": {"tag": "alpha", "inches": 3.0}}]},
	{"id": "measure", "text": "Hold Shift and drag to measure a distance.",
		"rule": "p.5", "all": [{"check": "counter_grew", "args": {"key": "measure"}}]},
]


const _S02_STEPS := [
	{"id": "terrain_piece", "text": "Turn on Terrain Mode and add at least three pieces of scenery, including a forest. For each piece, pick it from the shelf, click Place, then drag it into position.",
		"rule": "p.11", "all": [
			{"check": "at_least", "args": {"key": "terrain_pieces", "n": 3}},
			{"check": "at_least", "args": {"key": "forest_pieces", "n": 1}}]},
	{"id": "autogen", "text": "Open Map Layout and press Auto-Generate: the rulebook asks for 15 or more pieces.",
		"rule": "p.11", "all": [{"check": "at_least", "args": {"key": "layout_pieces", "n": 1}}]},
	{"id": "deploy_type", "text": "In Map Layout, pick a deployment type.",
		"rule": "", "all": [{"check": "value_changed", "args": {"key": "deploy_type"}}]},
]


const _S03_STEPS := [
	{"id": "menu", "text": "Open the menu (top left).",
		"rule": "", "all": [{"check": "flag", "args": {"key": "menu_open"}}]},
	{"id": "import", "text": "Import an army: paste an Army Forge link — or press Use the practice army (works offline).",
		"rule": "", "all": [{"check": "at_least", "args": {"key": "units_p1", "n": 1}}],
		"action": {"label": "Use the practice army",
			"fixture": "res://assets/tutorial/tutorial_army_p1.json"}},
	{"id": "deploy", "text": "Drag every unit into the blue strip on the table. That's your deployment zone.",
		"rule": "p.6", "all": [{"check": "flag", "args": {"key": "p1_all_in_zone"}}]},
	{"id": "start", "text": "Press Start Game in the top-left menu.",
		"rule": "", "all": [{"check": "value_is", "args": {"key": "phase", "value": 1}}]},
]


const _S04_STEPS := [
	{"id": "bands", "text": "Select Alpha Squad (starts on the left) and press M. The rings show Advance 6\" and Rush 12\".",
		"pulse": ["alpha"],
		"rule": "p.7", "all": [{"check": "flag", "args": {"key": "bands"}}]},
	{"id": "activate_alpha", "text": "Select Alpha Squad (starts on the left). Press Activate on its card before moving.",
		"pulse": ["alpha"],
		"rule": "p.7", "all": [{"check": "tag_flag", "args": {"key": "open", "tag": "alpha", "value": true}}]},
	{"id": "advance_alpha", "text": "In Dice on the right, choose Advance under Movement. Drag Alpha Squad (starts on the left) up to 6\".",
		"pulse": ["alpha"],
		"rule": "p.7", "all": [
			{"check": "value_is", "args": {"key": "move_mode", "value": 1}},
			{"check": "unit_moved", "args": {"tag": "alpha", "inches": 1.0}}]},
	{"id": "cancel_alpha", "text": "Changed your mind? Press Cancel on the card: until you roll a die, the unit goes back to where it started.",
		"rule": "", "all": [{"check": "counter_grew", "args": {"key": "log:cancel"}}]},
	{"id": "end_alpha", "text": "Activate Alpha Squad (starts on the left) again. Advance up to 6\" and press End activation. The unit has now acted.",
		"pulse": ["alpha"],
		"rule": "p.7", "all": [
			{"check": "unit_moved", "args": {"tag": "alpha", "inches": 1.0}},
			{"check": "tag_flag", "args": {"key": "activated", "tag": "alpha", "value": true}}]},
	{"id": "ai_turn", "text": "Now NACHTMAHR activates one unit — turns alternate, one unit each.",
		"rule": "p.7", "all": [{"check": "tag_flag", "args": {"key": "activated", "tag": "target", "value": true}}]},
	{"id": "rush_bravo", "text": "Activate Bravo Squad (starts on the right). In Dice on the right, choose Rush under Movement. Drag it more than 6\" (up to 12\") and press End activation. A rushing unit may not shoot.",
		"pulse": ["bravo"],
		"rule": "", "all": [
			{"check": "value_is", "args": {"key": "move_mode", "value": 2}},
			{"check": "unit_moved", "args": {"tag": "bravo", "inches": 6.0, "exclusive": true}},
			{"check": "at_least", "args": {"key": "round", "n": 2}}]},
	{"id": "next_round", "text": "Every unit has acted, so the round ends by itself: round 2 begins and all units may act again.",
		"rule": "", "all": [{"check": "counter_grew", "args": {"key": "continue"}}]},
]


const _S05_STEPS := [
	{"id": "card", "text": "Right-click Alpha Squad and open its card: the Heavy Rifle shoots 18\".",
		"pulse": ["alpha"],
		"rule": "p.5", "all": [{"check": "tag_flag", "args": {"tag": "alpha", "key": "card_presented", "value": true}}]},
	{"id": "activate_alpha", "text": "Shooting is part of an activation: press Activate on Alpha Squad's card.",
		"pulse": ["alpha"],
		"rule": "p.7", "all": [{"check": "tag_flag", "args": {"key": "open", "tag": "alpha", "value": true}}]},
	{"id": "shoot", "text": "Right-click Alpha Squad, choose Shoot, click the nearer Warriors squad: the Heavy Rifle reaches 18\". The volley ends the activation.",
		"pulse": ["alpha", "target"],
		"rule": "p.5", "all": [{"check": "counter_grew", "args": {"key": "shoot:alpha"}}]},
	{"id": "read_log", "text": "Read the log: hits roll against Quality, the enemy blocks with Defense.",
		"rule": "p.8", "all": [{"check": "counter_grew", "args": {"key": "continue"}}]},
	{"id": "blocked", "text": "Activate Alpha Squad again and try to shoot the Guardians behind the containers. The Guardians are in range, but the containers block line of sight.",
		"pulse": ["alpha", "blocked"],
		"rule": "p.5", "all": [{"check": "counter_grew", "args": {"key": "log:nolos"}}]},
]


const _S06_STEPS := [
	{"id": "activate_alpha", "text": "A charge is part of an activation: select Alpha Squad and press Activate on its card.",
		"pulse": ["alpha"],
		"rule": "p.7", "all": [{"check": "tag_flag", "args": {"key": "open", "tag": "alpha", "value": true}}]},
	{"id": "charge", "text": "In Dice on the right, choose Charge under Movement. Drag Alpha Squad into base contact with the enemy squad (within 1\").",
		"pulse": ["alpha"],
		"rule": "p.9", "all": [
			{"check": "value_is", "args": {"key": "move_mode", "value": 3}},
			{"check": "gap_at_most", "args": {"tag": "target", "inches": 1.0}}]},
	{"id": "fight", "text": "Right-click Alpha Squad, choose Fight, then click the enemy squad. After the fight, Alpha Squad has one last move. Drag it and press Enter to confirm, or press Esc to let the game move it for you.",
		"pulse": ["alpha"],
		"rule": "", "all": [{"check": "counter_grew", "args": {"key": "melee:alpha"}}]},
	{"id": "pile_in", "text": "The charged squad piles in up to 3\" — read the log, then press Continue.",
		"rule": "p.9", "all": [
			{"check": "counter_at_least", "args": {"key": "log:pile_in", "n": 1}},
			{"check": "counter_grew", "args": {"key": "continue"}}]},
	{"id": "strike_back", "text": "The defender strikes back, then both sides are Fatigued — then press Continue.",
		"rule": "p.9", "all": [
			{"check": "counter_at_least", "args": {"key": "strike:target", "n": 1}},
			{"check": "counter_grew", "args": {"key": "continue"}}]},
	{"id": "consolidate", "text": "If both squads survive, the chargers move back until the squads are 1\" apart, if possible. Otherwise the survivor may move up to 3\". Check the Battle Log, then press Continue.",
		"rule": "p.1", "all": [
			{"check": "counter_at_least", "args": {"key": "log:consolidate", "n": 1}},
			{"check": "counter_grew", "args": {"key": "continue"}}]},
]


const _S08_STEPS := [
	{"id": "activate_alpha", "text": "Moving is part of an activation: select Alpha Squad and press Activate on its card.",
		"pulse": ["alpha"],
		"rule": "p.7", "all": [{"check": "tag_flag", "args": {"key": "open", "tag": "alpha", "value": true}}]},
	{"id": "move_forest", "text": "In Dice on the right, choose Advance under Movement. Drag Alpha Squad into the forest ahead. Forests are difficult terrain: no model moves more than 6\".",
		"pulse": ["alpha"],
		"rule": "p.12", "all": [
			{"check": "value_is", "args": {"key": "move_mode", "value": 1}},
			{"check": "tag_terrain_is", "args": {"tag": "alpha", "type": 2}}]},
	{"id": "difficult", "text": "Drag a model past 6\" through the forest: difficult terrain hard-caps the move at 6\".",
		"rule": "p.12", "all": [{"check": "counter_grew", "args": {"key": "move_capped"}}]},
	{"id": "cover", "text": "The enemy stands inside a forest: most of it is in cover, so it gets +1 to its Defense rolls against shooting, then press Continue.",
		"rule": "p.12", "all": [{"check": "counter_grew", "args": {"key": "continue"}}]},
	{"id": "shoot_cover", "text": "Alpha Squad's activation is still open, so shoot the enemy in cover and watch the +1 in the log.",
		"pulse": ["alpha"],
		"rule": "p.12", "all": [{"check": "counter_grew", "args": {"key": "shoot:alpha"}}]},
	{"id": "dangerous", "text": "Dangerous terrain is a hazard on the table: the whole unit takes one test, rolling one die per wound it has left, and a 1 wounds it. Read the rule, then press Continue.",
		"rule": "p.12", "all": [{"check": "counter_grew", "args": {"key": "continue"}}]},
	{"id": "wall", "text": "Ruins are Unstable and still give Cover: sight may pass through them, but a unit whose own move is longer than 6\" into or through the ruins risks a Dangerous terrain test, then press Continue.",
		"rule": "p.12", "all": [{"check": "counter_grew", "args": {"key": "continue"}}]},
]


const _S07_STEPS := [
	{"id": "shaken_idle", "text": "Charlie Squad carries an S token: Shaken units must spend their activation idle.",
		"pulse": ["shaken"],
		"rule": "p.10", "all": [{"check": "counter_grew", "args": {"key": "continue"}}]},
	{"id": "tough_half", "text": "Open the Nachtmahr Leader card: a single Tough(3) model with 2 of 3 wounds lost counts as at half strength, then press Continue.",
		"pulse": ["tough"],
		"rule": "p.10", "all": [
			{"check": "tag_flag", "args": {"tag": "tough", "key": "card_presented", "value": true}},
			{"check": "counter_grew", "args": {"key": "continue"}}]},
	{"id": "recover", "text": "Select Charlie Squad, press Activate and then End activation: it idles and recovers — if the S token stays, remove it from the right-click menu (Shaken) — then press Continue.",
		"pulse": ["shaken"],
		"rule": "p.10", "all": [
			{"check": "tag_flag", "args": {"tag": "shaken", "key": "activated", "value": true}},
			{"check": "tag_flag", "args": {"tag": "shaken", "key": "shaken", "value": false}},
			{"check": "counter_grew", "args": {"key": "continue"}}]},
	{"id": "morale_test", "text": "The enemy squad is at half strength. Activate Alpha Squad and shoot it: at the end of the activation it takes a morale test.",
		"pulse": ["alpha"],
		"rule": "p.10", "all": [{"check": "counter_grew", "args": {"key": "shoot:alpha"}}]},
	{"id": "outcome", "text": "Read the log: a failed shooting morale test leaves the unit Shaken — only a melee failure can Rout it, then press Continue.",
		"rule": "p.10", "all": [{"check": "counter_grew", "args": {"key": "continue"}}]},
]


const _S09_STEPS := [
	{"id": "left_marker", "text": "Activate Alpha Squad (starts on the left). In Dice on the right, choose Rush under Movement. Drag it within 3\" of the left marker and press End activation.",
		"pulse": ["alpha"],
		"rule": "p.6", "all": [
			{"check": "value_is", "args": {"key": "move_mode", "value": 2}},
			{"check": "obj_within", "args": {"tag": "alpha", "index": 0, "inches": 3.0}},
			{"check": "tag_flag", "args": {"key": "activated", "tag": "alpha", "value": true}}]},
	{"id": "right_marker", "text": "Repeat with Bravo Squad (starts on the right) at the right marker. The enemy is there too. The last End activation ends the round automatically.",
		"pulse": ["bravo"],
		"rule": "p.6", "all": [
			{"check": "obj_within", "args": {"tag": "bravo", "index": 2, "inches": 3.0}},
			{"check": "at_least", "args": {"key": "round", "n": 2}}]},
	{"id": "seize", "text": "The round ended: the left marker is seized because only your side is within 3\" — the right marker stays contested while both sides are near it, then press Continue.",
		"rule": "p.6", "all": [{"check": "counter_grew", "args": {"key": "continue"}}]},
	{"id": "outcome", "text": "A marker is seized when only one side is within 3\" at the end of a round. After 4 rounds, the side holding more markers wins, then press Continue.",
		"rule": "p.6", "all": [{"check": "counter_grew", "args": {"key": "continue"}}]},
]


const _SSPELL_STEPS := [
	{"id": "preview", "text": "Open the Archivist's card and hover a spell: a ring shows its range.",
		"pulse": ["alpha"],
		"rule": "p.13", "all": [{"check": "flag", "args": {"key": "spell_preview"}}]},
	{"id": "activate_archivist", "text": "Casting is part of an activation: press Activate on the Archivist's card.",
		"pulse": ["alpha"],
		"rule": "p.7", "all": [{"check": "tag_flag", "args": {"key": "open", "tag": "alpha", "value": true}}]},
	{"id": "cast", "text": "Right-click the Archivist, choose Cast, then pick Advanced Sight and click the enemy squad. The spell uses both tokens.",
		"pulse": ["alpha"],
		"rule": "p.13", "all": [{"check": "counter_grew", "args": {"key": "cast:alpha"}}]},
	{"id": "end_archivist", "text": "A cast does not end the activation by itself: press End activation on the Archivist's card.",
		"pulse": ["alpha"],
		"rule": "p.7", "all": [{"check": "counter_grew", "args": {"key": "activated:alpha"}}]},
	{"id": "tokens", "text": "Explained, nothing to do here: a Caster(X) gains X spell tokens every round (at most 6) and spends as many tokens as the spell costs; the cast succeeds on a 4+. Read it, then press Continue.",
		"rule": "p.13", "all": [{"check": "counter_grew", "args": {"key": "continue"}}]},
]


const _S10_STEPS := [
	{"id": "finish", "text": "Compete for three markers over four rounds. This assisted first game uses smaller forces. Your side has more points. The solo opponent is on its easiest setting. Any result completes the lesson.",
		"rule": "p.6", "all": [{"check": "flag", "args": {"key": "game_finished"}}]},
]


# Age of Fantasy and Grimdark Future Core Rules 3.6.1, p.1 Deployment, Playing the Game
# and Mission, p.2 Scout.
static func _scout_steps(line: String, scouts: String, enemy_line: String, enemy_scouts: String) -> Array:
	return [
		{"id": "reserve", "text": "Set your %s aside on the Scout tray. Open the menu, press Start Deployment, then Roll off." % scouts,
			"pulse": ["special"], "rule": "p.1", "all": []},
		{"id": "ordinary", "text": "Deploy your %s in your zone. Watch where the enemy %s go. If you also deployed your %s, press Retry to set them aside." % [line, enemy_line, scouts],
			"pulse": ["line", "enemy_line"], "rule": "p.1", "all": []},
		{"id": "order", "text": "After ordinary deployment, place Scouts before the first activation. The roll-off winner starts. Take turns placing one unit at a time. Watch for the enemy %s." % enemy_scouts,
			"pulse": ["enemy_special"], "rule": "p.2", "all": []},
		{"id": "warning", "text": "On your turn, place your %s with just the rear base beyond 9\" from your zone. Read the warning. Press Retry to try that placement again." % scouts,
			"pulse": ["special"], "rule": "p.2", "all": []},
		{"id": "formation", "text": "Move your %s towards a neutral marker. Keep every base entirely within 9\" of your deployment zone. A base edge may touch the boundary." % scouts,
			"pulse": ["special"], "rule": "p.2", "all": []},
		{"id": "enemy", "text": "Stay more than 9\" from every non-Scout enemy, including the enemy %s. Measure between the nearest base edges. The enemy %s are Scouts, exempt from this distance check. Press Unit placed or Done." % [enemy_line, enemy_scouts],
			"pulse": ["enemy_line", "enemy_special"], "rule": "p.2", "all": []},
		{"id": "scoring", "text": "After Unit placed or Done, end round one with only your %s within 3\" of the neutral marker to seize it." % scouts,
			"pulse": ["special"], "rule": "p.1", "all": []},
	]


## The ordered steps for a chapter id, or [] when the chapter has no lesson data yet (so it can
## never fake completion — see LessonRunner).
static func steps_for(chapter_id: String) -> Array:
	match chapter_id:
		"P-AOF-AMBUSH":
			return _practice(_ambush_steps("Geckos", "Pterodactyl Riders", "Geckos", "Pterodactyl Riders"), "ambush")
		"S-01":
			return _S01_STEPS
		"S-02":
			return _S02_STEPS
		"P-GF-SCOUT":
			return _practice(_scout_steps("Battle Brothers", "Pathfinders", "Warriors", "Destroyer Snakes"), "scout")
		"S-03":
			return _S03_STEPS
		"P-AOF-SCOUT":
			return _practice(_scout_steps("Geckos", "Chameleons", "Geckos", "Chameleons"), "scout")
		"S-04":
			return _S04_STEPS
		"S-05":
			return _S05_STEPS
		"S-06":
			return _S06_STEPS
		"S-07":
			return _S07_STEPS
		"S-08":
			return _S08_STEPS
		"S-SPELL":
			return _SSPELL_STEPS
		"S-09":
			return _S09_STEPS
		"S-10":
			return _S10_STEPS
		"P-GF-AMBUSH":
			return _practice(_ambush_steps("Battle Brothers", "Destroyers", "Warriors", "Guardians"), "ambush")
	return []


## The tag of the squad a chapter cannot go on without ("" = the chapter has none). Once no model of it is left the
## lesson card offers a new try instead of the remaining steps.
static func must_survive(chapter_id: String) -> String:
	return "alpha" if chapter_id == "S-06" else ""


## How the solo AI behaves on a chapter's table: "none" (no AI present), "hold" (the AI activates
## but never moves or shoots — the lesson puppet, D-TUT-3), "live" (the real AI, the finale only).
static func ai_mode(chapter_id: String) -> String:
	match chapter_id:
		"S-01":
			return "none"
		"S-02":
			return "none"
		"S-03":
			return "none"
		"S-04":
			return "hold"
		"S-05":
			return "hold"
		"S-06":
			return "hold"
		"S-07":
			return "hold"
		"S-08":
			return "hold"
		"S-SPELL":
			return "hold"
		"S-09":
			return "hold"
		"S-10":
			return "live"
	return "none"


# Age of Fantasy and Grimdark Future Core Rules 3.6.1, p.1 Deployment, Playing the Game
# and Mission, p.2 Ambush.
static func _ambush_steps(line: String, reserve: String, enemy_line: String, enemy_reserve: String) -> Array:
	return [
		{"id": "reserve", "text": "Set your %s aside on the Ambush tray. Open the menu, press Start Deployment, then Roll off." % reserve,
			"pulse": ["special"], "rule": "p.1", "all": []},
		{"id": "ordinary", "text": "Deploy your %s in your zone. Watch where the enemy %s go. If you also deployed your %s, press Retry to set them aside." % [line, enemy_line, reserve],
			"pulse": ["line", "enemy_line"], "rule": "p.1", "all": []},
		{"id": "opening", "text": "Finish deployment and play round one with your %s. Ambush opens in round two, before the first activation." % line,
			"pulse": ["line"], "rule": "p.2", "all": []},
		{"id": "offer", "text": "Whoever finished activating first last round starts. Take turns placing one unit at a time. Watch for the enemy %s. Land now or keep waiting until next round. Land by round three at the latest. A unit cannot seize in the round it arrives." % enemy_reserve,
			"pulse": ["enemy_special"], "rule": "p.2", "all": []},
		{"id": "warning", "text": "On your turn, try leaving exactly 9\" between the nearest base edges. Read the warning. That gap is too small. Press Retry to try the same landing again.",
			"rule": "p.2", "all": []},
		{"id": "landing", "text": "Land your %s by a neutral marker. Keep more than 9\" from every enemy, including Scouts. Press Unit placed." % reserve,
			"pulse": ["special"], "rule": "p.2", "all": []},
		{"id": "arrival", "text": "End this round with only your %s within 3\" of the marker. They cannot seize or contest it on arrival, so it stays neutral." % reserve,
			"pulse": ["special"], "rule": "p.2", "all": []},
		{"id": "later", "text": "Stay alone within 3\" through the end of the next round. Now your %s can seize the marker." % reserve,
			"pulse": ["special"], "rule": "p.1", "all": []},
		{"id": "contest", "text": "On replay, an enemy moves within 3\" after you land and seizes the marker at round end. If both units stay and can contest it next round, it turns neutral at round end.",
			"rule": "p.1", "all": []},
	]


static func _practice(steps: Array, stage: String) -> Array:
	for step: Dictionary in steps:
		step.all = [{"check": "practice", "args": {"stage": stage, "step": step.id}}]
		if step.id == "contest":
			step.alternate_if = {"all": [{"check": "practice", "args": {"stage": stage, "step": "enemy_seized"}}]}
	return steps
