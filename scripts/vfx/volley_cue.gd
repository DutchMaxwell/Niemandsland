class_name VolleyCue
extends Node3D
## VFX #2: a short tracer per firing model along the RULE sight pair — the eye-to-eye segment the volumetric
## LOS check itself tested (the core sight query's eyes), never a muzzle ray the rules never saw. The tint names only the
## weapon FAMILY (family_for: name words from a data table, then the rules); anything unknown stays neutral chalk. Full
## form: an HDR slug travels the segment and leaves a fading HDR line. Still form (Performance/Low, Reduce Motion):
## a steady sight-line thread (0.5 s fade) with no moving slug. No RNG; off when GraphicsSettings.show_combat_effects is off.

enum Family { NEUTRAL, BALLISTIC, BOW, FLAME, ENERGY, AUTO, ARTILLERY, THROWN, BEAM }   # append only: cues carry the int
const TINTS := [Color(0.93, 0.92, 0.86), Color(1.0, 0.84, 0.52), Color(0.8, 0.66, 0.42), Color(1.0, 0.5, 0.16),
	Color(0.45, 0.9, 1.0), Color(1.0, 0.76, 0.42), Color(0.92, 0.72, 0.5), Color(0.78, 0.72, 0.62), Color(1.0, 0.42, 0.48)]
## Which family a weapon draws is data (assets/vfx/weapon_families.json): name words first, then the rules.
const DATA := "res://assets/vfx/weapon_families.json"
const LINE_R := 0.0008
const SLUG_R := 0.0015
const TRAVEL_S := 0.22
const LINGER_S := 0.6
const STILL_LINGER_S := 0.5
const STAGGER_S := 0.03
const MAX_LIVE := 24
const HDR_TINTS := [Color(0.95, 0.92, 0.82), Color(1.0, 0.64, 0.16), Color(0.85, 0.68, 0.40), Color(1.0, 0.46, 0.10),
	Color(0.24, 0.88, 1.0), Color(1.0, 0.54, 0.12), Color(0.96, 0.66, 0.34), Color(0.80, 0.74, 0.62), Color(1.0, 0.34, 0.42)]

var enabled: bool = true
var force_for_tests: bool = false


func _ready() -> void:
	var gs := get_node_or_null("/root/GraphicsSettings")
	enabled = gs != null and gs.get("show_combat_effects") == true


static var _table := {}


static func table() -> Dictionary:
	if _table.is_empty() and FileAccess.file_exists(DATA):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA))
		_table = parsed if parsed is Dictionary else {}
	return _table


## Still form: no moving slug on Performance (0) / Low (1) or Reduce Motion — steady sight-line threads only.
static func still_form(preset: int, reduce_motion: bool) -> bool:
	return reduce_motion or preset <= 1


## Family glow tint for batched HDR ribbon tracers (richer saturation than the subtle chalk sight lines).
static func hdr_tint(family: int) -> Color:
	var idx := clampi(family, 0, HDR_TINTS.size() - 1)
	return HDR_TINTS[idx]


## The family a weapon NAME names: the first family in the table with a word starting with one of its prefixes or
## ending with one of its suffixes; NEUTRAL when none does.
static func family_of(weapon_name: String) -> Family:
	var words := weapon_name.to_lower().replace("-", " ").split(" ", false)
	for entry: Variant in table().get("families", []):
		if not (entry is Dictionary):
			continue
		var pre: Array = (entry as Dictionary).get("prefixes", [])
		var suf: Array = (entry as Dictionary).get("suffixes", [])
		for w in words:
			if pre.any(func(p: Variant) -> bool: return w.begins_with(str(p))) \
					or suf.any(func(x: Variant) -> bool: return w.ends_with(str(x))):
				return Family.get(str((entry as Dictionary).get("family", "")).to_upper(), Family.NEUTRAL)
	return Family.NEUTRAL


