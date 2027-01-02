class_name UndoManager
extends Node
## Central undo/redo history for table actions (delete, move, rotate).
##
## The undo/redo *stacks are local* to this client. Each action re-applies its
## effect to the shared game state and re-broadcasts the result to peers through
## NetworkManager, so multiplayer stays consistent ("delete syncs, undo local").
##
## Recorded actions only ever HIDE models/objects (casualty semantics) — they
## never free nodes — which is what keeps every action reversible.

# === Constants ===

## Maximum number of actions kept in the undo history (oldest are dropped).
const MAX_HISTORY: int = 100

# === Signals ===

## Emitted after any change to the history (push / undo / redo / clear), so UI
## can enable or disable its undo/redo affordances.
signal history_changed(can_undo: bool, can_redo: bool)

## An undo was actually performed (history_changed cannot distinguish push from
## undo). Seam for listeners that react to the ACT of undoing — e.g. the tutorial's
## "press Ctrl+Z" step — carrying the undone action's description.
signal action_undone(description: String)

# === Private variables ===

var _undo_stack: Array[UndoableAction] = []
var _redo_stack: Array[UndoableAction] = []

# === Public API ===

## Records an action that has *already been performed*. Starts a new branch, so
## the redo stack is discarded.
func push(action: UndoableAction) -> void:
	if action == null:
		return
	_undo_stack.append(action)
	if _undo_stack.size() > MAX_HISTORY:
		_undo_stack.pop_front().discard()   # off the end: it can never be undone again
	for dropped in _redo_stack:
		dropped.discard()   # a new branch: an undone action can never be redone
	_redo_stack.clear()
	_emit_changed()


func can_undo() -> bool:
	return not _undo_stack.is_empty()


func can_redo() -> bool:
	return not _redo_stack.is_empty()


## Whether the given player has any of their OWN actions to undo/redo. In
## multiplayer each player only undoes what they did themselves.
func can_undo_for(peer_id: int) -> bool:
	for action in _undo_stack:
		if action.peer_id == peer_id:
			return true
	return false


## The block whose wounds this player's next Ctrl+Z (`again`: Ctrl+Y) changes; null when it is something else.
func next_wounds_for(peer_id: int, again := false) -> GameUnit:
	var own := (_redo_stack if again else _undo_stack).filter(func(a: UndoableAction) -> bool: return a.peer_id == peer_id)
	var next := own.back() as RegimentWoundAction if not own.is_empty() else null
	return next._regiment.game_unit if next != null and next._regiment != null else null


func can_redo_for(peer_id: int) -> bool:
	for action in _redo_stack:
		if action.peer_id == peer_id:
			return true
	return false


## Reverts the most recent action. Returns its description, or "" if the undo
## stack is empty.
func undo() -> String:
	if _undo_stack.is_empty():
		return ""
	var action: UndoableAction = _undo_stack.pop_back()
	action.undo()
	if action.redoable:
		_redo_stack.append(action)
	_emit_changed()
	action_undone.emit(action.description)
	return action.description


## Reverts the most recent action OWNED BY peer_id, skipping other players'
## actions (they stay on the stack). Returns its description, or "" if the player
## has nothing of their own to undo.
func undo_for(peer_id: int) -> String:
	var last := ""
	var drop := -1
	for i in range(_undo_stack.size() - 1, -1, -1):
		if _undo_stack[i].peer_id == peer_id:
			var action: UndoableAction = _undo_stack[i]
			if action is MoveTakebackAction:
				var d: int = (action as MoveTakebackAction)._drop_id
				if drop >= 0 and d != drop:
					break
				drop = d
			elif last != "":
				break
			_undo_stack.remove_at(i)
			action.undo()
			if action.redoable:
				_redo_stack.append(action)
			_emit_changed()
			action_undone.emit(action.description)
			last = action.description
			if drop < 0 or not action is MoveTakebackAction: break
	return last


## Re-applies the most recently undone action. Returns its description, or "".
func redo() -> String:
	if _redo_stack.is_empty():
		return ""
	return _replay(_redo_stack.pop_back())


