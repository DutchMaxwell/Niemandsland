extends GdUnitTestSuite
## Mount/carrier model lookup: per-faction mount aliases (consulted before fuzzy match)
## and unambiguous same-faction mounted-model matching for bikes, discs, horses, steeds
## and rider mounts. Uses fictional fixtures only.

const ModelLibraryScript := preload("res://scripts/model_library.gd")
const OPRArmyManagerScript := preload("res://scripts/opr_army_manager.gd")
const OPRApiClientScript := preload("res://scripts/opr_api_client.gd")

const _SYNTH_MANIFEST: String = """{
	"version": 1, "base_url": "",
	"models": {
		"vale/captain": {"url": "a.glb", "sha256": "a", "size": 1},
		"vale/bikers": {"url": "b.glb", "sha256": "b", "size": 1},
		"crag/captain": {"url": "c.glb", "sha256": "c", "size": 1},
		"crag/raider cavalry": {"url": "d.glb", "sha256": "d", "size": 1},
		"fen/warden": {"url": "e.glb", "sha256": "e", "size": 1},
		"fen/bone horsemen": {"url": "f.glb", "sha256": "f", "size": 1},
		"mist/seer": {"url": "g.glb", "sha256": "g", "size": 1},
		"mist/sky disk riders": {"url": "h.glb", "sha256": "h", "size": 1},
		"dune/captain": {"url": "i.glb", "sha256": "i", "size": 1},
		"dune/hoverboard riders": {"url": "j.glb", "sha256": "j", "size": 1},
		"dune/bug riders": {"url": "k.glb", "sha256": "k", "size": 1},
		"dune/big bug": {"url": "l.glb", "sha256": "l", "size": 1},
		"dune/glider riders": {"url": "m.glb", "sha256": "m", "size": 1},
		"dune/boar riders": {"url": "n.glb", "sha256": "n", "size": 1},
		"dune/giant slug": {"url": "o.glb", "sha256": "o", "size": 1},
		"ridge/captain": {"url": "p.glb", "sha256": "p", "size": 1},
		"ridge/captain#spear": {"url": "q.glb", "sha256": "q", "size": 1},
		"ridge/raider cavalry": {"url": "r.glb", "sha256": "r", "size": 1},
		"hollow/captain": {"url": "s.glb", "sha256": "s", "size": 1},
		"hollow/red bikers": {"url": "t.glb", "sha256": "t", "size": 1},
		"hollow/blue bikers": {"url": "u.glb", "sha256": "u", "size": 1},
		"hollow/red cavalry": {"url": "v.glb", "sha256": "v", "size": 1},
		"hollow/blue cavalry": {"url": "w.glb", "sha256": "w", "size": 1},
		"cinder/captain": {"url": "x.glb", "sha256": "x", "size": 1},
		"cinder/captain#spear": {"url": "y.glb", "sha256": "y", "size": 1},
		"cinder/sky glider": {"url": "z.glb", "sha256": "z", "size": 1},
		"cinder/storm chariot": {"url": "aa.glb", "sha256": "aa", "size": 1}
	}
}"""


func _mgr_with_synth_lib(in_tree: bool = false) -> OPRArmyManager:
	var m: OPRArmyManager = auto_free(OPRArmyManagerScript.new())
	var lib: ModelLibrary = ModelLibraryScript.new()
	if in_tree:
		add_child(lib)
	auto_free(lib)
	lib.apply_manifest_text(_SYNTH_MANIFEST)
	m.model_library = lib
	return m


func test_bike_compound_and_hyphenated_names_resolve_to_faction_bikers() -> void:
	var m := _mgr_with_synth_lib()
	assert_str(m._find_mount_glb_name("Sky-Bike", "vale")).is_equal("bikers")
	assert_str(m._find_mount_glb_name("Hover Jetbike", "vale")).is_equal("bikers")
	assert_str(m._find_mount_glb_name("Flying Jetbike", "vale")).is_equal("bikers")
	assert_str(m._find_mount_glb_name("Scout Trike", "vale")).is_equal("bikers")


