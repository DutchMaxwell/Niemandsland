extends GdUnitTestSuite


class NetOwner extends Node:
	var network_manager: Node

	func pending() -> OwnerRequests:
		var requests := OwnerRequests.new(func() -> Variant: return network_manager, Callable(), Callable())
		requests.waiters[1] = {"peer": 2, "done": false, "aborted": false}
		return requests


func test_release_after_the_network_owner_is_freed() -> void:
	var owner := NetOwner.new()
	var requests := owner.pending()
	owner.free()
	requests.release()
	assert_bool(requests.waiters[1].aborted).is_true()