func _replay(action: UndoableAction) -> String:
	if action is RotateAction and action.gone():
		_emit_changed()
		return ""
	action.redo()
	_undo_stack.append(action)
	_emit_changed()
	return action.description


## Re-applies the most recently undone action OWNED BY peer_id. Returns its
## description, or "".
func redo_for(peer_id: int) -> String:
	for i in range(_redo_stack.size() - 1, -1, -1):
		if _redo_stack[i].peer_id == peer_id:
			var action: UndoableAction = _redo_stack[i]
			_redo_stack.remove_at(i)
			return _replay(action)
	return ""


## Takes back each drag of `units` and each turn of theirs or of the figures `asked` made after `since`, the last one first, as Ctrl+Z does.
## The rest of the history stays.
func undo_since(units: Array, asked: Dictionary, since: int) -> void:
	for i in range(_undo_stack.size() - 1, -1, -1):
		var action := _undo_stack[i]
		var turn := action as RotateAction
		if units.any(func(u: GameUnit) -> bool: return action is MoveTakebackAction and action.unit_key == u.unit_id or turn != null and u in turn.blocks) \
				or turn != null and turn.made_at >= since and turn._objects.any(func(o: Variant) -> bool: return asked.has(o)):
			_undo_stack.remove_at(i)
			action.undo()
			action_undone.emit(action.description)
	expire_move_takebacks(units[0].unit_id, -1, asked, since)   # a turn that was taken back before is not made again
	_emit_changed()


## #162 — the take-back window closes: dice hit the tray, the next activation /
## round began, or the game took the drag as an answer (`main.answer_stands`).
## Remove moves and block turns (optionally only one unit's) from both stacks.
## plain Move/Rotate/Delete actions (terrain, sandbox bookkeeping) stay. Of loose figures only the turns of those `asked` (its keys) go,
## made after `since` (ticks, microseconds): they belonged to the question that is over.
func expire_move_takebacks(unit_key: String = "", keep_drop_id := -1, asked := {}, since := 0) -> void:
	var changed := false
	for stack: Array[UndoableAction] in [_undo_stack, _redo_stack]:
		for i in range(stack.size() - 1, -1, -1):
			var a := stack[i]
			var turn := a as RotateAction
			var move := a as MoveTakebackAction
			# The open last move of an activation keeps its own, whatever is rolled or moved beside it: to stay takes each back.
			if unit_key.is_empty() and (move != null and CoreActivation.last_move_open(move._moved_unit) or turn != null and turn.blocks.any(CoreActivation.last_move_open)):
				continue
			if turn != null and keep_drop_id >= 0 and turn.drop_id == keep_drop_id:
				continue
			var of_the_question := turn != null and turn.made_at >= since and turn._objects.any(func(o: Variant) -> bool: return asked.has(o))
			if of_the_question or (move != null and (unit_key.is_empty() or move.unit_key == unit_key)) or (turn != null and turn.blocks.any(
					func(u: GameUnit) -> bool: return unit_key.is_empty() or (u != null and u.unit_id == unit_key))):
				stack.remove_at(i)
				changed = true
	if changed:
		_emit_changed()


func drop_gone_actions() -> void:
	var changed := false
	for stack: Array[UndoableAction] in [_undo_stack, _redo_stack]:
		for i in range(stack.size() - 1, -1, -1):
			if stack[i].gone():
				stack.remove_at(i)
				changed = true
	if changed:
		_emit_changed()

## Clears the entire history. Call when the table is replaced (new game / load),
## since recorded node references would otherwise be stale.
func clear() -> void:
	_undo_stack.clear()
	_redo_stack.clear()
	_emit_changed()


# === Private helpers ===

func _emit_changed() -> void:
	history_changed.emit(can_undo(), can_redo())


# ============================================================================
# Action types
# ============================================================================

