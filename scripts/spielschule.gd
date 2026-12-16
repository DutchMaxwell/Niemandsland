class_name Spielschule
extends RefCounted
## The Game School curriculum: the ordered list of lesson CHAPTERS the start-menu picker shows.
## (Internal/working name "Spielschule"; the shipped UI reads "GAME SCHOOL" — the game is
## English-only, see project.godot i18n note.)
##
## This is a CHAPTER registry, deliberately separate from TutorialFlow.build_tool_track() (which is a
## STEP track of the OLD guided tutorial). Each chapter loads its OWN prepared mini-scene — a normal
## .nml save the maintainer hand-builds in the sandbox and drops under res://assets/tutorial/scenarios/.
## Chapters are isolated, repeatable and skippable; the finale is a small real game vs the solo AI.
##
## Chapter shape (Dictionary):
##   id       : String  fresh Game School id "S-01".."S-10" / "S-SPELL" — NEVER a W-/T-track id, so
##                      progress (SpielschuleProgress) can never migrate/collide with the old tutorial.
##   title    : String  short chapter name (English — the game has no i18n).
##   goal     : String  one-line "what you'll learn".
##   scenario : String  res:// path to the bundled .nml lesson, or "" when none is bundled yet
##                      (the picker then shows "scenario coming soon" and disables the row).

## Opening shots for the fixed lesson saves. Each pair is the orbit centre's Z and the
## camera distance, both in metres. Leave room above the action for the instruction card.
const OPENING_VIEWS := {
	"S-01": Vector2(0.23, 0.46),   # First squad, with space to orbit and pan.
	"S-02": Vector2(-0.10, 1.65),  # Keep the whole surface for layout and deployment.
	"S-03": Vector2(-0.10, 1.65),
	"S-04": Vector2(-0.12, 1.32),
	"S-05": Vector2(-0.26, 1.27),  # Include the target at the far rim.
	"S-06": Vector2(-0.01, 0.53),
	"S-07": Vector2(-0.09, 1.05),
	"S-08": Vector2(-0.02, 0.93),
	"S-SPELL": Vector2(-0.04, 0.70),
	"S-09": Vector2(0.01, 1.00),
	"S-10": Vector2(-0.14, 1.34),  # Both forces and all three objectives.
}


## Keep the opening camera on the action. Each tag fits or stays beyond the shot.
static func frame_tray_labels(chapter_id: String, trays: Dictionary) -> void:
	const RIM_X := OPRArmyManager.TRAY_SIZE_INCHES * OPRArmyManager.INCHES_TO_METERS * 0.5 - 0.04
	if chapter_id == "S-03" and trays.has(1):
		# The practice army has just one tray. Its name already fits the deployment view.
		var scout := (trays[1] as Node3D).get_node("AmbushScoutLabel_Scout") as Label3D
		scout.position.x = RIM_X
		scout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		return
	if not trays.has(1) or not trays.has(2):
		return
	for pid in [1, 2]:
		var tray: Node3D = trays[pid]
		var inward := 1.0 if pid == 1 else -1.0
		var inner := HORIZONTAL_ALIGNMENT_RIGHT if pid == 1 else HORIZONTAL_ALIGNMENT_LEFT
		var outer := HORIZONTAL_ALIGNMENT_LEFT if pid == 1 else HORIZONTAL_ALIGNMENT_RIGHT
		var army := tray.get_node("ArmyNameLabel") as Label3D
		if chapter_id in ["S-06", "S-SPELL"]:
			# Close-ups keep both names at the outer corners in the smaller staging font.
			army.position.x = -inward * RIM_X
			army.horizontal_alignment = outer
			army.font_size = OPRArmyManager.BAND_LABEL_FONT_SIZE
			continue
		army.position.x = inward * RIM_X
		army.horizontal_alignment = inner
		var tag := "AmbushScoutLabel_Scout" if pid == 1 else "AmbushScoutLabel_Ambush"
		var band := tray.get_node(tag) as Label3D
		# Medium shots show the names only. Put staging text beside the divider in its own half.
		var at_divider := chapter_id in ["S-07", "S-08", "S-09"]
		band.position.x = inward * (0.012 if at_divider else RIM_X)
		band.horizontal_alignment = outer if at_divider else inner


