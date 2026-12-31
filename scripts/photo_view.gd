class_name PhotoView
extends Node

const MARK_GROUP := &"photo_mark"

static func mark(instance: Node) -> void:
	if not (instance is VisualInstance3D): return
	instance.add_to_group(MARK_GROUP)

static func mark_tree(root: Node) -> void:
	mark(root)
	for child in root.get_children():
		mark_tree(child)