## Base class for a reversible action. Subclasses capture the before/after state
## of an action the user already performed.
class UndoableAction:
	var description: String = ""
	## Peer id of the player who performed this action (0 = local / single-player).
	## Undo/redo only act on the local player's own actions in multiplayer.
	var peer_id: int = 0
	## When false the action never enters the redo stack (a MOVEMENT take-back is
	## final: redoing it would re-place models without re-painting their proof).
	var redoable: bool = true

	func undo() -> void:
		pass

	func redo() -> void:
		pass

	## Called once when the action is dropped for good (off the end of the history, or with the redo branch when a
	## new action starts a branch). Most actions keep everything (dead models stay revivable); a table theme frees
	## the pieces it hides (lead D15 b).
	func discard() -> void:
		pass

	func gone() -> bool:
		return false

	func _is_gone(node: Variant) -> bool:
		return not is_instance_valid(node) or (node is Node and (node as Node).is_queued_for_deletion())

	## A parked figure (`ObjectManager.is_parked`) stays where it lies. Its marks are read here: that script names an autoload, which a
	## headless tool script does not have, and the scripts of every such tool reach this one.
	func _keeps_its_pose(node: Variant) -> bool:
		return _is_gone(node) or node.get_meta("deleted", false) or node.get_meta("embarked", false)


## Moves a set of objects between recorded start and end positions.
class MoveAction extends UndoableAction:
	var _objects: Array[Node3D] = []
	var _from: Array[Vector3] = []
	var _to: Array[Vector3] = []
	var _net: Node = null

	func _init(objects: Array[Node3D], from_positions: Array[Vector3], to_positions: Array[Vector3], network_manager: Node, owner_peer_id: int = 0) -> void:
		_objects = objects
		_from = from_positions
		_to = to_positions
		_net = network_manager
		peer_id = owner_peer_id
		description = "Move %d object(s)" % objects.size()

	func undo() -> void:
		_apply(_from)

	func redo() -> void:
		_apply(_to)
	func gone() -> bool: return _objects.all(_is_gone)

	func _apply(positions: Array[Vector3]) -> void:
		for i in _objects.size():
			var obj: Node3D = _objects[i]
			if _is_gone(obj):
				continue
			obj.global_position = positions[i]
			if obj is RigidBody3D:
				var body := obj as RigidBody3D
				body.linear_velocity = Vector3.ZERO
				body.angular_velocity = Vector3.ZERO
			if _net != null and _net.is_multiplayer_active() and obj.has_meta("network_id"):
				_net.broadcast_move(obj.get_meta("network_id"), obj.global_position)


