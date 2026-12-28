extends Node
class_name OPRApiClient
## OnePageRules Army Forge API Client
## Handles importing armies via Share-Link API and JSON files

signal army_loaded(army: OPRArmy)
signal import_failed(error: String)
signal loading_progress(message: String)

## OPR API base URL
const API_BASE_URL = "https://army-forge.onepagerules.com/api"
## Shown when a pasted share link lacks an army list ID query parameter.
const MISSING_LIST_ID_ERROR := "This link has no army list ID - copy the full share link"

## HTTP request node for API calls
var _http_request: HTTPRequest

## A malformed roster can be corrected in Army Forge. Retrying the connection won't fix it.
var unit_list_error := ""

## Player-facing reason for a local share-link rejection before any HTTP request.
var link_error := ""

## Separate HTTP request node for army book fetches (to avoid conflicts)
var _book_http_request: HTTPRequest

## Cached army books (armyId -> book data)
var _army_books: Dictionary = {}

## Cached common/system rule responses (game-system id -> response data)
var _common_rules_cache: Dictionary = {}

## Which source filled `_common_rules_cache` per game-system id ("snapshot" / "api"), so the
## memo hit re-stamps the same provenance the first read did.
var _common_rules_source: Dictionary = {}

## Snapshot army books (armyId -> book-shaped snapshot data). Kept apart from `_army_books`
## on purpose: that one holds FULL API books (with `units`, which the share-link path needs)
## and must never be served a units-less snapshot.
var _snapshot_books: Dictionary = {}

# =============================================================================
# NML-1126: rule-TEXT provenance
# =============================================================================
## The special-rule DESCRIPTIONS (`OPRArmy.rule_descriptions`) come only from the live
## army-forge API. The description-driven move modifiers read them
## (movement_range_controller.gd), so an empty map is not a cosmetic loss: the game plays
## on with different movement bands and says nothing — the NML-1114 root cause, where one
## fleet box banked a corpus game with its own movement bands. These two statics are the
## process-wide answer to "did the rule text arrive": `AiActRecorder._header_line` stamps
## them into every act-corpus header, so a READER can tell a full-text game from a
## text-less one without re-running it.
## `rule_text_ok` is false once ANY fetch on the path failed; `rule_text_source` is "api"
## once at least one description actually landed, "none" while none has.
static var rule_text_ok := true
static var rule_text_source := "none"

## NML-1115: the PRIVATE army-book snapshot the game prefers over the live API. It carries
## exactly the fields this parser reads (book name, specialRules/customRules, spells,
## versionString, modifiedAt) as `<dir>/<system>/<armyId>.json` + `<dir>/<system>/_common.json`,
## written by a private tool outside this repository. It is a CORPUS-RECORDING instrument, not
## a product feature: `NML_ARMY_BOOKS_DIR` points a fleet box at the copy rsynced to it, and
## nothing ships a snapshot to players — an ordinary import finds none, says so quietly and
## fetches from Army Forge exactly as before. `user://army_books/` is only the local default
## for a hand-placed copy. NEVER `res://`: THIRD_PARTY.md forbids bundling OPR rule prose in
## the repo or the exported .pck. Books drift upstream weekly, so a pinned snapshot is what
## makes a RECORDED game reproducible at all.
const SNAPSHOT_USER_DIR := "user://army_books"
const SNAPSHOT_DIR_ENV := "NML_ARMY_BOOKS_DIR"

## Factions (book-index faction folders) whose imports parse per-model LOADOUT BUNDLES: a weapon
## team's item weapons ride with the model it replaced, a "replace any X" swap keeps its slot even
## across ranges, and a multi-weapon swap (Storm Ogre fist pairs) stays one atomic per-model pair.
## Their pre-baked variant models need exactly that per-model split. It changes which model carries
## which weapon, so it is scoped: every faction NOT listed parses byte-identically to before.
## Widening it is a rules change for that faction (review + parity check), not a data edit.
const LOADOUT_BUNDLE_FACTIONS: Array[String] = ["ratmen"]

## The snapshot's identity, read once out of its `_manifest.json` and stamped into every act
## header (AiActRecorder._header_line, key "books"), so a corpus row names the exact texts it
## played with. Both empty while no snapshot has answered.
static var snapshot_sha256 := ""
static var snapshot_generated := ""
static var _snapshot_manifest_read := false


## Resets the rule-text stamp. Production never needs it — one arena game is one process —
## but a test (and any harness playing several games in one process) must be able to start
## from a known reading.
static func reset_rule_text_stamp() -> void:
	rule_text_ok = true
	rule_text_source = "none"
	snapshot_sha256 = ""
	snapshot_generated = ""
	_snapshot_manifest_read = false


## The ONE place a failed rule-text fetch is recorded: LOUD (push_error, naming the army
## book, its game system and what the API answered) and STAMPED (rule_text_ok goes false
## for the rest of the process). Every early `return` in `_fetch_army_book` /
## `_fetch_common_rules` goes through here; nothing else may clear the flag.
static func _rule_text_failed(detail: String, book_id: String, system: String) -> void:
	rule_text_ok = false
	push_error("OPRApiClient: rule text missing — army book '%s' (%s): %s. Description-driven rules (move modifiers) will be OFF for this army." % [
		book_id, system, detail])


# =============================================================================
# NML-1115: the book INDEX — the faction key without the network
# =============================================================================
## `faction_folder` is the second half of every registry key (`RulesRegistry.faction_of_unit`,
## and `p.faction_folder` on the Rust side), and it used to be known only once the army book
## had been fetched. A failed fetch left it "" and every faction-scoped rule lookup silently
## collapsed to the `common` fallback — the NML-1114 root cause. `army_books_index.json` is
## PUBLIC and text-free (armyId -> book name + slug + version, generated by
## `tools/army_books_index.py`; no rule text ever enters this repo, THIRD_PARTY.md), so the
## key is set in the NETWORK-FREE half of the import and a fetch failure can now cost only
## the rule TEXT, never the key.
const ARMY_BOOKS_INDEX_PATH := "res://assets/solo/army_books_index.json"
static var _books_index: Variant = null


## The index entry for (armyId, game-system abbrev), or {} when the book is not indexed
## (a hand-imported list from a book outside the bundled pools). Reads the file once.
static func book_index_entry(army_id: String, system_abbrev: String) -> Dictionary:
	if _books_index == null:
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ARMY_BOOKS_INDEX_PATH))
		_books_index = parsed if parsed is Dictionary else {}
	var section: Variant = (_books_index as Dictionary).get(system_abbrev, {})
	if not (section is Dictionary):
		return {}
	var entry: Variant = (section as Dictionary).get(army_id, {})
	return entry if entry is Dictionary else {}


# =============================================================================
# NML-1115: the book SNAPSHOT — the rule TEXT without the network
# =============================================================================
## Where the snapshot lives: the env override first (a fleet box gets the pool rsynced next to
## the AI lists), else the local `user://` default. Returns a directory path, existing or not.
static func snapshot_dir() -> String:
	var env := OS.get_environment(SNAPSHOT_DIR_ENV)
	return env if not env.is_empty() else SNAPSHOT_USER_DIR


## Reads one JSON file out of the snapshot directory. {} when absent or unparsable — the
## caller decides how loud that is (a missing BOOK is loud, a missing manifest is not: the
## texts can be present and usable while only the pin is unknown).
static func _snapshot_json(rel_path: String) -> Dictionary:
	var path := snapshot_dir().path_join(rel_path)
	if not FileAccess.file_exists(path):
		return {}
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return {}
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		push_error("OPRApiClient: army book snapshot file did not parse: %s" % path)
		return {}
	return json.data


## Pins the snapshot ONCE per process: its manifest sha256 (a digest over the per-file
## digests) and generation time. Called on the first snapshot hit, so a game that never
## touched the snapshot leaves both empty and the act header says so.
static func _pin_snapshot() -> void:
	if _snapshot_manifest_read:
		return
	_snapshot_manifest_read = true
	var manifest := _snapshot_json("_manifest.json")
	snapshot_sha256 = str(manifest.get("sha256", ""))
	snapshot_generated = str(manifest.get("generated", ""))


## The snapshot's copy of one army book, or {} on a miss. Book-SHAPED, so
## `_extract_rule_descriptions` / `_extract_spells` consume it exactly like an API payload.
func _snapshot_book(army_id: String, game_system_abbrev: String) -> Dictionary:
	if army_id.is_empty() or game_system_abbrev.is_empty():
		return {}
	if _snapshot_books.has(army_id):
		return _snapshot_books[army_id]
	var data := _snapshot_json("%s/%s.json" % [game_system_abbrev, army_id])
	if not data.has("name"):
		return {}
	_snapshot_books[army_id] = data
	_pin_snapshot()
	return data


## Is a snapshot EXPECTED here? True when the env names one (a fleet box always does, even
## if the rsync failed — that case must scream) or when the local directory exists. False on
## an ordinary install, which is never given one and where a miss is the normal reading.
static func _snapshot_expected() -> bool:
	return not OS.get_environment(SNAPSHOT_DIR_ENV).is_empty() \
		or DirAccess.dir_exists_absolute(SNAPSHOT_USER_DIR)


## One place a snapshot miss is reported. LOUD where a snapshot was expected (NML-1126's
## style: a corpus box must not quietly fall through to the network), a plain warning where
## none is configured at all — otherwise every ordinary import would raise an error per army
## for a file nobody ships it. Either way the fallback stamps "api", and that stamp
## is what `arena_match.rule_text_refused` acts on; the loudness is for humans, not the gate.
static func _snapshot_miss(book_id: String, system: String) -> void:
	var msg := "OPRApiClient: army book snapshot miss %s (%s) under '%s' — falling back to the LIVE API; this game's rule text is not pinned." % [
		book_id, system, snapshot_dir()]
	if _snapshot_expected():
		push_error(msg)
	else:
		push_warning(msg)


## `rule_text_source` for the act header. "api" is STICKY: once a single description came
## off the network the game is not a snapshot game any more, whatever landed afterwards —
## which is exactly the reading `arena_match.rule_text_refused` refuses to record.
static func _note_rule_text_source(source: String) -> void:
	if rule_text_source == "api":
		return
	rule_text_source = source


## Army data structure
class OPRArmy:
	var id: String = ""
	var name: String = ""
	var game_system: String = ""  # e.g., "gf" (grimdark-future), "aof" (age-of-fantasy)
	# A missing total and an explicit zero both cost zero internally. The sheet distinguishes them.
	var points_known := true
	var points: int = 0
	var points_limit: int = 0  # Optional Army Forge list limit, for the preview only.
	var player_id: int = 0  # Assigned player (1-4)
	var units: Array[OPRUnit] = []
	var model_count: int = 0
	var army_id: String = ""  # Army Book ID from API (e.g., "w7qor7b2kuifcyvk")
	var faction_name: String = ""  # Faction name from Army Book (e.g., "Alien Hives")
	var faction_folder: String = ""  # Normalized folder name (e.g., "alien_hives")
	var game_system_abbrev: String = ""  # Raw form: gf, gff, aof, aofs, aofr (for API calls)
	## The army book's own `versionString` ("3.5.3", "3.6.0"); "" when the book arrived without one
	## (an old snapshot, a synthetic payload). The v3.6 gate reads it, nothing else.
	var book_version: String = ""
	var rule_descriptions: Dictionary = {}  # special-rule name -> description text
	## The faction's spell list (from the army book). Each entry:
	## { "name": String, "threshold": int (spell-token cost to cast), "effect": String }.
	## Shown for caster units in the unit card + the casts dialog.
	var spells: Array = []

	func get_total_points() -> int:
		var total = 0
		for unit in units:
			total += unit.cost
		return total

	func get_unit_count() -> int:
		var count = 0
		for unit in units:
			count += unit.size
		return count