## The family of a shooting profile (ai_shooting's shape: name, attacks, count, blast, indirect): the name first; a
## nameless kind falls to the rules (Indirect or Blast = artillery); a ballistic weapon without Blast and with many
## attacks per copy is a machine gun.
static func family_for(profile: Dictionary) -> Family:
	var f := family_of(str(profile.get("name", "")))
	if f == Family.NEUTRAL and (bool(profile.get("indirect", false)) or int(profile.get("blast", 0)) > 0):
		return Family.ARTILLERY
	var copies := maxi(int(profile.get("count", 1)), 1)
	if f == Family.BALLISTIC and int(profile.get("blast", 0)) <= 0 and int(profile.get("attacks", 0)) >= int(table().get("auto_min_attacks", 4)) * copies:
		return Family.AUTO
	return f


## One tracer per [from_eye, to_eye] pair; returns how many were drawn.
func fire(pairs: Array, family: Family) -> int:
	if not enabled or (DisplayServer.get_name() == "headless" and not force_for_tests):
		return 0
	var gs := get_node_or_null("/root/GraphicsSettings")
	var still: bool = still_form(int(gs.current_preset) if gs != null else 2, UiMotion.reduced())
	var n := 0
	for pair in pairs:
		while get_child_count() > MAX_LIVE - 2:   # room for the line AND its slug
			var oldest := get_child(0)
			remove_child(oldest)
			oldest.queue_free()
		var line := _segment(pair[0], pair[1], LINE_R, TINTS[family], false)
		line.transparency = 0.55 if not still else 0.60
		var tw := line.create_tween()
		if still:
			tw.tween_property(line, "transparency", 1.0, STILL_LINGER_S)
		else:
			tw.tween_interval(n * STAGGER_S + TRAVEL_S)
			tw.tween_property(line, "transparency", 1.0, LINGER_S)
		tw.tween_callback(line.queue_free)
		if not still:
			var dir: Vector3 = (pair[1] - pair[0]).normalized()
			var slug_len := minf(0.05, (pair[1] - pair[0]).length() * 0.3)
			var slug := _segment(pair[0], pair[0] + dir * slug_len, SLUG_R, TINTS[family].lightened(0.3), true)
			slug.transparency = 0.35
			var tm := slug.create_tween()
			tm.tween_interval(n * STAGGER_S)
			tm.tween_property(slug, "global_position", pair[1] - dir * slug_len * 0.5, TRAVEL_S)
			tm.tween_callback(slug.queue_free)
		n += 1
	return n


## One shared unit cylinder and one HDR-emissive material per tint: the length and radius ride the transform's scale;
## the fade rides GeometryInstance3D.transparency, so nothing per-tracer is uploaded.
static var _unit_cylinder: CylinderMesh
static var _materials := {}


func _segment(a: Vector3, b: Vector3, r: float, tint: Color, bright := false) -> MeshInstance3D:
	if _unit_cylinder == null:
		_unit_cylinder = CylinderMesh.new()
		_unit_cylinder.top_radius = 1.0
		_unit_cylinder.bottom_radius = 1.0
		_unit_cylinder.height = 1.0
		_unit_cylinder.radial_segments = 6
		_unit_cylinder.rings = 1
	var key := [tint, bright]
	if not _materials.has(key):
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = tint
		mat.emission_enabled = true
		mat.emission = tint
		mat.emission_energy_multiplier = 1.4 if bright else 0.7
		_materials[key] = mat
	var seg := MeshInstance3D.new()
	seg.mesh = _unit_cylinder
	seg.material_override = _materials[key]
	seg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(seg)
	var dir := (b - a).normalized()
	var seg_basis := Basis(Quaternion(Vector3.UP, dir)) if dir.length() > 0.5 else Basis()
	seg.global_transform = Transform3D(seg_basis.scaled_local(Vector3(r, maxf(a.distance_to(b), 0.001), r)), (a + b) * 0.5)
	return seg