## #162 — a MOVEMENT TAKE-BACK: restores each moved model's pre-drop position AND facing,
## erases the drop's chalk ribbon + inch stamp + ledger proof (locally, and on every peer
## via the MP take-back message) and writes the battle-log line (rules-must-log: a silent
## take-back would read as a glitch). NOT redoable — a redone take-back would re-place
## the models without their proof, so it never enters the redo stack.
class MoveTakebackAction extends UndoableAction:
	const MOVE_MARKS := ["moved_round", "act_moved_round", "speed_debuff"]
	var unit_key: String = ""
	var _models: Array[Node3D] = []
	var _from_pos: Array[Vector3] = []
	var _from_rot: Array[float] = []
	var _owner_slot: int = 0
	var _unit_name: String = ""
	var _drop_id: int = -1
	var _trails: Node = null
	var _net: Node = null
	var _log: Node = null
	var _moved_unit: GameUnit = null
	var _previous_marks: Dictionary[GameUnit, Dictionary] = {}
	var _deployment_unit: GameUnit
	var _vanguard_from: Variant

	func _init(models: Array[Node3D], from_pos: Array[Vector3], from_rot: Array[float],
			owner_slot: int, p_unit_key: String, unit_name: String, drop_id: int,
			move_trails: Node, network_manager: Node, battle_log: Node,
			owner_peer_id: int = 0, moved_unit: GameUnit = null) -> void:
		_models = models
		_from_pos = from_pos
		_from_rot = from_rot
		_owner_slot = owner_slot
		unit_key = p_unit_key
		_unit_name = unit_name
		_drop_id = drop_id
		_trails = move_trails
		_net = network_manager
		_log = battle_log
		_moved_unit = moved_unit
		if moved_unit != null:
			_deployment_unit = CoreActivation.acting(moved_unit)
			_vanguard_from = _deployment_unit.unit_properties.get(VanguardPlacement.FROM)
			_remember_marks(moved_unit)
			for model in models:
				if model is RegimentTray:
					for hero: GameUnit in model.carried_heroes():
						_remember_marks(hero)
		peer_id = owner_peer_id
		redoable = false
		description = "Take back move (%s)" % unit_name
	func gone() -> bool: return _models.all(_is_gone)

	func _remember_marks(unit: GameUnit) -> void:
		var previous := {}
		for key in MOVE_MARKS:
			if unit.unit_properties.has(key):
				previous[key] = unit.unit_properties[key]
		_previous_marks[unit] = previous

	func undo() -> void:
		for unit in _previous_marks:
			var previous := _previous_marks[unit]
			for key in MOVE_MARKS:
				if key == "speed_debuff" and not previous.has(key) and not unit.unit_properties.has(key):
					continue
				if previous.has(key):
					unit.unit_properties[key] = previous[key]
				else:
					unit.unit_properties.erase(key)
				# A null value erases the mark on the other table.
				if _net != null and _net.has_method("broadcast_unit_property"):
					_net.broadcast_unit_property(unit, key, previous.get(key))
		for i in _models.size():
			var obj: Node3D = _models[i]
			if _keeps_its_pose(obj):
				continue
			obj.global_position = _from_pos[i]
			obj.rotation.y = _from_rot[i]
			if obj is RigidBody3D:
				var body := obj as RigidBody3D
				body.linear_velocity = Vector3.ZERO
				body.angular_velocity = Vector3.ZERO
			if _net != null and _net.is_multiplayer_active() and obj.has_meta("network_id"):
				_net.broadcast_move(obj.get_meta("network_id"), obj.global_position)
				_net.broadcast_rotation(obj.get_meta("network_id"), obj.rotation.y)
		if _deployment_unit != null and _deployment_unit.unit_properties.get(VanguardPlacement.FROM) != _vanguard_from:
			if _vanguard_from == null:
				_deployment_unit.unit_properties.erase(VanguardPlacement.FROM)
			else:
				_deployment_unit.unit_properties[VanguardPlacement.FROM] = _vanguard_from
			if _net != null and _net.has_method("broadcast_unit_property"):
				# The host measures from the positions sent by every action in this drop, including a joined Hero's.
				_net.call_deferred("broadcast_unit_property", _deployment_unit, VanguardPlacement.FROM, _vanguard_from)
		if _trails != null:
			_trails.undo_drop(_owner_slot, unit_key, _drop_id)
		if _moved_unit != null:
			CoreActivation.forget_drop(_moved_unit, _drop_id)
		if _net != null and _net.is_multiplayer_active():
			_net.broadcast_move_trails_undo(_owner_slot, unit_key, _drop_id)
		if _log != null:
			# NML-946: the positions travel (above), the REASON did not — the opponent watched a unit
			# jump back to where it started with nothing in the log to explain it. One of the two
			# rules lines that reach a plain human-vs-human room.
			var line := "%s takes back its move" % _unit_name
			_log.log_event(BattleLog.Category.MOVEMENT, line, false)
			if _net != null and _net.has_method("broadcast_log_event"):
				_net.broadcast_log_event(BattleLog.Category.MOVEMENT, line, false, "")