## Unit data structure
class OPRUnit:
	var id: String = ""
	var selection_id: String = ""
	## True if this unit is one half of an OPR "Combined" unit (two same-type
	## units merged into one larger unit). Both halves carry combined==true.
	var combined: bool = false
	## selectionId of the unit this one is joined to. For a Combined unit's
	## secondary half this points at the primary half; for a joined Hero it
	## points at the unit the Hero attached to.
	var join_to_unit: String = ""
	var name: String = ""
	var size: int = 1  # Number of models in unit
	var cost: int = 0  # Points cost
	var quality: int = 4  # Quality value (lower is better)
	var defense: int = 4  # Defense value (higher is better)
	var equipment: Array[String] = []
	## Per-model tool/equipment upgrades (non-weapon ArmyBookItems) carried by only a
	## SUBSET of the unit's models (count < size), e.g. "Synaptic Relay" on one model.
	## Each entry: {name: String, count: int}. Unit-wide items (count == size) are NOT
	## listed here; their granted rules still fold into special_rules. The
	## EquipmentDistributor pins these to specific models so the base ring labels them.
	var equipment_items: Array = []
	var special_rules: Array[String] = []
	## Display helper: item name -> [special-rule names it grants] (e.g. "Combat Shield" ->
	## ["Shielded"]). The granted rules ALSO stay in special_rules (functional / rules engine);
	## this map just lets the unit card show the item with a hover cascade instead of listing the
	## item and the rule it grants as flat siblings.
	var item_grants: Dictionary = {}
	var weapons: Array[OPRWeapon] = []
	var custom_name: String = ""  # User's nickname for the unit
	var upgrades: Array[String] = []  # Selected upgrade names
	var base_size_round: int = 32  # Recommended round base size in mm
	var base_size_square: int = 30  # Recommended square base size in mm
	var base_is_oval: bool = false  # True if base is oval (WIDTHxDEPTH format)
	## True for Age of Fantasy: Regiments — square/rectangular bases (rank-and-flank).
	var base_is_square: bool = false
	var base_width_mm: int = 32  # Width in mm (perpendicular to facing)
	var base_depth_mm: int = 32  # Depth in mm (in facing direction / "north")
	## True when the base was sized from Tough (no Army Forge recommendation) — a bracketless
	## vehicle/monster. Its base IS the intended footprint, so the model fits it exactly (no overhang),
	## unlike a small infantry round base where organic minis may spill over.
	var base_from_tough: bool = false
	## Stock wounds covered by the book base. Zero means no usable recommendation.
	var base_stock_tough: int = 0
	## A mount/vehicle upgrade (e.g. a Combat Bike) brings its OWN base + model. When present:
	## mount_base = [is_oval, width_mm, depth_mm] (overrides the foot base on the carrier model) and
	## mount_name is the upgrade name (used to fuzzy-pick a faction mount/bike GLB).
	var mount_base: Array = []
	var mount_name: String = ""
	## Game system this unit was imported for (gf/gff/aof/aofs/aofr). Drives
	## regiment mode downstream; carried so it survives into GameUnit.unit_properties.
	var game_system: String = ""

	## Natural base dimensions (mm) shared by the unit and individual equipment carriers.
	func base_properties() -> Dictionary:
		return {
			"base_size_round": base_size_round, "base_size_square": base_size_square,
			"base_is_oval": base_is_oval, "base_is_square": base_is_square,
			"base_width_mm": base_width_mm, "base_depth_mm": base_depth_mm,
			"base_from_tough": base_from_tough, "base_stock_tough": base_stock_tough,
		}

	## An INDEPENDENT copy of this profile — every field, with the arrays/dictionaries/weapons deep
	## copied, so mutating the copy (dropping a special rule, shrinking size) never reaches back into
	## the original. to_dict()/from_dict() cannot stand in for this: they carry only the display subset
	## a card needs, not the identity, upgrade and base fields a SPAWNED unit is built from.
	## Used by every rule that puts a fresh copy of an existing unit on the table (Reinforcement).
	func duplicate_unit() -> OPRUnit:
		var u := OPRUnit.new()
		u.id = id
		u.selection_id = selection_id
		u.combined = combined
		u.join_to_unit = join_to_unit
		u.name = name
		u.size = size
		u.cost = cost
		u.quality = quality
		u.defense = defense
		u.equipment.assign(equipment.duplicate())
		u.equipment_items = equipment_items.duplicate(true)
		u.special_rules.assign(special_rules.duplicate())
		u.item_grants = item_grants.duplicate(true)
		for w in weapons:
			u.weapons.append(OPRWeapon.from_dict(w.to_dict()))
		u.custom_name = custom_name
		u.upgrades.assign(upgrades.duplicate())
		u.base_size_round = base_size_round
		u.base_size_square = base_size_square
		u.base_is_oval = base_is_oval
		u.base_is_square = base_is_square
		u.base_width_mm = base_width_mm
		u.base_depth_mm = base_depth_mm
		u.base_from_tough = base_from_tough
		u.base_stock_tough = base_stock_tough
		u.mount_base = mount_base.duplicate(true)
		u.mount_name = mount_name
		u.game_system = game_system
		return u

	func get_display_name() -> String:
		if not custom_name.is_empty():
			return custom_name
		if size > 1:
			return "%s [%d]" % [name, size]
		return name

	## Get base radius in meters (for 3D spawning)
	func get_base_radius_meters() -> float:
		return (base_size_round / 2.0) * 0.001  # mm to meters

	## Get base diameter in meters
	func get_base_diameter_meters() -> float:
		return base_size_round * 0.001  # mm to meters

	## The base size as the player reads it: "32mm round", "35x60mm oval", "30mm square" or "25x50mm rectangular".
	func get_base_text() -> String:
		if base_is_square:
			if base_width_mm == base_depth_mm:
				return "%dmm square" % base_width_mm
			return "%dx%dmm rectangular" % [base_width_mm, base_depth_mm]
		if base_is_oval:
			return "%dx%dmm oval" % [base_width_mm, base_depth_mm]
		return "%dmm round" % base_size_round

	func get_stats_text() -> String:
		var lines: Array[String] = []
		lines.append("[b]%s[/b]" % get_display_name())
		lines.append("Q%d+ | D%d+" % [quality, defense])
		lines.append("%d models | %d pts | %s base" % [size, cost, get_base_text()])

		if not weapons.is_empty():
			lines.append("")
			lines.append("[u]Weapons:[/u]")
			for weapon in weapons:
				lines.append("• %s" % weapon.get_display_text())

		if not special_rules.is_empty():
			lines.append("")
			lines.append("[u]Special:[/u]")
			lines.append(", ".join(special_rules))

		return "\n".join(lines)

	## Serialize the display-relevant profile so a peer's unit card can show the FULL loadout
	## (weapons, equipment, rules, base) for a remotely-synced unit — the card reads source_data via
	## _get_opr_unit(). Only the fields the card actually reads are included (issue #73), to keep the
	## wire/save payload lean. Round-trips through GameUnit.to_dict/from_dict.
	func to_dict() -> Dictionary:
		var weapon_dicts: Array = []
		for w in weapons:
			weapon_dicts.append(w.to_dict())
		return {
			"weapons": weapon_dicts,
			"equipment": equipment.duplicate(),
			"special_rules": special_rules.duplicate(),
			"base_is_oval": base_is_oval,
			"base_width_mm": base_width_mm,
			"base_depth_mm": base_depth_mm,
			"base_size_round": base_size_round,
		}

	static func from_dict(data: Dictionary) -> OPRUnit:
		var u := OPRUnit.new()
		for wd in data.get("weapons", []):
			if wd is Dictionary:
				u.weapons.append(OPRWeapon.from_dict(wd))
		for e in data.get("equipment", []):
			u.equipment.append(str(e))
		for r in data.get("special_rules", []):
			u.special_rules.append(str(r))
		u.base_is_oval = bool(data.get("base_is_oval", false))
		u.base_width_mm = int(data.get("base_width_mm", 32))
		u.base_depth_mm = int(data.get("base_depth_mm", 32))
		u.base_size_round = int(data.get("base_size_round", 32))
		return u


## Weapon data structure
class OPRWeapon:
	var name: String = ""
	var range_value: int = 0  # 0 = melee
	var attacks: int = 1
	var special_rules: Array[String] = []
	var count: int = 1
	## Name of the upgrade item that grants this weapon (e.g. a Weapon Team's HE Autocannon), or ""
	## for a normal loadout weapon. Granted weapons are shown in the unit card but NOT independently
	## distributed (build_loadout skips them) — they belong to the item's model, which already has
	## the special-equipment ring + enlarged base.
	var from_item: String = ""
	## Original single target of an any-model weapon replacement. Keeps melee and
	## ranged alternatives in one distribution group; empty for ordinary loadouts.
	var replacement_target: String = ""

	func get_display_text() -> String:
		var count_str = "" if count <= 1 else "%dx " % count
		var range_str = "Melee" if range_value == 0 else "%d\"" % range_value
		var text = "%s%s (%s, A%d)" % [count_str, name, range_str, attacks]
		if not special_rules.is_empty():
			text += " [%s]" % ", ".join(special_rules)
		return text

	func to_dict() -> Dictionary:
		var out := {
			"name": name,
			"range_value": range_value,
			"attacks": attacks,
			"special_rules": special_rules.duplicate(),
			"count": count,
			"from_item": from_item,
		}
		# Only bundle-parsed factions ever set a target; every other payload stays byte-identical.
		if not replacement_target.is_empty():
			out["replacement_target"] = replacement_target
		return out

	static func from_dict(data: Dictionary) -> OPRWeapon:
		var w := OPRWeapon.new()
		w.name = str(data.get("name", ""))
		w.range_value = int(data.get("range_value", 0))
		w.attacks = int(data.get("attacks", 1))
		w.count = int(data.get("count", 1))
		w.from_item = str(data.get("from_item", ""))
		w.replacement_target = str(data.get("replacement_target", ""))
		for rule in data.get("special_rules", []):
			w.special_rules.append(str(rule))
		return w


## Safely convert a value to int (handles string, int, float, null)
## Also handles oval base format like "60x35" - returns the larger dimension
static func _safe_int(value, default: int = 0) -> int:
	if value == null:
		return default
	if value is int:
		return value
	if value is float:
		return int(value)
	if value is String:
		# Handle oval base format like "60x35" or "120x92"
		if "x" in value:
			var parts = value.split("x")
			if parts.size() >= 2:
				var width = parts[0].to_int() if parts[0].is_valid_int() else 0
				var depth = parts[1].to_int() if parts[1].is_valid_int() else 0
				# Return the larger dimension for sizing
				return max(width, depth)
		if value.is_valid_int():
			return value.to_int()
		elif value.is_valid_float():
			return int(value.to_float())
	return default


## Parse base size value and return [is_oval, width, depth]
## For round bases: returns [false, size, size]
## For oval bases like "60x35": returns [true, 35, 60] (width perpendicular to facing, depth in facing direction)
static func _parse_base_size(value, default: int = 32) -> Array:
	if value == null:
		return [false, default, default]

	if value is int:
		return [false, value, value]

	if value is float:
		return [false, int(value), int(value)]

	if value is String:
		# Handle oval base format like "60x35" or "120x92" (WIDTHxDEPTH)
		if "x" in value:
			var parts = value.split("x")
			if parts.size() >= 2:
				var first = parts[0].to_int() if parts[0].is_valid_int() else default
				var second = parts[1].to_int() if parts[1].is_valid_int() else default
				# Army Forge format: first number is WIDTH (larger), second is DEPTH (smaller)
				# But for miniatures, long side faces forward (north)
				# So: depth (facing direction) = larger value, width (perpendicular) = smaller value
				var depth = max(first, second)  # Long side in facing direction
				var width = min(first, second)  # Short side perpendicular
				return [true, width, depth]
		if value.is_valid_int():
			var size = value.to_int()
			return [false, size, size]
		elif value.is_valid_float():
			var size = int(value.to_float())
			return [false, size, size]

	return [false, default, default]


func _ready() -> void:
	_create_requests()


## A cancelled coroutine may still await request_completed. Give the next list
## and its book fresh signals so neither can wake the abandoned parser.
func cancel_pending_import() -> void:
	for request in [_http_request, _book_http_request]:
		request.cancel_request()
		request.queue_free()
	_create_requests()


func _create_requests() -> void:
	_http_request = HTTPRequest.new()
	add_child(_http_request)
	_http_request.request_completed.connect(_on_request_completed)

	# Separate HTTP request for army book fetches
	_book_http_request = HTTPRequest.new()
	add_child(_book_http_request)