func test_horse_and_steed_resolve_to_faction_cavalry_or_horsemen() -> void:
	var m := _mgr_with_synth_lib()
	assert_str(m._find_mount_glb_name("Raider Horse", "crag")).is_equal("raider cavalry")
	assert_str(m._find_mount_glb_name("Cyborg Horse", "crag")).is_equal("raider cavalry")
	assert_str(m._find_mount_glb_name("War Steed", "crag")).is_equal("raider cavalry")
	assert_str(m._find_mount_glb_name("Iron Horse", "fen")).is_equal("bone horsemen")
	assert_str(m._find_mount_glb_name("Ash Steed", "fen")).is_equal("bone horsemen")


func test_disc_spelling_variant_resolves_to_faction_disk_riders() -> void:
	var m := _mgr_with_synth_lib()
	assert_str(m._find_mount_glb_name("Disc of Mist", "mist")).is_equal("sky disk riders")


func test_head_noun_and_creature_mount_resolve_to_faction_riders() -> void:
	var m := _mgr_with_synth_lib()
	assert_str(m._find_mount_glb_name("Hoverboard", "dune")).is_equal("hoverboard riders")
	assert_str(m._find_mount_glb_name("Combat Bug", "dune")).is_equal("bug riders")
	assert_str(m._find_mount_glb_name("Glider", "dune")).is_equal("glider riders")
	assert_str(m._find_mount_glb_name("Boar Mount", "dune")).is_equal("boar riders")
	assert_str(m._find_mount_glb_name("Giant Snail", "dune")).is_equal("giant slug")


func test_carrier_mount_beats_foot_only_weapon_variant() -> void:
	var m := _mgr_with_synth_lib(true)
	var u_mounted := OPRApiClientScript.OPRUnit.new()
	u_mounted.name = "Captain"
	u_mounted.size = 1
	u_mounted.mount_name = "Raider Horse"
	var labels_mounted: Array = OPRArmyManagerScript._labels_with_mount(
		[["Spear"]], u_mounted.mount_name
	)
	var mount_glb: String = m._find_mount_glb_name(u_mounted.mount_name, "ridge")
	assert_str(mount_glb).is_equal("raider cavalry")
	# Foot weapon variant `#spear` must not shadow the faction's mounted model.
	var picked_mounted: String = m._spawn_model_name(
		u_mounted, labels_mounted, 0, "ridge", mount_glb
	)
	assert_str(picked_mounted).is_equal("raider cavalry")

	# Without a mounted model in the faction, the foot weapon variant is still kept.
	var u_unmatched := OPRApiClientScript.OPRUnit.new()
	u_unmatched.name = "Captain"
	u_unmatched.size = 1
	u_unmatched.mount_name = "Raider Horse"
	var labels_unmatched: Array = OPRArmyManagerScript._labels_with_mount(
		[["Spear"]], u_unmatched.mount_name
	)
	var no_mount_glb: String = m._find_mount_glb_name(u_unmatched.mount_name, "cinder")
	assert_str(no_mount_glb).is_equal("")
	var picked_foot: String = m._spawn_model_name(
		u_unmatched, labels_unmatched, 0, "cinder", no_mount_glb
	)
	assert_str(picked_foot).is_equal("Captain#spear")