## The eleven curriculum chapters, in menu order (the spell lesson follows S-08, printed-rulebook
## order p.11 terrain then p.13 caster).
static func chapters() -> Array:
	return [
		{"id": "S-01", "title": "First steps",
			"goal": "Camera, selection and movement — the core tools.",
			"scenario": "res://assets/tutorial/scenarios/s01_werkzeug_grundlagen.nml"},
		{"id": "S-02", "title": "Build the table",
			"goal": "Place terrain, lay out the table and pick a deployment type.",
			"scenario": "res://assets/tutorial/scenarios/s02_table_setup.nml"},
		{"id": "S-03", "title": "Bring your army",
			"goal": "Import a OnePageRules army.",
			"scenario": "res://assets/tutorial/scenarios/s03_bring_your_army.nml"},
		{"id": "S-04", "title": "Activate & move",
			"goal": "Activate units and read the movement bands.",
			"scenario": "res://assets/tutorial/scenarios/s04_activate_and_move.nml"},
		{"id": "S-05", "title": "Shooting",
			"goal": "Ranged attacks: range, dice and hits.",
			"scenario": "res://assets/tutorial/scenarios/s05_shooting.nml"},
		{"id": "S-06", "title": "Melee",
			"goal": "Charge in and resolve close combat.",
			"scenario": "res://assets/tutorial/scenarios/s06_melee.nml"},
		{"id": "S-07", "title": "Morale & shaken",
			"goal": "Pass morale tests and clear Shaken.", "scenario": "res://assets/tutorial/scenarios/s07_morale.nml"},
		{"id": "S-08", "title": "Terrain",
			"goal": "Use cover, terrain and line of sight.", "scenario": "res://assets/tutorial/scenarios/s08_terrain.nml"},
		{"id": "S-SPELL", "title": "Spellcasting",
			"goal": "Casters, tokens and spell range.", "scenario": "res://assets/tutorial/scenarios/s_spell_casting.nml"},
		{"id": "S-09", "title": "Mission objectives",
			"goal": "Hold objectives and win the mission.", "scenario": "res://assets/tutorial/scenarios/s09_objectives.nml"},
		{"id": "S-10", "title": "Assisted first game",
			"goal": "Play with smaller forces against the easiest solo opponent.", "scenario": "res://assets/tutorial/scenarios/s10_finale.nml"},
	]


## The chapter ids in menu order (progress lookups, tests).
static func ids() -> Array[String]:
	var out: Array[String] = []
	for c in chapters():
		out.append(String(c.get("id", "")))
	return out


## Optional results use the same progress store, outside the numbered list and its counts.
static func deployment_practice() -> Array[Dictionary]:
	var exercises: Array[Dictionary] = []
	for system in ["gf", "aof"]:
		for rule in ["Ambush", "Scout"]:
			exercises.append({
				"id": "P-%s-%s" % [system.to_upper(), rule.to_upper()],
				"system": system, "title": rule,
				"scenario": "res://assets/tutorial/scenarios/p_%s_%s.nml" % [system, rule.to_lower()],
			})
	return exercises


## The chapter dict for an id, or {} when unknown.
static func chapter(id: String) -> Dictionary:
	for c in chapters() + deployment_practice():
		if String(c.get("id", "")) == id:
			return c
	return {}


## Whether a chapter can be PLAYED now: its bundled scenario file actually exists. Reads the real
## filesystem (res:// resolves in editor/source AND in an exported .pck), so a chapter whose
## scenario has not been authored yet stays disabled ("scenario coming soon") in the picker.
static func is_available(chapter_data: Dictionary) -> bool:
	var path := String(chapter_data.get("scenario", ""))
	return not path.is_empty() and FileAccess.file_exists(path)