## Import army from a local JSON file (Army Forge export)
func import_from_file(file_path: String) -> OPRArmy:
	var file = FileAccess.open(file_path, FileAccess.READ)
	if not file:
		push_error("OPRApiClient: Cannot open file: %s" % file_path)
		import_failed.emit("Cannot open file: %s" % file_path.get_file())
		return null

	var content = file.get_as_text()
	file.close()

	return await _parse_army_forge_json(content, file_path.get_file())


## Import an army from a saved TTS-API JSON payload — the exact body /api/tts returns.
## Runs the SAME parser as import_from_share_link (fully resolved units + army-book
## faction/rules fetch), so bundled fixtures reproduce a real online import exactly.
## Offline-regeneration seam for the tutorial board builder.
func import_from_tts_json(json_text: String) -> OPRArmy:
	return await _parse_tts_api_response(json_text)


## Import army from a share link or list ID
## Share link format: https://army-forge.onepagerules.com/share?id=XXX&name=YYY
## Or just the list ID: XXX
func import_from_share_link(share_link_or_id: String) -> OPRArmy:
	unit_list_error = ""
	link_error = ""
	var list_id = _extract_list_id(share_link_or_id)
	if list_id.is_empty():
		link_error = MISSING_LIST_ID_ERROR
		import_failed.emit(link_error)
		return null

	loading_progress.emit("Loading army from Army Forge...")

	# Call the TTS API endpoint
	var url = "%s/tts?id=%s" % [API_BASE_URL, list_id]

	var error = _http_request.request(url)
	if error != OK:
		push_error("OPRApiClient: HTTP request failed: %d" % error)
		import_failed.emit("Connection failed")
		return null

	# Wait for response
	var result = await _http_request.request_completed

	var response_code = result[1]
	var body = result[3]

	if response_code != 200:
		push_error("OPRApiClient: API returned %d" % response_code)
		import_failed.emit("API error: %d" % response_code)
		return null

	var json_text = body.get_string_from_utf8()
	return await _parse_tts_api_response(json_text)


## Extract list ID from share link or raw ID
func _extract_list_id(input: String) -> String:
	input = input.strip_edges()

	# If it's a URL, extract the id query parameter
	if input.to_lower().begins_with("http") or "/" in input or "?" in input:
		var query_start := input.find("?")
		if query_start < 0:
			return ""
		var query := input.substr(query_start + 1)
		var fragment := query.find("#")
		if fragment >= 0:
			query = query.substr(0, fragment)
		for param in query.split("&"):
			if param.begins_with("id="):
				return param.substr(3).strip_edges()
		return ""

	# Otherwise assume it's a raw ID
	return input


## Validate the whole roster before parsing a single unit or fetching its book.
func _valid_unit_rows(rows: Variant) -> bool:
	unit_list_error = ""
	if not rows is Array:
		unit_list_error = "The army has an invalid unit list."
	else:
		for i in rows.size():
			if not rows[i] is Dictionary or rows[i].is_empty():
				unit_list_error = "Invalid unit at row %d. Check the list in Army Forge and try again." % (i + 1)
				break
	if unit_list_error.is_empty():
		return true
	import_failed.emit(unit_list_error)
	return false


## The NETWORK-FREE half of the TTS import: army header, every unit through
## `_parse_tts_unit` (Army-Forge base recommendation + Tough fallback, item
## grants, typed upgrade gains, selectionId/joinToUnit) and the Combined fold.
## Split out so a HEADLESS tool can build the table's units with no HTTP and no
## scene: `tools/core_selfplay.gd` (the M3 oracle) hand-rolled a reduced copy of
## this and got 32 mm bases for everyone, no item grants, no aura input and rule
## names guessed out of upgrade LABEL text (NML-1105). NML-1115: the faction NAME
## and folder are answered here too, from the offline book index — the live book
## may refine them, but never has to be reached for the registry key. Only
## rule_descriptions and spells still need the network.
func build_army_offline(data: Dictionary) -> OPRArmy:
	link_error = ""
	var army = OPRArmy.new()

	# Parse army info
	army.id = data.get("id", str(Time.get_unix_time_from_system()))
	army.name = data.get("name", "Imported Army")
	army.game_system_abbrev = str(data.get("gameSystem", "gf"))
	army.game_system = _expand_game_system(army.game_system_abbrev)
	army.points_known = data.get("listPoints") != null
	if army.points_known:
		army.points = data.listPoints
	var limit = data.get("pointsLimit")
	if limit is int or limit is float:
		army.points_limit = int(limit)

	# Parse units - TTS API returns fully resolved units!
	var units_data = data.get("units", [])
	if not _valid_unit_rows(units_data):
		return null

	# Extract armyId from first unit (all units share the same armyId)
	if units_data.size() > 0:
		var first_unit = units_data[0]
		if first_unit is Dictionary:
			army.army_id = first_unit.get("armyId", "")
	# NML-1115: the registry key BEFORE any HTTP call.
	_apply_book_index(army)
	var bundles: bool = army.faction_folder in LOADOUT_BUNDLE_FACTIONS

	for unit_data in _mark_half_items(units_data):
		var unit = _parse_tts_unit(unit_data, army.game_system_abbrev, bundles)
		if unit:
			army.units.append(unit)
			army.model_count += unit.size

	# Fold OPR "Combined" unit halves into single larger units (e.g. 2x[5] -> 1x[10]).
	# model_count is the sum of model sizes and is unchanged by merging.
	army.units = _merge_combined_units(army.units, bundles)
	return army


## Stamps `faction_name` / `faction_folder` from the offline book index. No-op when the
## book is not indexed, so an unindexed import keeps today's behaviour (API, then the
## list-name folder guess).
static func _apply_book_index(army: OPRArmy) -> void:
	var entry := book_index_entry(army.army_id, army.game_system_abbrev)
	if entry.is_empty():
		return
	army.faction_name = str(entry.get("book_name", ""))
	army.faction_folder = str(entry.get("faction_folder", ""))


## The rules version this build plays: the rule maps' own `_meta.core_version` ("3.5.1"). Read
## from the SAME files the mechanics use, so a rules bump cannot leave a stale second constant
## behind. Cached per system; "" while the map is unreadable (a synthetic system, early boot).
static var _core_versions: Dictionary = {}

static func rules_core_version(system_abbrev: String) -> String:
	if _core_versions.has(system_abbrev):
		return _core_versions[system_abbrev]
	var version := ""
	var text := FileAccess.get_file_as_string("res://assets/solo/rules_mechanics_%s.json" % system_abbrev)
	var parsed = JSON.parse_string(text) if not text.is_empty() else null
	if parsed is Dictionary and parsed.get("_meta") is Dictionary:
		version = str((parsed["_meta"] as Dictionary).get("core_version", ""))
	_core_versions[system_abbrev] = version
	return version


## O-CITE: the player-visible rules citation for the CURRENT GAME's system - "GF 3.6", "AoF 3.6",
## "GFF 3.6", "AoFS 3.6", "AoF:R 3.5" - version from THAT system's rules_core_version (major.minor
## only), never a second constant. Callers pass RulesRegistry.system_of_unit(unit) for unit-scoped
## text and the army's game_system_abbrev (normalised) for game-scoped text. "gf/aof" stays for the
## legacy two-book wording.
static func rules_cite(system_abbrev: String) -> String:
	var system := system_abbrev.strip_edges().to_lower()
	if system == "gf/aof":
		return "GF/AoF " + _major_minor(rules_core_version("gf"))
	if system.is_empty() or rules_core_version(system).is_empty():
		system = "gf"
	return _rules_system_label(system) + " " + _major_minor(rules_core_version(system))


## The book label of a normalised system slug (the abbreviations the comments use).
static func _rules_system_label(system: String) -> String:
	match system:
		"gff": return "GFF"
		"aof": return "AoF"
		"aofs": return "AoFS"
		"aofr": return "AoF:R"
		_: return "GF"


## D5 (b), 27.10.2026: a book on OTHER rules is imported WITH a warning — the player may
## play on, the refusal for online rooms and saves follows in 0.3.15. Same major.minor = same rules,
## silent (3.6.1 books are fine on 3.6.0). "" when compatible or when either side says nothing.
## The sentence names the older side: a newer book plays on old rules, an older list may not match.
static func rules_version_warning(book_version: String, core_version: String, system_abbrev: String = "") -> String:
	if book_version.is_empty() or core_version.is_empty():
		return ""
	var book_mm := _major_minor(book_version)
	var core_mm := _major_minor(core_version)
	if book_mm.is_empty() or core_mm.is_empty() or book_mm == core_mm:
		return ""
	if book_mm.naturalnocasecmp_to(core_mm) < 0:
		return "Army Forge serves rules %s, this build plays %s — this list was built for the older rules, some units or rules may not match." % [
			book_version, core_version]
	if _is_spin_off_system(system_abbrev):
		return "Army Forge serves %s books, this build plays the %s core rules" % [book_version, core_version]
	return "Army Forge serves rules %s, this build plays %s — the game runs on the old rules." % [
		book_version, core_version]


## Spin-offs (GFF / AoFS / AoF:R): when Army Forge serves a newer book edition than the core
## rules the build plays, the warning names the book and the core instead of calling the game old.
static func _is_spin_off_system(system_abbrev: String) -> bool:
	return system_abbrev.strip_edges().to_lower() in ["gff", "aofs", "aofr"]


## "3.6.0" -> "3.6", "3.5.1" stays "3.5.1": drops a trailing zero patch only for display.
static func _display_version(version: String) -> String:
	var parts := version.strip_edges().split(".")
	while parts.size() > 2 and parts[parts.size() - 1] == "0":
		parts.remove_at(parts.size() - 1)
	return ".".join(parts)


## "3.6.0.1" -> "3.6"; "" when there is no dot to compare (a bare "3" says nothing about the rules).
static func _major_minor(version: String) -> String:
	var parts := version.strip_edges().split(".")
	if parts.size() < 2:
		return ""
	return "%s.%s" % [parts[0], parts[1]]


## Parse the TTS API response (contains full resolved unit data!)
func _parse_tts_api_response(json_text: String) -> OPRArmy:
	unit_list_error = ""
	link_error = ""
	var json = JSON.new()
	var error = json.parse(json_text)

	if error != OK:
		push_error("OPRApiClient: JSON parse error: %s" % json.get_error_message())
		import_failed.emit("Invalid API response format")
		return null

	var data = json.data
	if not data is Dictionary:
		import_failed.emit("Invalid army data")
		return null

	var army = build_army_offline(data)
	if army == null:
		return null

	# The book REFINES the faction name the index already set (NML-1115) and is the only
	# source of rule texts + spells; a failure now costs the texts, not the registry key.
	# And the book itself comes from the pinned SNAPSHOT first, the live API only when that
	# misses: the API's books drift weekly (one of the 87 the pools use was edited upstream
	# the day before this landed), so an unpinned game silently plays different movement
	# bands from the one recorded a week earlier. A miss is LOUD and stamps "api", which is
	# a reading a corpus run refuses to record.
	if not army.army_id.is_empty():
		var book_data := _snapshot_book(army.army_id, army.game_system_abbrev)
		var book_source := "snapshot"
		if book_data.is_empty():
			book_source = "api"
			_snapshot_miss(army.army_id, army.game_system_abbrev)
			book_data = await _fetch_army_book(army.army_id, army.game_system_abbrev)
		if not book_data.is_empty():
			army.faction_name = book_data.get("name", "")
			army.book_version = str(book_data.get("versionString", ""))
			# Normalize faction name for folder: "Alien Hives" -> "alien_hives"
			army.faction_folder = army.faction_name.to_lower().replace(" ", "_").replace("-", "_")
			# Army-book special-rule descriptions (faction-specific take precedence).
			_extract_rule_descriptions(army, book_data, book_source)
			# Faction spell list (shown for caster units).
			_extract_spells(army, book_data)

	# Common/system rule descriptions (shared rules: Tough, AP, Fast, ...).
	if not army.game_system_abbrev.is_empty():
		await _fetch_common_rules(army)

	# Fallback: If Army Book API failed but we have a list name, try using that
	if army.faction_folder.is_empty() and not army.name.is_empty():
		var potential_folder = army.name.to_lower().replace(" ", "_").replace("-", "_")
		# Check if folder exists using DirAccess.open (works with res:// paths)
		var glb_path = "res://assets/miniatures/%s/glb/" % potential_folder
		var dir = DirAccess.open(glb_path)
		if dir:
			army.faction_name = army.name
			army.faction_folder = potential_folder

	print("OPRApiClient: Loaded from API '%s' - %d units, %d pts, %d models (faction: %s)" % [
		army.name, army.units.size(), army.points, army.model_count, army.faction_name
	])

	army_loaded.emit(army)
	return army


