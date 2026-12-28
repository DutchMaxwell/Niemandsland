extends RefCounted
## Test facade for showing fixed faces on the tray as a roll of a given kind.


static func show_faces_of_kind(
	main: Node, faces: Array, target: int, owner: String, kind: String, purpose := ""
) -> Array:
	return await main._solo_tray_show(faces, target, owner, kind, purpose)