## Rotates a set of objects between recorded start and end Y rotations (radians).
class RotateAction extends UndoableAction:
	var blocks: Array[GameUnit] = []   # the regiments turned, and the drop their turn recorded in an open activation
	var _turns := {}
	var made_at := Time.get_ticks_usec()
	var drop_id: int = -1
	var _objects: Array[Node3D] = []
	var _from: Array[float] = []
	var _to: Array[float] = []
	var _net: Node = null

	func _init(objects: Array[Node3D], from_rot_y: Array[float], to_rot_y: Array[float], network_manager: Node, owner_peer_id: int = 0) -> void:
		_objects = objects
		_from = from_rot_y
		_to = to_rot_y
		_net = network_manager
		peer_id = owner_peer_id
		description = "Rotate %d object(s)" % objects.size()

	func undo() -> void:
		_turns.clear()
		_apply(_from)
		for unit in blocks:
			CoreActivation.forget_drop(unit, drop_id, _turns)
			if unit != null and CoreActivation.session_open(unit.unit_id) and not _turns.has(unit):
				redoable = false

	func redo() -> void:
		_apply(_to)
		for unit in _turns:
			CoreActivation.redo_turn(unit, _turns[unit])
		_turns.clear()

	func gone() -> bool:
		return _objects.all(_is_gone) or _turns.keys().any(
			func(u: GameUnit) -> bool: return not CoreActivation.can_redo_turn(u, _turns[u]))

	func _apply(rotations: Array[float]) -> void:
		for i in _objects.size():
			var obj: Node3D = _objects[i]
			if _keeps_its_pose(obj):
				continue
			obj.rotation.y = rotations[i]
			if _net != null and _net.is_multiplayer_active() and obj.has_meta("network_id"):
				_net.broadcast_rotation(obj.get_meta("network_id"), obj.rotation.y)


## Reforms a regiment movement-tray block between two frontages (models-per-rank).
## AoF:R v3.5.1 p.6 "Unit Formations" — a player may reform to any width 1..N.
## Captures the tray + its GameUnit + the before/after frontage; undo/redo re-rank
## the block at the recorded width (tray transform preserved) and re-broadcast.
class FrontageAction extends UndoableAction:
	var _tray: RegimentTray = null
	var _game_unit: GameUnit = null
	var _from: int = 5
	var _to: int = 5
	var _net: Node = null

	func _init(tray: RegimentTray, game_unit: GameUnit, from_frontage: int, to_frontage: int, network_manager: Node, owner_peer_id: int = 0) -> void:
		_tray = tray
		_game_unit = game_unit
		_from = from_frontage
		_to = to_frontage
		_net = network_manager
		peer_id = owner_peer_id
		description = "Regiment frontage %d -> %d" % [from_frontage, to_frontage]
	func gone() -> bool: return _is_gone(_tray)

	func undo() -> void:
		_apply(_from)

	func redo() -> void:
		_apply(_to)

	func _apply(frontage: int) -> void:
		if _is_gone(_tray) or _game_unit == null:
			return
		var members := RegimentTray.collect_members(_game_unit)
		if members.nodes.is_empty():
			return
		_tray.reform(members.nodes, members.footprints, frontage)
		# Keep the Regiment companion + unit_properties in sync (save/load reads these).
		if _tray.has_meta("regiment"):
			var regiment := _tray.get_meta("regiment") as Regiment
			if regiment:
				regiment.frontage = frontage
		_game_unit.unit_properties["frontage"] = frontage
		if _net != null and _net.is_multiplayer_active():
			_net.broadcast_regiment_frontage(_game_unit.unit_id, frontage)


## Adjusts a regiment's pooled-wound counter between two values (AoF:R v3.5.1 p.9).
## Captures the Regiment companion + before/after wounds_taken; undo/redo re-apply
## the counter via the OPRArmyManager (which re-ranks the block, updates the counter
## label, and re-broadcasts). The Regiment is RefCounted so it stays alive across the
## stack; the army_manager is a long-lived Node held by direct reference.
class RegimentWoundAction extends UndoableAction:
	var _regiment: Regiment = null
	var _from: int = 0
	var _to: int = 0
	var _army_manager: Node = null
	var _net: Node = null

	func _init(regiment: Regiment, from_taken: int, to_taken: int, army_manager: Node, network_manager: Node, owner_peer_id: int = 0) -> void:
		_regiment = regiment
		_from = from_taken
		_to = to_taken
		_army_manager = army_manager
		_net = network_manager
		peer_id = owner_peer_id
		description = "Regiment wounds %d -> %d" % [from_taken, to_taken]
	func gone() -> bool: return _regiment == null or _is_gone(_regiment.tray)

	func undo() -> void:
		_apply(_from)

	func redo() -> void:
		_apply(_to)

	func _apply(wounds_taken: int) -> void:
		if _regiment == null or _is_gone(_regiment.tray):
			return
		if _army_manager and _army_manager.has_method("apply_regiment_wounds"):
			_army_manager.apply_regiment_wounds(_regiment, wounds_taken)