## Estimate a round base size (mm) from a unit's Tough value, used when Army Forge
## gives no base recommendation (common for vehicles / large monsters). Bands follow
## the Asgard rulebook height categories (Tough -> size class). 0 = leave unchanged.
static func _base_size_from_tough(tough: int) -> int:
	if tough >= 18:
		return 150  # Titans
	if tough >= 12:
		return 120  # Large monsters / giants / large vehicles
	if tough >= 9:
		return 80
	if tough >= 6:
		return 60   # Monsters / vehicles
	if tough >= 3:
		return 40   # Large infantry / cavalry
	return 0        # Normal infantry: keep the default base


## True if an Army Forge base value is a real recommendation. Army Forge sends
## bases:{round:"none"} for models without one (many vehicles / monsters), so the
## dict is non-empty but carries no usable size — those must fall back to Tough.
static func _is_usable_base_value(value) -> bool:
	if value is int or value is float:
		return value > 0
	if value is String:
		var s: String = value.strip_edges().to_lower()
		if s.is_empty() or s == "none" or s == "null" or s == "0":
			return false
		return "x" in s or s.is_valid_int() or s.is_valid_float()
	return false


## Read the Tough(x) value from a special_rules array (0 if none).
static func _tough_from_rules(rules: Array) -> int:
	for rule in rules:
		var s := String(rule)
		if s.begins_with("Tough("):
			var v := s.trim_prefix("Tough(").trim_suffix(")")
			if v.is_valid_int():
				return v.to_int()
	return 0


## Keyword heuristics for sizing a bracketless big single model when Army Forge gives no base.
## Matched against the lower-cased unit name. Curated — extend per faction as needed.
## NML-993 — VEHICLE_KEYWORDS are checked FIRST because vehicle-heavy names ("APC", "tank",
## "transport", ...) commonly collide with walker-shaped words ("knight-pattern APC", "sentinel
## carrier"). Without the priority the walker ladder would size a wide-track transport like a
## tall biped — the community-reported "knight brothers APC undersized" bug.
const VEHICLE_KEYWORDS: Array[String] = ["apc", "tank", "transport", "carrier", "hover", "chariot", "buggy"]
const WALKER_KEYWORDS: Array[String] = ["walker", "mech", "dreadnought", "sentinel", "war-suit", "warsuit", "exo", "knight", "suit"]
const ARTILLERY_KEYWORDS: Array[String] = ["artillery", "cannon", "mortar", "howitzer", "battery", "ballista", "catapult", "bombard"]
const MONSTER_KEYWORDS: Array[String] = ["dragon", "beast", "monster", "wyrm", "behemoth", "daemon", "demon", "hive", "kraken", "hydra", "giant", "ogre", "troll"]
## EXACT unit names (lowercase) with no Army Forge base whose base comes from the OPR rulebook's base guide instead of
## the Tough fallback: [width_mm, depth_mm] of an OVAL (depth = the long / facing axis). Exact on purpose: a "titan"
## keyword would also reclassify the robot titans (Titan Lords, Vinci, Macaque, ...).
## "butcher titan" (Vampiric Undead, Army Forge 3.5.3: round "" / square ""): a stitched corpse GIANT. AoF Advanced
## Rules v3.5.1 p.4 Scale Conventions: giants are 100 mm tall and stand on a 120 mm oval base; the 92 mm short axis is the Army
## Forge oval every AoF titan with a listed base uses (120x92). Without this it read as a Tough(18) vehicle (105x170).
const BIG_MODEL_NAME_BASES: Dictionary = {"butcher titan": [92, 120]}


## Walker / monster base (ROUND mm) by Tough — tall, narrow footprint, so it grows MODESTLY with
## Tough and starts small (anchors: T6→50, T9→60, T12→80), unlike a wide vehicle.
static func _walker_base_mm(tough: int) -> int:
	if tough >= 18:
		return 120
	if tough >= 15:
		return 100
	if tough >= 12:
		return 80
	if tough >= 9:
		return 60
	if tough >= 6:
		return 50
	return 40


## Vehicle base (OVAL [width_mm, depth_mm], depth = long/facing axis) by Tough — wide footprint, so
## it starts larger (anchor: T6→90×52) and scales up the OPR oval ladder.
static func _vehicle_base_mm(tough: int) -> Array:
	if tough >= 18:
		return [105, 170]
	if tough >= 15:
		return [92, 150]
	if tough >= 12:
		return [92, 120]
	if tough >= 9:
		return [70, 105]
	if tough >= 6:
		return [52, 90]
	return [42, 75]


## Artillery base (OVAL [width_mm, depth_mm]) by Tough — a gun emplacement: oval but smaller than a
## vehicle and capped (never titan-sized).
static func _artillery_base_mm(tough: int) -> Array:
	if tough >= 9:
		return [52, 90]
	if tough >= 6:
		return [42, 75]
	return [35, 60]


## Classify a bracketless big single model into walker / vehicle / artillery / monster (or "" =
## infantry / cavalry / hero, sized by the old round ladder). Multi-model units are never a vehicle,
## and a keyword-less single model is only a vehicle once it's clearly big (Tough >= 6) — so tough
## heroes (Tough 3-5, no keyword) stay small round.
static func _classify_big_model(unit: OPRUnit, tough: int) -> String:
	if unit.size > 1:
		return ""
	var n := unit.name.to_lower()
	# NML-993 — vehicle keywords WIN over walker keywords for ambiguous names.
	# A "Knight Brothers APC" is a wide-track transport, not a knight-walker.
	for kw in VEHICLE_KEYWORDS:
		if kw in n:
			return "vehicle"
	for kw in WALKER_KEYWORDS:
		if kw in n:
			return "walker"
	for kw in ARTILLERY_KEYWORDS:
		if kw in n:
			return "artillery"
	for kw in MONSTER_KEYWORDS:
		if kw in n:
			return "monster"
	if tough >= 6:
		return "vehicle"
	return ""


## Size a unit's base when Army Forge gave no recommendation: classify the model by TYPE (keywords +
## Tough) and assign an OPR-standard base — ROUND for walkers / monsters / infantry, OVAL for
## vehicles / artillery. Tough drives the SIZE WITHIN a type, not the type itself (Tough is
## durability, not footprint). Never shrinks below an existing larger base.
##
## NML-994 — every fallback classification prints its decision so future "unit X is
## oversized/undersized" reports can name the classifier's actual verdict instead of guessing.
## The line goes to push_warning (not print) so it's visible in the editor console without
## drowning the game log. Skipped when the fallback is a no-op (small infantry / heroes).
static func _apply_tough_base_fallback(unit: OPRUnit) -> void:
	var tough := _tough_from_rules(unit.special_rules)
	if tough < 3:
		return  # normal infantry / heroes — keep the default base
	var exact: Variant = BIG_MODEL_NAME_BASES.get(unit.name.to_lower().strip_edges())
	if exact != null:
		push_warning("OPRBaseFallback: '%s' (size=%d, tough=%d) → rulebook base %dx%d oval" % [
			unit.name, unit.size, tough, int(exact[1]), int(exact[0])])
		_set_oval_base(unit, int(exact[0]), int(exact[1]))
		return
	var verdict := _classify_big_model(unit, tough)
	push_warning("OPRBaseFallback: '%s' (size=%d, tough=%d) → %s" % [
		unit.name, unit.size, tough, (verdict if not verdict.is_empty() else "large-infantry")])
	match verdict:
		"vehicle":
			var v := _vehicle_base_mm(tough)
			_set_oval_base(unit, int(v[0]), int(v[1]))
		"artillery":
			var a := _artillery_base_mm(tough)
			_set_oval_base(unit, int(a[0]), int(a[1]))
		"walker", "monster":
			_set_round_base(unit, _walker_base_mm(tough))
		_:
			_set_round_base(unit, _base_size_from_tough(tough))  # large infantry / cavalry


## Applies an Army Forge base recommendation (bases:{round,square}) to the unit. Returns true when a
## usable value was applied. PRECEDENCE RULE: explicit API base data WINS — callers may only use the
## Tough-derived fallback (_apply_tough_base_fallback) when this returns false. Shared by the TTS
## import AND the file/army-book import so both honour the same order (the file path used to skip the
## API bases entirely and always derive — the Great-Scorpion-on-a-small-base bug).
static func _apply_base_recommendation(unit: OPRUnit, bases: Variant, is_regiments: bool) -> bool:
	var round_size = bases.get("round", "") if bases is Dictionary else ""
	var square_size = bases.get("square", "") if bases is Dictionary else ""
	if is_regiments and _is_usable_base_value(square_size):
		# Age of Fantasy: Regiments uses square/rectangular bases. Reuse the oval
		# WIDTHxDEPTH parser (long side faces +Z / "north"); render as a box later.
		var parsed_sq = _parse_base_size(square_size, 25)
		unit.base_is_square = true
		unit.base_is_oval = false
		unit.base_width_mm = clampi(parsed_sq[1], 20, 150)
		unit.base_depth_mm = clampi(parsed_sq[2], 20, 150)
		unit.base_size_round = max(unit.base_width_mm, unit.base_depth_mm)
		unit.base_size_square = unit.base_size_round
		return true
	if _is_usable_base_value(round_size):
		# Parse base size including oval format like "60x35"
		var parsed = _parse_base_size(round_size, 32)
		unit.base_is_square = false
		unit.base_is_oval = parsed[0]
		unit.base_width_mm = clampi(parsed[1], 20, 150)
		unit.base_depth_mm = clampi(parsed[2], 20, 150)
		# base_size_round stores the larger dimension for compatibility
		unit.base_size_round = max(unit.base_width_mm, unit.base_depth_mm)
		unit.base_size_square = _safe_int(square_size, 30)
		unit.base_size_square = clampi(unit.base_size_square, 20, 150)
		return true
	return false


## Set a round base (mm), growing only (never shrink below an existing / default base).
static func _set_round_base(unit: OPRUnit, mm: int) -> void:
	if mm <= unit.base_size_round:
		return
	unit.base_is_oval = false
	unit.base_size_round = mm
	unit.base_width_mm = mm
	unit.base_depth_mm = mm
	unit.base_from_tough = true


## Set an oval base (width = short, depth = long / facing). Grows only: skipped if its long axis is
## no larger than the existing base's round-equivalent.
static func _set_oval_base(unit: OPRUnit, width_mm: int, depth_mm: int) -> void:
	if maxi(width_mm, depth_mm) <= unit.base_size_round:
		return
	unit.base_is_oval = true
	unit.base_width_mm = width_mm
	unit.base_depth_mm = depth_mm
	unit.base_size_round = maxi(width_mm, depth_mm)  # round-equivalent for code reading base_size_round
	unit.base_from_tough = true


## Fidelity audit wave 2, §2A.12 — rules whose OWN book text quantifies over ALL
## models: Shielded reads "Units where ALL MODELS have this rule get +1 to
## defense rolls". An item only a subset of the models carries cannot satisfy
## that quantifier, so its grant must never fold onto the unit's rule line (the
## Python port list_to_profile.py keeps the same constant verbatim);
## rule_on_all_models (unit.rs:1167-1174) re-reads the flat rule line and would
## otherwise arm the whole unit. Auras, relay rules (Spell Conduit, Extended
## Buff Range) and unit-wide tools are NOT in this family — their own text or
## the aura pass applies them unit-wide from a single carrier.
const ALL_MODELS_RULES: Array[String] = ["Shielded"]


