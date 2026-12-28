class_name Regiment
extends RefCounted
## Metadata companion for a RegimentTray — mirrors the role GameUnit plays for loose
## models. Holds the link between a unit and its movement-tray block, the chosen
## frontage, and the pooled-tough wound counter (AoF:R v3.5.1 p.9 "Remove Casualties":
## models are removed from the back rank). Kept RefCounted (not a Node) so it
## round-trips through save data like GameUnit; the RegimentTray node owns the
## actual transforms.

# === Public state ===

var game_unit                       # GameUnit this regiment represents
var tray: Node3D = null             # the RegimentTray node
var frontage: int = 5               # models per rank

## Pooled-tough wounds taken on the whole regiment (0..pool_max). The regiment is
## treated as a single Tough(pool_max) entity for the wound counter: a 10-model
## Tough(1) unit has pool_max 10, and each wound removes the rearmost model. For
## mixed Tough (e.g. a Tough(2) hero in a Tough(1) squad), the back models die first
## and each absorbs up to its Tough value before the next takes wounds. Persisted
## in unit_properties["regiment_wounds_taken"] and synced via NetworkManager.
var wounds_taken: int = 0

## The models the core picked (a Takedown's model, AoF:R v3.5.1 p.16 "may pick any
## model in the target unit"), by model index -> the wounds on it. They carry their
## own wounds; the rest of `wounds_taken` goes back to front over the others. Synced
## and saved with the counter (`to_dict`, `NetworkManager.sync_regiment_wounds`).
var picked: Dictionary = {}


func _init(p_game_unit = null, p_tray: Node3D = null, p_frontage: int = 5) -> void:
	game_unit = p_game_unit
	tray = p_tray
	frontage = maxi(p_frontage, 1)


## The maximum wound pool = sum of every model's Tough (wounds_max). For a 10-model
## Tough(1) unit this is 10; a Tough(2) hero + 9 Tough(1) squadmates = 11.
static func pool_max(toughs: Array) -> int:
	var total: int = 0
	for t in toughs:
		total += maxi(int(t), 1)
	return total


## Whether a regiment uses the pooled-wound counter (all models Tough(1)). For such
## units the counter removes whole models from the back rank (AoF:R v3.5.1 p.9). A
## regiment with any Tough(X>1) model keeps the classic per-model wound tracking
## (each model absorbs its Tough value before dying) — the pooled counter does not
## apply, and the radial menu offers the per-model wounds dialog instead.
static func is_pooled_tough1(toughs: Array) -> bool:
	if toughs.is_empty():
		return false
	for t in toughs:
		if int(t) != 1:
			return false
	return true


## Given the per-model Tough values (index 0 = front rank, last = back rank) and the
## total `wounds_taken` on the regiment, return whether each model is alive. The back
## rank dies first: walking back-to-front, each model absorbs up to its Tough value
## before the next model takes wounds. AoF:R v3.5.1 p.9 "Remove Casualties".
static func alive_mask_for_wounds(toughs: Array, wounds_taken: int, p_picked := {}) -> Array[bool]:
	var mask: Array[bool] = []
	for i in toughs.size():
		mask.append(wounds_on_model(toughs, wounds_taken, i, p_picked) < maxi(int(toughs[i]), 1))
	return mask


## Wounds currently on a specific model (0 if alive, up to Tough if dead). Used to
## keep ModelInstance.wounds_current in sync with the pooled counter.
static func wounds_on_model(toughs: Array, wounds_taken: int, index: int, p_picked := {}) -> int:
	var n := toughs.size()
	if index < 0 or index >= n:
		return 0
	if p_picked.has(index):   # a picked model carries its own wounds
		return mini(int(p_picked[index]), maxi(int(toughs[index]), 1))
	var taken := maxi(wounds_taken, 0)
	for k in p_picked:
		taken -= int(p_picked[k])
	# Sum the Tough of all unpicked models behind this one (higher index = further back).
	var wounds_behind: int = 0
	for i in range(index + 1, n):
		if not p_picked.has(i):
			wounds_behind += maxi(int(toughs[i]), 1)
	var tough := maxi(int(toughs[index]), 1)
	var on_this: int = maxi(0, taken - wounds_behind)
	return mini(on_this, tough)


## `picked` as it comes back from a save or the wire (JSON keys are strings):
## model index -> wounds, both int.
static func picks_of(raw) -> Dictionary:
	var out := {}
	if raw is Dictionary:
		for k in raw:
			out[int(k)] = int(raw[k])
	return out


## Save data for this regiment block: frontage, tray transform, and the pooled wound
## counter. Member models are implicit (the game unit's models), so they are not
## duplicated here.
func to_dict() -> Dictionary:
	var d := {"frontage": frontage, "wounds_taken": wounds_taken, "picked": picked.duplicate()}
	if is_instance_valid(tray):
		d["tray_pos"] = [tray.global_position.x, tray.global_position.y, tray.global_position.z]
		d["tray_rot_y"] = tray.rotation.y
		d["network_id"] = tray.get_meta("network_id", 0)   # keep MP identity across save/load (bus 036)
		if tray is RegimentTray and AiActRecorder.rules_epoch >= RegimentTray.HERO_FRONT_EPOCH:
			var pose := (tray as RegimentTray).core_pose()
			if not pose.is_empty():
				var front: Vector3 = pose.anchor
				d["anchor"] = [front.x, front.y, front.z]
				d["start_models"] = pose.start_models
	return d