func test_ambiguous_candidates_non_mounts_and_other_factions_keep_foot_model() -> void:
	var m := _mgr_with_synth_lib()
	# Tied candidates in the same faction stay empty (keep today's behaviour).
	assert_str(m._find_mount_glb_name("Sky-Bike", "hollow")).is_equal("")
	assert_str(m._find_mount_glb_name("Iron Horse", "hollow")).is_equal("")
	# A matching modifier breaks the tie cleanly.
	assert_str(m._find_mount_glb_name("Red Horse", "hollow")).is_equal("red cavalry")
	# Non-mount gear never maps to a mounted model.
	assert_str(m._find_mount_glb_name("Ballistic Vest", "vale")).is_equal("")
	assert_str(m._find_mount_glb_name("Raider Vest", "crag")).is_equal("")
	assert_str(m._find_mount_glb_name("Holy Wings", "vale")).is_equal("")
	assert_str(m._find_mount_glb_name("Airdrop Jetpack", "vale")).is_equal("")
	assert_str(m._find_mount_glb_name("Hover Alert-Drone", "vale")).is_equal("")
	# Never crosses into another faction's models.
	assert_str(m._find_mount_glb_name("Raider Horse", "cinder")).is_equal("")
	assert_str(m._find_mount_glb_name("Combat Bike", "cinder")).is_equal("")


func test_per_faction_mount_alias_consulted_before_fuzzy_and_scoped() -> void:
	var m := _mgr_with_synth_lib()
	var lib: ModelLibrary = m.model_library
	assert_bool(lib.has_method("set_mount_alias")).is_true()
	if not lib.has_method("set_mount_alias"):
		return
	# Explicit per-faction alias resolves even when fuzzy keywords would miss.
	lib.call("set_mount_alias", "cinder", "Storm Disc", "Sky Glider")
	assert_str(m._find_mount_glb_name("Storm Disc", "cinder")).is_equal("sky glider")
	# Alias wins BEFORE fuzzy matching ("War Chariot" would fuzzy-match "storm chariot").
	lib.call("set_mount_alias", "cinder", "War Chariot", "Sky Glider")
	assert_str(m._find_mount_glb_name("War Chariot", "cinder")).is_equal("sky glider")
	# Faction-scoped: never applies to another faction.
	assert_str(m._find_mount_glb_name("Storm Disc", "vale")).is_equal("")
	# Missing target in manifest is ignored instead of returning a broken key.
	lib.call("set_mount_alias", "cinder", "Ghost Bike", "Nonexistent Mount")
	assert_str(m._find_mount_glb_name("Ghost Bike", "cinder")).is_equal("")


func test_usable_base_mount_fallback_records_diagnostic() -> void:
	var m := _mgr_with_synth_lib(true)
	var holder: ObjectManager = ObjectManager.new()
	add_child(holder)
	auto_free(holder)
	m.object_manager = holder
	assert_bool("_mount_fallback_count" in m).is_true()
	if not ("_mount_fallback_count" in m):
		return
	# Carrier with usable base and no mounted model in faction -> diagnostic recorded.
	var u_miss := OPRApiClientScript.OPRUnit.new()
	u_miss.name = "Captain"
	u_miss.size = 1
	u_miss.mount_name = "Combat Bike"
	u_miss.mount_base = [true, 35, 60]
	m._build_unit_model_nodes(u_miss, "cinder", Color.WHITE, "", 1, [Vector3.ZERO])
	assert_int(int(m.get("_mount_fallback_count"))).is_equal(1)

	# Item without usable base (blank mount_base) -> no mount fallback diagnostic.
	var u_vest := OPRApiClientScript.OPRUnit.new()
	u_vest.name = "Captain"
	u_vest.size = 1
	u_vest.mount_name = "Ballistic Vest"
	u_vest.mount_base = []
	m._build_unit_model_nodes(u_vest, "cinder", Color.WHITE, "", 1, [Vector3.ZERO])
	assert_int(int(m.get("_mount_fallback_count"))).is_equal(1)

	# Resolved carrier -> no mount fallback diagnostic.
	var u_hit := OPRApiClientScript.OPRUnit.new()
	u_hit.name = "Captain"
	u_hit.size = 1
	u_hit.mount_name = "Raider Horse"
	u_hit.mount_base = [true, 35, 60]
	m._build_unit_model_nodes(u_hit, "crag", Color.WHITE, "", 1, [Vector3.ZERO])
	assert_int(int(m.get("_mount_fallback_count"))).is_equal(1)