## Parse a unit from TTS API response
## `bundles` = the unit's faction is in LOADOUT_BUNDLE_FACTIONS (see there); false keeps the
## pre-bundle parse byte-identical for every other faction.
func _parse_tts_unit(data: Dictionary, game_system_abbrev: String = "", bundles: bool = false) -> OPRUnit:
	var unit = OPRUnit.new()

	unit.game_system = game_system_abbrev
	unit.id = data.get("id", str(randi()))
	unit.selection_id = data.get("selectionId", "")
	unit.combined = data.get("combined", false)
	var join_target = data.get("joinToUnit", null)
	unit.join_to_unit = join_target if join_target is String else ""
	unit.name = data.get("name", "Unknown Unit")
	unit.custom_name = data.get("customName", "")
	unit.size = data.get("size", 1)
	unit.cost = data.get("cost", 0)
	unit.quality = data.get("quality", 4)
	unit.defense = data.get("defense", 4)

	# Parse base sizes from Army Forge recommendations. Army Forge returns
	# bases:{round:"none"} for models without one (many vehicles / monsters), so a
	# non-empty dict is not proof of a real recommendation — require a usable value.
	var is_regiments: bool = game_system_abbrev == "aofr"
	var had_base_recommendation: bool = _apply_base_recommendation(unit, data.get("bases", {}), is_regiments)

	# Parse special rules (TTS API uses "rules" field, not "specialRules")
	var rules_field = data.get("rules", null)
	var special_rules_field = data.get("specialRules", null)

	var rules = []
	if rules_field is Array:
		rules = rules_field
	elif special_rules_field is Array:
		rules = special_rules_field
	for rule in rules:
		if rule is String:
			unit.special_rules.append(rule)
		elif rule is Dictionary:
			var rule_str := _rule_to_string(rule)
			if not rule_str.is_empty():
				unit.special_rules.append(rule_str)

	# Remember stock Tough before an unbased mount can raise it.
	if had_base_recommendation:
		unit.base_stock_tough = EquipmentDistributor._parse_tough_rating(unit.special_rules)
	var has_item_base := false

	# Parse the loadout. Weapons (attacks > 0) become unit.weapons. Non-weapon items
	# (ArmyBookItem) are tools/upgrades: when only a SUBSET of the unit's models carry
	# one (count < size, e.g. "Synaptic Relay" on one model) keep it as structured
	# per-model equipment so EquipmentDistributor can pin it to a model and the base
	# ring can label it. Unit-wide items (count == size) stay folded into special_rules
	# as before, except a weapon-only container (no rule in its content) adds no rule
	# name. Granted abilities (Caster(2), Spell Conduit, ...) always fold into
	# special_rules, regardless of where the item itself is shown.
	var loadout = data.get("loadout", data.get("equipment", []))
	for item in loadout:
		var weapon = _parse_tts_weapon(item)
		if weapon and weapon.attacks > 0:
			unit.weapons.append(weapon)
			continue
		if item is String:
			if not item.is_empty() and item not in unit.special_rules:
				unit.special_rules.append(item)
			continue
		if not (item is Dictionary):
			continue

		var item_name: String = item.get("name", item.get("label", ""))
		var item_count: int = _safe_int(item.get("count", unit.size), unit.size)
		var per_model: bool = unit.size > 1 and item_count > 0 and (item_count < unit.size or item.has("one_half_only"))
		var granted: Array[String] = _granted_rules_of_item(item)
		# Remember which rules this item grants so the unit card can show the item with a hover
		# cascade (Combat Shield -> Shielded) instead of flat siblings. Functional folding into
		# special_rules below is unchanged.
		if not item_name.is_empty() and not granted.is_empty():
			unit.item_grants[item_name] = granted

		# Weapons the item grants (a Weapon Team's HE Autocannon + Crew) → show in the unit card's
		# Weapons list. Marked from_item so build_loadout does NOT distribute them again — they ride
		# with the item's model (which already carries the special-equipment ring + enlarged base).
		# Drop their names from the rules line (they're weapons now, not profile-less rules).
		var granted_weapons: Array = _granted_weapons_of_item(item)
		for gw in granted_weapons:
			gw.from_item = item_name
			gw.count = maxi(1, item_count)
			unit.weapons.append(gw)
			unit.special_rules.erase(gw.name)

		# Unit-wide mounts replace the foot base. Limited items carry their own dimensions
		# through the same distribution as their weapons and wounds.
		var item_bases = item.get("bases", null)
		var carrier_base: Dictionary = {}
		if item_bases is Dictionary and not item_bases.is_empty():
			unit.mount_name = item_name
			var target: OPRUnit = OPRUnit.new() if per_model else unit
			if _apply_base_recommendation(target, item_bases, is_regiments):
				unit.mount_base = [target.base_is_oval, target.base_width_mm, target.base_depth_mm]
				if per_model:
					carrier_base = target.base_properties()
				else:
					has_item_base = true

		if per_model:
			# Carried by a subset → pin to specific model(s) and show on the base ring.
			# Carry the item's granted rules ON the entry so the EquipmentDistributor can
			# apply a per-model stat (Tough) to only the carrier model (see below).
			var equipment_entry := {"name": item_name, "count": item_count, "rules": granted}
			if not carrier_base.is_empty():
				equipment_entry["item_base"] = carrier_base
			# Bundle factions: the item's weapons ride on the SAME carrier (a weapon team's gun).
			var item_weapons: Array = _item_weapon_profiles(item) if bundles else []
			if not item_weapons.is_empty():
				equipment_entry["weapons"] = item_weapons
			elif not bundles:
				# Every other faction: the weapons printed in THIS item ride on this entry's carriers, one copy each
				# (EquipmentDistributor), so two separate same-named items arm two carriers once. Not "weapons": no label.
				var printed: Array = _item_weapon_profiles(item)
				if not printed.is_empty():
					equipment_entry["item_weapons"] = printed
			unit.equipment_items.append(equipment_entry)
			if not item_name.is_empty() and item_name not in unit.equipment:
				unit.equipment.append(item_name)
		elif not item_name.is_empty() and item_name not in unit.special_rules:
			# Unit-wide tool → keep its name in the unit's rule line, unless the item carries
			# only weapons and grants no rule (a container, not a rule).
			if not granted.is_empty() or granted_weapons.is_empty():
				unit.special_rules.append(item_name)

		# Abilities the item grants stay unit-wide (rules engine / unit card), EXCEPT a
		# per-model Tough(X): OPR Core Rules — Tough is a PER-MODEL stat, so an upgrade
		# carried by a subset (weapon-team / special weapon) must not buff the base squad's
		# wounds. Its Tough rides on the equipment_items entry and is applied to the carrier
		# model only by EquipmentDistributor; folding it unit-wide here caused the squad-wide
		# Tough bug. §2A.12: an ALL-MODELS rule (Shielded — "units where ALL models have this
		# rule") is likewise withheld from a subset item's grants; one shield of three must
		# not arm the whole unit via rule_on_all_models.
		for granted_rule in granted:
			if per_model and (granted_rule.begins_with("Tough(") or granted_rule in ALL_MODELS_RULES):
				continue
			if granted_rule not in unit.special_rules:
				unit.special_rules.append(granted_rule)

	# Rule-only upgrades (Banner, Musician, ...) grant an ArmyBookRule DIRECTLY on the selected
	# upgrade option and are NOT mirrored into the resolved `loadout` (unlike item/weapon upgrades,
	# which are). Fold those into the unit's rules so the Banner/Musician actually show on the card.
	if not bundles:
		_apply_selected_upgrade_rules(unit, data.get("selectedUpgrades", []))
	else:
		var selected_rules: Array = data.get("selectedUpgrades", []).duplicate()
		# Model Forge's resolved combined export is one merged unit, with half B's
		# purchases retained separately. Real AF two-half exports omit this field.
		selected_rules.append_array(data.get("selectedUpgradesB", []))
		_apply_weapon_replacement_targets(unit.weapons, selected_rules)
		for entry in unit.equipment_items:
			if entry.has("weapons"):
				entry["replacement_slot"] = _item_replacement_slot(entry, selected_rules, unit.weapons)
		_apply_selected_upgrade_rules(unit, selected_rules)
		_apply_weapon_replacement_bundles(unit, selected_rules)

	# No base recommendation from Army Forge → estimate from Tough (vehicles/monsters).
	if has_item_base:
		unit.base_stock_tough = EquipmentDistributor._parse_tough_rating(unit.special_rules)
	elif not had_base_recommendation:
		_apply_tough_base_fallback(unit)

	return unit


## Combined halves are parsed one by one, so an item bought for all models of one half would count as the whole unit's,
## or be lost beside the other half's share. Where the other half does not have it on all its models too, it is marked and
## stays on its half's models. Returns a copy; the caller's list is not written to.
static func _mark_half_items(units_data: Array) -> Array:
	var rows := units_data.duplicate(true)
	for second: Dictionary in rows:
		var join: Variant = second.get("joinToUnit")
		if not (second.get("combined", false) and join is String and join != ""):
			continue
		for first: Dictionary in rows.filter(func(u: Dictionary) -> bool: return u.get("combined", false) and str(u.get("selectionId", "")) == join):
			var whole := [_whole_items(first), _whole_items(second)]
			for pair in [[whole[0], whole[1]], [whole[1], whole[0]]]:
				for item_name: String in pair[0]:
					if not pair[1].has(item_name):
						pair[0][item_name]["one_half_only"] = true
	return rows


## Item name -> the loadout entry that gives it to every model of this half (two or more models).
static func _whole_items(unit_data: Dictionary) -> Dictionary:
	var out := {}
	var size := _safe_int(unit_data.get("size", 1), 1)
	for item: Variant in unit_data.get("loadout", unit_data.get("equipment", [])) if size > 1 else []:
		if item is Dictionary and _safe_int(item.get("count", size), size) >= size:
			out[str(item.get("name", item.get("label", "")))] = item
	return out


## Folds rule-only upgrade gains (ArmyBookRule entries on a selectedUpgrade option) into the unit.
## Banner / Musician / Sergeant & co. grant a bonus that is relevant to the unit (Banner "+1 to
## morale" and Musician "+1\" move" apply to the WHOLE unit; Sergeant buffs its own attacks), so
## EVERY such gain is listed on the unit card as a rule (its effect text comes from the army-book /
## common-rules descriptions, shown on hover). Additionally, a role only a SUBSET of the models carry
## ("upgrade up to N models with one") is physically a specific model, so it ALSO becomes a per-model
## equipment_item whose base ring marks the bearer. Item/weapon gains are skipped: they already ride
## in the resolved `loadout`. One selectedUpgrade entry == one upgraded model.
func _apply_selected_upgrade_rules(unit, selected_upgrades: Array) -> void:
	var role_counts: Dictionary = {}      # rule name -> number of models that carry it
	var role_unit_wide: Dictionary = {}   # rule name -> true if any entry upgrades ALL models
	var role_command: Dictionary = {}     # rule name -> true for a command-group upgrade
	for su in selected_upgrades:
		if not (su is Dictionary):
			continue
		var option = su.get("option", {})
		if not (option is Dictionary):
			continue
		var affects_all := false
		var command_group := false
		var upgrade = su.get("upgrade", {})
		if upgrade is Dictionary:
			command_group = bool(upgrade.get("isCommandGroup", false))
			var affects = upgrade.get("affects", {})
			if affects is Dictionary and str(affects.get("type", "")) == "all":
				affects_all = true
		for gain in option.get("gains", []):
			if not (gain is Dictionary) or gain.get("type", "") != "ArmyBookRule":
				continue
			var full := _rule_to_string(gain).strip_edges()
			if full.is_empty():
				continue
			role_counts[full] = int(role_counts.get(full, 0)) + 1
			if affects_all:
				role_unit_wide[full] = true
			if command_group or full in ["Sergeant", "Musician", "Banner"]:
				role_command[full] = true
	for full in role_counts:
		var count: int = int(role_counts[full])
		# Every role's bonus is listed on the unit card as a rule (name + effect on hover).
		if full not in unit.special_rules:
			unit.special_rules.append(full)
		# A role only a SUBSET of the models carry ALSO gets a per-model equipment_item so the base
		# ring marks the bearer model. NOT added to `equipment` (which the card also renders) — that
		# would duplicate the rule line. A whole-unit ("all models") gain stays card-only.
		if unit.size > 1 and not bool(role_unit_wide.get(full, false)) and count < unit.size:
			var entry := {"name": full, "count": count, "rules": []}
			if bool(role_command.get(full, false)):
				entry["command_group"] = true
			unit.equipment_items.append(entry)