## Removes (hides) selected models/objects and restores them on undo.
##
## Unit models use casualty semantics (is_alive=false, wounds=0, node hidden) and
## are synced via NetworkManager.broadcast_model_wounds(). Plain nodes (custom
## minis / terrain) are only hidden locally — matching the existing terrain and
## generic delete, which are not networked.
class DeleteAction extends UndoableAction:
	var _models: Array[ModelInstance] = []
	var _prev_wounds: Array[int] = []
	var _prev_alive: Array[bool] = []
	var _nodes: Array[Node3D] = []
	var _net: Node = null

	func _init(models: Array[ModelInstance], prev_wounds: Array[int], prev_alive: Array[bool], nodes: Array[Node3D], network_manager: Node, owner_peer_id: int = 0) -> void:
		_models = models
		_prev_wounds = prev_wounds
		_prev_alive = prev_alive
		_nodes = nodes
		_net = network_manager
		peer_id = owner_peer_id
		description = "Delete %d object(s)" % (models.size() + nodes.size())
	func gone() -> bool:
		for node in _nodes:
			if not _is_gone(node):
				return false
		for model in _models:
			if model != null and not _is_gone(model.node):
				return false
		return true

	## Applies (or re-applies) the deletion.
	func redo() -> void:
		for model in _models:
			if model == null or (model.node != null and _is_gone(model.node)):
				continue
			model.is_alive = false
			model.wounds_current = 0
			if is_instance_valid(model.node):
				_set_node_hidden(model.node, true)
			if _net != null:
				_net.broadcast_model_wounds(model)
		for node in _nodes:
			if _is_gone(node):
				continue
			_set_node_hidden(node, true)
			_broadcast_node_visibility(node, false)

	## Restores the pre-deletion state.
	func undo() -> void:
		for i in _models.size():
			var model: ModelInstance = _models[i]
			if model == null or (model.node != null and _is_gone(model.node)):
				continue
			model.is_alive = _prev_alive[i]
			model.wounds_current = _prev_wounds[i]
			var revived: bool = model.is_alive and model.wounds_current > 0
			if is_instance_valid(model.node):
				_set_node_hidden(model.node, not revived)
				_remove_stain(model.node)
			if _net != null:
				_net.broadcast_model_wounds(model)
		for node in _nodes:
			if _is_gone(node):
				continue
			_set_node_hidden(node, false)
			_broadcast_node_visibility(node, true)

	## Mirrors a plain node's delete/undo (hide/show) to remote peers by
	## network_id — the wounds path only covers OPR unit models.
	func _broadcast_node_visibility(node: Node3D, is_visible: bool) -> void:
		if _net == null or node == null or not is_instance_valid(node):
			return
		if not _net.is_multiplayer_active() or not node.has_meta("network_id"):
			return
		_net.broadcast_object_visibility(int(node.get_meta("network_id")), is_visible)

	func _set_node_hidden(node: Node3D, hidden: bool) -> void:
		DeletedState.apply(node, hidden)

	## Remove the blood/oil residue a removed model left behind when its deletion is UNDONE.
	## battlefield_stains.gd records the stain nodes in the model node's "stain_nodes" meta and sets a
	## "stained" guard; freeing the nodes + clearing both metas makes the model clean again, so a later
	## delete (e.g. after the player moved it) stains the model's CURRENT position instead of re-showing
	## the old stain at its previous spot (#72). Decoupled from BattlefieldStains (frees nodes + metas).
	func _remove_stain(node: Node3D) -> void:
		if node == null or not is_instance_valid(node):
			return
		if node.has_meta("stain_nodes"):
			for stain in node.get_meta("stain_nodes"):
				if stain is Node3D and is_instance_valid(stain):
					stain.queue_free()
			node.remove_meta("stain_nodes")
		node.remove_meta("stained")