## The special-rule names an upgrade item GRANTS, read from both the "specialRules"
## (weapon-style) and "content" (upgrade-style) fields, formatted like "Caster(2)".
func _granted_rules_of_item(item: Dictionary) -> Array[String]:
	var result: Array[String] = []
	var raw: Array = []
	var raw_special = item.get("specialRules", [])
	if raw_special is Array:
		raw.append_array(raw_special)
	var raw_content = item.get("content", [])
	if raw_content is Array:
		raw.append_array(raw_content)
	for entry in raw:
		var granted := ""
		if entry is String:
			granted = entry
		elif entry is Dictionary:
			if entry.get("type", "") == "ArmyBookWeapon":
				continue  # a weapon profile (e.g. a Weapon Team's HE Autocannon) — surfaced as a
				# weapon in the unit card, not as a (profile-less) entry in the rules line
			granted = _rule_to_string(entry)
		if not granted.is_empty() and granted not in result:
			result.append(granted)
	return result


## The weapons an upgrade item grants (e.g. a Weapon Team's "HE Autocannon" + "Crew"), parsed from
## the ArmyBookWeapon entries in its "content". Real weapon profiles → surfaced in the unit card's
## Weapons list instead of as profile-less names in the rules line.
func _granted_weapons_of_item(item: Dictionary) -> Array:
	var weapons: Array = []
	var raw_content = item.get("content", [])
	if not (raw_content is Array):
		return weapons
	for entry in raw_content:
		if entry is Dictionary and entry.get("type", "") == "ArmyBookWeapon":
			var w = _parse_tts_weapon(entry)
			if w and w.attacks > 0:
				weapons.append(w)
	return weapons


## Serializable per-carrier weapon profiles. The outer item count owns distribution;
## a nested count is the number of copies carried by each recipient.
func _item_weapon_profiles(item: Dictionary) -> Array:
	var profiles: Array = []
	for weapon in _granted_weapons_of_item(item):
		profiles.append({"name": weapon.name, "range": weapon.range_value,
			"attacks": weapon.attacks, "count": weapon.count,
			"specialRules": weapon.special_rules.duplicate()})
	return profiles


static func _equipment_target_name(value: String) -> String:
	var name := value.strip_edges().to_lower()
	var rx := RegEx.new()
	rx.compile("^[0-9]+x?\\s+")
	return rx.sub(name, "").trim_suffix("s")


## Use the selected replacement's target weapon slot. Another selected replacement
## may already have renamed every remaining target (Hand Weapons -> Halberds), so
## its gain profiles also supply target-slot evidence. Additive items keep equip.
func _item_replacement_slot(item: Dictionary, selections: Array, weapons: Array) -> String:
	var target_slots: Dictionary = {}
	for weapon in weapons:
		if weapon.from_item.is_empty():
			target_slots[_equipment_target_name(weapon.name)] = "ranged" if weapon.range_value > 0 else "melee"
	for selection in selections:
		if not (selection is Dictionary):
			continue
		var upgrade: Dictionary = selection.get("upgrade", {})
		if upgrade.get("variant", "") != "replace":
			continue
		var slots: Array = []
		for gain in selection.get("option", {}).get("gains", []):
			if gain is Dictionary and gain.get("type", "") == "ArmyBookWeapon":
				var slot := "ranged" if int(gain.get("range", 0)) > 0 else "melee"
				if slot not in slots:
					slots.append(slot)
		if slots.size() == 1:
			for target in upgrade.get("targets", []):
				target_slots[_equipment_target_name(str(target))] = slots[0]
	for selection in selections:
		if not (selection is Dictionary):
			continue
		var upgrade: Dictionary = selection.get("upgrade", {})
		if upgrade.get("variant", "") != "replace":
			continue
		for gain in selection.get("option", {}).get("gains", []):
			if not (gain is Dictionary) or gain.get("type", "") != "ArmyBookItem":
				continue
			if gain.get("name", "") != item.name or _item_weapon_profiles(gain) != item.weapons:
				continue
			var slots: Array = []
			for target in upgrade.get("targets", []):
				var slot: String = target_slots.get(_equipment_target_name(str(target)), "")
				if not slot.is_empty() and slot not in slots:
					slots.append(slot)
			if slots.size() == 1:
				return slots[0]
	return ""


## A direct "replace any X" choice consumes the same per-model slot even when
## its new range differs. Infer only explicit single-target/single-weapon gains.
## Group membership travels with serialized weapons, including combined halves.
func _apply_weapon_replacement_targets(weapons: Array, selections: Array) -> void:
	var targets_by_name: Dictionary = {}
	for selection in selections:
		if not (selection is Dictionary):
			continue
		var upgrade: Dictionary = selection.get("upgrade", {})
		var targets: Array = upgrade.get("targets", [])
		var gains: Array = selection.get("option", {}).get("gains", [])
		if upgrade.get("variant", "") != "replace" or upgrade.get("affects", {}).get("type", "") != "any" or targets.size() != 1 or gains.size() != 1:
			continue
		var gain = gains[0]
		if not (gain is Dictionary) or gain.get("type", "") != "ArmyBookWeapon" or int(gain.get("count", 1)) != 1:
			continue
		var target := _equipment_target_name(str(targets[0]))
		for name in [target, _equipment_target_name(str(gain.get("name", "")))]:
			if not targets_by_name.has(name):
				targets_by_name[name] = []
			if target not in targets_by_name[name]:
				targets_by_name[name].append(target)
	for weapon in weapons:
		var candidates: Array = targets_by_name.get(_equipment_target_name(weapon.name), [])
		if weapon.from_item.is_empty() and candidates.size() == 1:
			weapon.replacement_target = candidates[0]


## Preserve a multi-target replacement as one per-model weapon bundle. Match
## full profiles: a remaining Bash(A2) must never become a gained Bash(A1).
func _apply_weapon_replacement_bundles(unit, selections: Array) -> void:
	var targets: Array = []
	var bundles: Array = []
	var remaining: Array = []
	for weapon in unit.weapons:
		remaining.append(weapon.count if weapon.from_item.is_empty() else 0)
	for selection in selections:
		if not (selection is Dictionary):
			continue
		var upgrade: Dictionary = selection.get("upgrade", {})
		var names: Array = upgrade.get("targets", [])
		if upgrade.get("variant", "") != "replace" or names.size() < 2:
			continue
		if upgrade.get("model", false) or upgrade.get("affects", {}).get("type", "") != "any" or not str(upgrade.get("select", {}).get("type", "")).is_empty():
			return
		var normalized: Array = []
		for name in names:
			normalized.append(_equipment_target_name(str(name)))
		if not targets.is_empty() and targets != normalized:
			return  # Overlapping replacement groups need explicit allocation.
		targets = normalized
		var profiles: Array = []
		for gain in selection.get("option", {}).get("gains", []):
			if not (gain is Dictionary) or gain.get("type", "") != "ArmyBookWeapon" or int(gain.get("count", 1)) != 1:
				return
			var parsed := _parse_tts_weapon(gain)
			var found := -1
			for i in range(unit.weapons.size()):
				if remaining[i] > 0 and _same_bundle_weapon(unit.weapons[i], parsed):
					found = i
					break
			if found < 0:
				return  # Transactional: leave malformed/incomplete exports untouched.
			remaining[found] -= 1
			profiles.append(_bundle_weapon_profile(parsed))
		if profiles.is_empty():
			return
		_merge_equipment_items(bundles, [_weapon_bundle_entry(profiles, 1, targets)], true)
	if targets.is_empty():
		return
	var selected_count := 0
	for bundle in bundles:
		selected_count += int(bundle.count)
	var base_count: int = unit.size - selected_count
	if base_count < 0:
		return
	var base_profiles: Array = []
	if base_count > 0:
		for name in targets:
			var found := -1
			for i in range(unit.weapons.size()):
				if remaining[i] > 0 and _equipment_target_name(unit.weapons[i].name) == name:
					if found >= 0 or remaining[i] != base_count:
						return
					found = i
			if found < 0:
				return
			base_profiles.append(_bundle_weapon_profile(unit.weapons[found]))
			remaining[found] = 0
		bundles.push_front(_weapon_bundle_entry(base_profiles, base_count, targets))
	# Reject partial consumption; from_item applies to an entire profile count.
	for i in range(unit.weapons.size()):
		if remaining[i] != 0 and remaining[i] != unit.weapons[i].count:
			return
		if remaining[i] > 0 and _equipment_target_name(unit.weapons[i].name) in targets:
			return
	for i in range(unit.weapons.size()):
		if remaining[i] == 0 and unit.weapons[i].from_item.is_empty():
			unit.weapons[i].from_item = "__weapon_bundle__:" + "|".join(targets)
	_merge_equipment_items(unit.equipment_items, bundles, true)


static func _same_bundle_weapon(a: OPRWeapon, b: OPRWeapon) -> bool:
	return a.name == b.name and a.range_value == b.range_value and a.attacks == b.attacks and a.special_rules == b.special_rules


static func _bundle_weapon_profile(weapon: OPRWeapon) -> Dictionary:
	return {"name": weapon.name, "range": weapon.range_value, "attacks": weapon.attacks,
		"count": 1, "specialRules": weapon.special_rules.duplicate()}


static func _weapon_bundle_entry(profiles: Array, count: int, targets: Array) -> Dictionary:
	return {"name": profiles[0].name, "count": count, "weapons": profiles,
		"rules": [], "bundle_only": true, "bundle_targets": targets.duplicate(),
		"replacement_target": "|".join(targets)}


## A completely unchanged combined half has no selected-upgrade metadata.
## Normalize it BEFORE merging, preserving first-half ordering on equal counts.
func _inherit_weapon_bundle_targets(unit, other) -> void:
	for item in unit.equipment_items:
		if item.get("bundle_only", false):
			return
	var targets: Array = []
	for item in other.equipment_items:
		if item.get("bundle_only", false):
			targets = item.get("bundle_targets", [])
			break
	if targets.is_empty():
		return
	var sources: Array = []
	var profiles: Array = []
	for name in targets:
		var found: OPRWeapon = null
		for weapon in unit.weapons:
			if _equipment_target_name(weapon.name) == name:
				if found != null or not weapon.from_item.is_empty() or weapon.count != unit.size:
					return
				found = weapon
		if found == null:
			return
		sources.append(found)
		profiles.append(_bundle_weapon_profile(found))
	for weapon in sources:
		weapon.from_item = "__weapon_bundle__:" + "|".join(targets)
	unit.equipment_items.push_front(_weapon_bundle_entry(profiles, unit.size, targets))


## Parse a weapon from TTS API response
## Returns null for non-weapon items (string items or items without attacks)
func _parse_tts_weapon(data) -> OPRWeapon:
	# String items are equipment/abilities, not weapons
	if data is String:
		return null

	if not data is Dictionary:
		return null

	var weapon = OPRWeapon.new()
	# Army Forge data carries stray leading/trailing spaces (" Heavy Sniper Rifle" produced
	# "fires  Heavy Sniper Rifle" with a double space in the battle log) — strip at the source.
	weapon.name = str(data.get("name", data.get("label", "Unknown"))).strip_edges()
	# Handle null values explicitly (get() returns null if key exists but value is null)
	var range_val = data.get("range", 0)
	weapon.range_value = range_val if range_val != null else 0
	var attacks_val = data.get("attacks", 0)
	weapon.attacks = attacks_val if attacks_val != null else 0
	var count_val = data.get("count", 1)
	weapon.count = count_val if count_val != null else 1

	var rules = data.get("specialRules", [])
	for rule in rules:
		if rule is String:
			weapon.special_rules.append(rule)
		elif rule is Dictionary:
			var rule_str := _rule_to_string(rule)
			if not rule_str.is_empty():
				weapon.special_rules.append(rule_str)

	return weapon


## Format rating value - removes decimal places for whole numbers (1.0 -> 1)
static func _format_rating(value) -> String:
	if value is float:
		# Check if it's a whole number
		if value == int(value):
			return str(int(value))
		return str(value)
	return str(value)


## One "Name(X)" special-rule string from an Army Forge rule entry. Type-safe across all real AF
## shapes: `rating` may be an int, float or String — or MISSING entirely with the rating living only
## inside `label` ("AP(2)"). That last shape silently degraded AP(X)/Deadly(X)/… to a bare, rating-less
## name (maintainer field-test: the Annihilator's AP(2) never reached the defender's save), and int
## ratings crashed the legacy file-import parser (`"".is_empty()` on an int). Single source of truth
## for every rule-entry → string conversion in this client.
static func _rule_to_string(rule: Dictionary) -> String:
	var rule_name := str(rule.get("name", ""))
	var rating: Variant = rule.get("rating", null)
	if rating != null and str(rating) != "":
		return "%s(%s)" % [rule_name, _format_rating(rating)]
	var label := str(rule.get("label", ""))
	if not rule_name.is_empty() and label.begins_with(rule_name + "(") and label.ends_with(")"):
		return label   # rating only present inside the label — keep the full "Name(X)" form
	return rule_name if not rule_name.is_empty() else label


## Parse Army Forge JSON export (the real format)
func _parse_army_forge_json(json_text: String, source_name: String = "") -> OPRArmy:
	unit_list_error = ""
	link_error = ""
	var json = JSON.new()
	var error = json.parse(json_text)

	if error != OK:
		push_error("OPRApiClient: JSON parse error: %s" % json.get_error_message())
		import_failed.emit("Invalid JSON format")
		return null

	var data = json.data
	if not data is Dictionary:
		import_failed.emit("Invalid army data format")
		return null

	var army = OPRArmy.new()

	# Parse top-level fields
	army.id = data.get("id", str(Time.get_unix_time_from_system()))
	army.name = data.get("armyName", data.get("list", {}).get("name", source_name.get_basename()))
	army.game_system_abbrev = str(data.get("gameSystem", "gf"))
	army.game_system = _expand_game_system(army.game_system_abbrev)
	army.points = data.get("listPoints", 0)

	# Get list data
	var list_data = data.get("list", {})
	army.model_count = list_data.get("modelCount", 0)

	if army.points == 0:
		army.points = list_data.get("pointsLimit", 0)

	# Get army book ID for fetching unit definitions
	var army_id = data.get("armyId", "")
	var army_ids = data.get("armyIds", [])
	if army_id.is_empty() and army_ids.size() > 0:
		army_id = army_ids[0]

	# Parse units from list
	var units_data = list_data.get("units", [])
	if not _valid_unit_rows(units_data):
		return null

	# NML-1115: the registry key from the offline index, before the network is touched.
	army.army_id = army_id
	_apply_book_index(army)

	# Try to load army book for full unit definitions
	var book_data = await _fetch_army_book(army_id, army.game_system_abbrev)

	for unit_data in units_data:
		var unit = _parse_unit_from_list(unit_data, book_data, army.game_system_abbrev)
		if unit:
			army.units.append(unit)

	# Fold OPR "Combined" unit halves into single larger units (e.g. 2x[5] -> 1x[10]).
	army.units = _merge_combined_units(army.units)

	# Special-rule descriptions: army-book first, then shared system rules.
	if not book_data.is_empty():
		_extract_rule_descriptions(army, book_data)
	if not army.game_system_abbrev.is_empty():
		await _fetch_common_rules(army)

	print("OPRApiClient: Loaded army '%s' - %d units, %d pts, %d models" % [
		army.name, army.units.size(), army.points, army.model_count
	])

	army_loaded.emit(army)
	return army


## Expand game system abbreviation
func _expand_game_system(abbrev: String) -> String:
	match abbrev:
		"gf": return "Grimdark Future"
		"gff": return "Grimdark Future: Firefight"
		"aof": return "Age of Fantasy"
		"aofs": return "Age of Fantasy: Skirmish"
		"aofr": return "Age of Fantasy: Regiments"
		_: return abbrev


## Fetch army book data from OPR API
func _fetch_army_book(army_id: String, game_system_abbrev: String) -> Dictionary:
	if army_id.is_empty():
		return {}

	# Check cache first
	if _army_books.has(army_id):
		return _army_books[army_id]

	loading_progress.emit("Loading army book data...")

	# The army-book endpoint REQUIRES the ?gameSystem= query param — without it the API
	# returns an empty body, so the faction's special rules + name would be missing.
	var gs_id := _game_system_id(game_system_abbrev)
	var url = "%s/army-books/%s?gameSystem=%d" % [API_BASE_URL, army_id, gs_id]

	var error = _book_http_request.request(url)
	if error != OK:
		_rule_text_failed("request could not start (error %d)" % error, army_id, game_system_abbrev)
		return {}

	# Wait for response
	var result = await _book_http_request.request_completed
	var response_code = result[1]
	var body = result[3]

	if response_code != 200:
		_rule_text_failed("army book API returned %d" % response_code, army_id, game_system_abbrev)
		return {}

	# Parse the response directly here
	var json = JSON.new()
	var parse_result = json.parse(body.get_string_from_utf8())
	if parse_result != OK:
		_rule_text_failed("army book response did not parse as JSON", army_id, game_system_abbrev)
		return {}

	var data = json.data
	if data is Dictionary and data.has("name"):
		_army_books[army_id] = data
		return data

	_rule_text_failed("army book response carried no 'name'", army_id, game_system_abbrev)
	return {}


# =============================================================================
# Special-rule descriptions (army-forge API)
# =============================================================================

## Maps a game-system abbreviation to the army-forge API game-system id.
static func _game_system_id(abbrev: String) -> int:
	match abbrev:
		"gf": return 2
		"gff": return 3
		"aof": return 4
		"aofs": return 5
		"aofr": return 6
		_: return 2


## Pulls special-rule name -> description pairs from an army-book response.
## Army-book rules take precedence over the shared common rules.
func _extract_rule_descriptions(army: OPRArmy, book_data: Dictionary, source := "api") -> void:
	for key in ["specialRules", "customRules"]:
		var rules = book_data.get(key, [])
		if not (rules is Array):
			continue
		for rule in rules:
			if rule is Dictionary:
				var rname := str(rule.get("name", ""))
				var desc := str(rule.get("description", ""))
				if not rname.is_empty() and not desc.is_empty():
					army.rule_descriptions[rname] = desc
					# NML-1126: text really landed, not just a 200. NML-1115: from where.
					_note_rule_text_source(source)


## Parse the faction's spell list from the army book. Each spell carries its casting cost
## (threshold = spell tokens to spend) + effect text; shown for caster units.
func _extract_spells(army: OPRArmy, book_data: Dictionary) -> void:
	var spells = book_data.get("spells", [])
	if not (spells is Array):
		return
	for sp in spells:
		if not (sp is Dictionary):
			continue
		var sname := str(sp.get("name", "")).strip_edges()
		if sname.is_empty():
			continue
		army.spells.append({
			"name": sname,
			"threshold": int(sp.get("threshold", 0)),
			"effect": str(sp.get("effect", "")),
		})


## The radius (inches) a spell projects from the caster, parsed from its effect text — the first
## `<n>"` token (e.g. "...within 12\", which..." → 12). 0 if the spell has no range (self /
## army-wide), in which case no preview ring is shown on hover.
static func spell_radius_inches(effect: String) -> int:
	var re := RegEx.new()
	if re.compile("(\\d+)\\s*[\"”]") != OK:
		return 0
	var m := re.search(effect)
	return int(m.get_string(1)) if m else 0


## The ring radius for a spell: `range_in` from the text-free spell map for the caster's
## (system, faction); 0 = no ring when the map does not know the spell.
static func spell_radius_for(system: String, faction: String, spell_name: String) -> int:
	return SpellsRegistry.range_in_for(system, faction, spell_name)


## Fetches the shared/common rule descriptions for the army's game system and merges
## them in WITHOUT overwriting army-book-specific descriptions. Cached per system.
func _fetch_common_rules(army: OPRArmy) -> void:
	var gs_id := _game_system_id(army.game_system_abbrev)
	if _common_rules_cache.has(gs_id):
		_merge_common_descriptions(army, _common_rules_cache[gs_id],
			str(_common_rules_source.get(gs_id, "api")))
		return
	# The snapshot's copy of this system's shared rules + traits, same shape as the API's.
	var snap := _snapshot_json("%s/_common.json" % army.game_system_abbrev)
	if snap.has("rules") or snap.has("traits"):
		_pin_snapshot()
		_common_rules_cache[gs_id] = snap
		_common_rules_source[gs_id] = "snapshot"
		_merge_common_descriptions(army, snap, "snapshot")
		return
	_snapshot_miss("_common", army.game_system_abbrev)
	var url = "%s/rules/common/%d" % [API_BASE_URL, gs_id]
	var error = _book_http_request.request(url)
	if error != OK:
		_rule_text_failed("common-rules request could not start (error %d)" % error,
			army.army_id, army.game_system_abbrev)
		return
	var result = await _book_http_request.request_completed
	var response_code = result[1]
	var body = result[3]
	if response_code != 200:
		_rule_text_failed("common rules API returned %d" % response_code,
			army.army_id, army.game_system_abbrev)
		return
	var json = JSON.new()
	if json.parse(body.get_string_from_utf8()) != OK or not (json.data is Dictionary):
		_rule_text_failed("common-rules response did not parse as JSON",
			army.army_id, army.game_system_abbrev)
		return
	_common_rules_cache[gs_id] = json.data
	_common_rules_source[gs_id] = "api"
	_merge_common_descriptions(army, json.data, "api")


## Merges common "rules" + "traits" ({name, description}) into the army's map,
## keeping any army-book-specific description already present (precedence).
func _merge_common_descriptions(army: OPRArmy, data: Dictionary, source := "api") -> void:
	for key in ["rules", "traits"]:
		var arr = data.get(key, [])
		if not (arr is Array):
			continue
		for rule in arr:
			if rule is Dictionary:
				var rname := str(rule.get("name", ""))
				var desc := str(rule.get("description", ""))
				if rname.is_empty() or desc.is_empty():
					continue
				if not army.rule_descriptions.has(rname):
					army.rule_descriptions[rname] = desc
					_note_rule_text_source(source)   # NML-1126 / NML-1115


## Returns the description for a special rule, or "" if unknown. Handles
## parameterised rules: "Tough(3)" / "AP(1)" fall back to the base "Tough" / "AP".
static func get_rule_description(rule_name: String, army: OPRArmy) -> String:
	if not army:
		return ""
	if army.rule_descriptions.has(rule_name):
		return army.rule_descriptions[rule_name]
	var paren := rule_name.find("(")
	if paren > 0:
		var base := rule_name.substr(0, paren).strip_edges()
		if army.rule_descriptions.has(base):
			return army.rule_descriptions[base]
	return ""


## HTTP request completed handler
func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		push_warning("OPRApiClient: API request failed (result=%d, code=%d)" % [result, response_code])
		return

	var json = JSON.new()
	var parse_result = json.parse(body.get_string_from_utf8())
	if parse_result != OK:
		push_warning("OPRApiClient: Failed to parse API response")
		return

	var data = json.data
	if data is Dictionary and data.has("_id"):
		var army_id = data.get("_id", "")
		if not army_id.is_empty():
			_army_books[army_id] = data


## Parse a unit from list data, enriching with book data if available
func _parse_unit_from_list(list_unit: Dictionary, book_data: Dictionary, game_system_abbrev: String = "") -> OPRUnit:
	var unit = OPRUnit.new()

	var unit_def_id = list_unit.get("id", "")
	var selection_id = list_unit.get("selectionId", "")

	unit.id = unit_def_id
	unit.selection_id = selection_id
	unit.game_system = game_system_abbrev
	unit.combined = list_unit.get("combined", false)
	var join_target = list_unit.get("joinToUnit", null)
	unit.join_to_unit = join_target if join_target is String else ""

	# Try to find unit definition in book data
	var unit_def = _find_unit_in_book(unit_def_id, book_data)

	if unit_def.is_empty():
		# No book data - create placeholder with ID
		unit.name = "Unit %s" % unit_def_id.left(6)
		unit.quality = 4
		unit.defense = 4
		unit.size = 1
		unit.cost = 0
	else:
		# Parse from book definition
		unit.name = unit_def.get("name", "Unknown Unit")
		unit.quality = unit_def.get("quality", 4)
		unit.defense = unit_def.get("defense", 4)
		unit.size = unit_def.get("size", 1)
		unit.cost = unit_def.get("cost", 0)

		# Parse special rules (via the type-safe _rule_to_string — the old inline block crashed on
		# int ratings and lost label-only ratings).
		var rules = unit_def.get("specialRules", [])
		for rule in rules:
			if rule is String:
				unit.special_rules.append(rule)
			elif rule is Dictionary:
				var rule_str := _rule_to_string(rule)
				if not rule_str.is_empty():
					unit.special_rules.append(rule_str)

		# Parse equipment/loadout
		var equipment = unit_def.get("equipment", [])
		for equip in equipment:
			var weapon = _parse_weapon(equip)
			if weapon:
				unit.weapons.append(weapon)

		var loadout = unit_def.get("loadout", [])
		for item in loadout:
			var weapon = _parse_weapon(item)
			if weapon:
				unit.weapons.append(weapon)

	# Parse selected upgrades
	var selected_upgrades = list_unit.get("selectedUpgrades", [])
	for upgrade in selected_upgrades:
		var upgrade_id = upgrade.get("upgradeId", "")
		if not upgrade_id.is_empty():
			var upgrade_def = _find_upgrade_in_book(upgrade_id, book_data)
			if not upgrade_def.is_empty():
				var upgrade_name = upgrade_def.get("name", upgrade_id)
				unit.upgrades.append(upgrade_name)
				# Add upgrade cost
				unit.cost += upgrade_def.get("cost", 0)

	# EXPLICIT API BASE DATA WINS: the army book delivers per-unit bases (e.g. the Great Scorpion's
	# round '60') — apply them exactly like the TTS path does. Only when the book gives no usable
	# value does the Tough-derived fallback size the base. (This path used to SKIP the book bases and
	# always derive, shrinking API-based units to the default/derived base.)
	if _apply_base_recommendation(unit, unit_def.get("bases", {}), game_system_abbrev == "aofr"):
		unit.base_stock_tough = EquipmentDistributor._parse_tough_rating(unit.special_rules)
	else:
		_apply_tough_base_fallback(unit)

	return unit


## Find unit definition in book data
func _find_unit_in_book(unit_id: String, book_data: Dictionary) -> Dictionary:
	if book_data.is_empty():
		return {}

	var units = book_data.get("units", [])
	for unit in units:
		if unit.get("id", "") == unit_id:
			return unit

	return {}


## Find upgrade definition in book data
func _find_upgrade_in_book(upgrade_id: String, book_data: Dictionary) -> Dictionary:
	if book_data.is_empty():
		return {}

	var upgrade_packages = book_data.get("upgradePackages", [])
	for package in upgrade_packages:
		var sections = package.get("sections", [])
		for section in sections:
			var options = section.get("options", [])
			for option in options:
				if option.get("id", "") == upgrade_id:
					return option

	return {}


## Parse a weapon from equipment/loadout data
func _parse_weapon(data) -> OPRWeapon:
	if data is String:
		var str_weapon = OPRWeapon.new()
		str_weapon.name = data
		return str_weapon

	if not data is Dictionary:
		return null

	var weapon = OPRWeapon.new()
	weapon.name = str(data.get("name", data.get("label", "Unknown Weapon"))).strip_edges()   # source-strip (see above)
	weapon.range_value = data.get("range", 0)
	weapon.attacks = data.get("attacks", 1)
	weapon.count = data.get("count", 1)

	var rules = data.get("specialRules", [])
	for rule in rules:
		if rule is String:
			weapon.special_rules.append(rule)
		elif rule is Dictionary:
			# _rule_to_string is type-safe: the old inline block crashed on int/float ratings
			# (`is_empty` on a non-String), silently DROPPING the whole weapon on this path.
			var rule_str := _rule_to_string(rule)
			if not rule_str.is_empty():
				weapon.special_rules.append(rule_str)

	return weapon


## Folds OPR "Combined" unit halves into single larger units.
## OPR rule (core): two units of the SAME type may be Combined into one unit at
## list-building (e.g. 2x[5 models] -> 1x[10 models]). Army Forge exports both
## halves as separate entries, each with combined==true; the secondary half's
## joinToUnit points at the primary (anchor) half's selectionId. We fold the
## secondary into the anchor - summing model count, cost and weapon counts - and
## drop it from the unit list.
## A joined Hero (combined==false, joinToUnit set) is a distinct model and is
## intentionally left as its own unit.
## `bundles`: the halves were parsed with loadout bundles (LOADOUT_BUNDLE_FACTIONS); only then do
## bundle identity, item profiles and replacement targets take part in the merge.
func _merge_combined_units(units: Array[OPRUnit], bundles: bool = false) -> Array[OPRUnit]:
	# Index the anchor halves (combined, no joinToUnit) by their selectionId.
	var anchors_by_selection: Dictionary = {}
	for unit in units:
		if unit.combined and unit.join_to_unit.is_empty() and not unit.selection_id.is_empty():
			anchors_by_selection[unit.selection_id] = unit

	var merged: Array[OPRUnit] = []
	for unit in units:
		# Secondary half of a Combined unit: fold it into its anchor and drop it.
		if unit.combined and not unit.join_to_unit.is_empty() and anchors_by_selection.has(unit.join_to_unit):
			var anchor: OPRUnit = anchors_by_selection[unit.join_to_unit]
			if bundles:
				_inherit_weapon_bundle_targets(anchor, unit)
				_inherit_weapon_bundle_targets(unit, anchor)
			anchor.size += unit.size
			anchor.cost += unit.cost
			_merge_weapon_counts(anchor.weapons, unit.weapons, bundles)
			# Per-model equipment/roles (a Sergeant / Banner / weapon-team item on the SECONDARY half)
			# must survive the merge: they drive the base ring, per-model Tough AND the loadout-variant
			# model (`#crest`). Dropping them silently de-cresetd combined squads' sergeants.
			_merge_equipment_items(anchor.equipment_items, unit.equipment_items, bundles)
			for equip_name in unit.equipment:
				if equip_name not in anchor.equipment:
					anchor.equipment.append(equip_name)
			# Unit-wide rule lines only the secondary half carried (its Banner's rule, an upgrade-granted
			# ability) stay on the merged card.
			for rule in unit.special_rules:
				if rule not in anchor.special_rules:
					anchor.special_rules.append(rule)
			for item_name in unit.item_grants:
				if not anchor.item_grants.has(item_name):
					anchor.item_grants[item_name] = unit.item_grants[item_name]
			continue
		merged.append(unit)

	return merged


## Folds `extra` per-model equipment items into `target`, summing counts for same-named items so a
## merged Combined unit keeps BOTH halves' Sergeants/Banners/weapon-team items (each with its ring,
## per-model Tough and `#<slug>` variant model).
## With `bundles`, two same-named items merge only when their whole bundle identity matches (two
## different weapon teams stay two entries).
static func _merge_equipment_items(target: Array, extra: Array, bundles: bool = false) -> void:
	for item in extra:
		var item_name: String = str(item.get("name", ""))
		var existing: Dictionary = {}
		for t in target:
			if str(t.get("name", "")) != item_name:
				continue
			if t.get("item_weapons", []) != item.get("item_weapons", []):
				continue   # two items of one name that print different weapons stay two entries
			if bundles and not (t.get("weapons", []) == item.get("weapons", []) \
					and t.get("rules", []) == item.get("rules", []) \
					and t.get("replacement_slot", "") == item.get("replacement_slot", "") \
					and t.get("replacement_target", "") == item.get("replacement_target", "") \
					and t.get("bundle_only", false) == item.get("bundle_only", false)):
				continue
			existing = t
			break
		if existing.is_empty():
			target.append(item)
		else:
			existing["count"] = int(existing.get("count", 1)) + int(item.get("count", 1))


## Folds `extra` weapons into `target`, summing counts for identical weapons
## (same name/range/attacks/rules) so a merged unit shows e.g. "Rifle x10".
## With `bundles`, an item-granted or bundled weapon never folds into a plain one, and a
## replacement target travels with the merged count.
func _merge_weapon_counts(target: Array[OPRWeapon], extra: Array[OPRWeapon], bundles: bool = false) -> void:
	for weapon in extra:
		var existing_match: OPRWeapon = null
		for existing in target:
			if existing.name == weapon.name \
					and existing.range_value == weapon.range_value \
					and existing.attacks == weapon.attacks \
					and existing.special_rules == weapon.special_rules:
				if bundles:
					if existing.from_item != weapon.from_item:
						continue
					if not existing.replacement_target.is_empty() and not weapon.replacement_target.is_empty() and existing.replacement_target != weapon.replacement_target:
						continue
					if existing.replacement_target.is_empty():
						existing.replacement_target = weapon.replacement_target
				existing_match = existing
				break
		if existing_match:
			existing_match.count += weapon.count
		else:
			target.append(weapon)


func named_unit_profile(book_id: String, system: String, faction: String,
		unit_name: String, count: int) -> OPRUnit:
	var book: Dictionary = _cached_book(book_id, system, faction)
	if book.is_empty():
		book = await _fetch_army_book(book_id, system)
	return _parse_named_unit(book, system, unit_name, count)


## Spawn PR 1/2 (design docs/archive/plans/SPAWN_DESIGN_2026-09-08.md §3.1): the SYNC twin
## of named_unit_profile — same lookup ladder (cache, snapshot) MINUS the network
## fetch: a miss answers null, and the caller drops the entry loudly instead of
## blocking. Exists because the act recorder's header write is synchronous
## (act_recorder.gd _header_line) and Godot forbids calling a coroutine un-awaited;
## the async original keeps the fetch as its third ladder rung.
func named_unit_profile_sync(book_id: String, system: String, faction: String,
		unit_name: String, count: int) -> OPRUnit:
	var book: Dictionary = _cached_book(book_id, system, faction)
	return _parse_named_unit(book, system, unit_name, count)


## The two non-network rungs of named_unit_profile's book ladder: faction match
## off the book index when no id is given, then the cache, then the pinned snapshot.
func _cached_book(book_id: String, system: String, faction: String) -> Dictionary:
	if book_id.is_empty():
		book_index_entry("", system)
		var section: Dictionary = (_books_index as Dictionary).get(system, {})
		for candidate in section:
			if str(section[candidate].get("faction_folder", "")) == faction:
				book_id = candidate
				break
	var book: Dictionary = _army_books.get(book_id, {})
	if book.is_empty():
		book = _snapshot_book(book_id, system)
	return book


## The shared tail of both named_unit_profile variants above — the definition
## scan and the count stamping; never forked.
func _parse_named_unit(book: Dictionary, system: String, unit_name: String,
		count: int) -> OPRUnit:
	if count <= 0:
		return null
	var definition: Dictionary = _named_unit_definition(book, unit_name)
	if definition.is_empty():
		return null
	var profile := _parse_unit_from_list({"id": definition["id"]}, book, system)
	profile.size = count
	profile.game_system = system
	return profile


## The book definition a Spawn/Split target names: the exact name first, then
## its number variant (a trailing "s" added or dropped), because a book may name
## the target in the plural while defining the unit in the singular (a skirmish
## book's "Split(Lesser Change Horrors [1])" next to its "Lesser Change Horror").
## The variant is tried only when no exact name matches, and it is logged.
func _named_unit_definition(book: Dictionary, unit_name: String) -> Dictionary:
	var variant: String = unit_name.left(-1) if unit_name.ends_with("s") \
			else unit_name + "s"
	for wanted in [unit_name, variant]:
		for definition in book.get("units", []):
			if definition is Dictionary and str(definition.get("name", "")) == wanted:
				if wanted != unit_name:
					print("OPRApiClient: named unit '%s' resolved to the book's '%s'" \
							% [unit_name, wanted])
				return definition
	return {}
