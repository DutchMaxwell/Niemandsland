extends GdUnitTestSuite
## #315 — the roll-off side pick is RELATIVE to what the table is drawing. The
## flip state persists across games in a session; the old absolute mapping
## (swap == ai_neg_z) sent the player into the exact zone he clicked away from
## whenever the previous game left the colours flipped. Truth table, all four
## combinations: the AI always ends on the opposite edge of the human's CHOICE,
## and the drawn-colour flip always agrees (these cases use a P1 human).


func test_first_game_default_keep_and_swap() -> void:
	# Human drawn on -Z (fresh overlay): keep -> AI on +Z, colours unflipped.
	var keep: Dictionary = SoloController.deploy_side_resolve(true, false)
	assert_bool(bool(keep["ai_neg_z"])).is_false()
	assert_bool(bool(keep["flipped"])).is_false()
	# Swap -> human crosses to +Z, AI takes -Z, colours flip.
	var swap: Dictionary = SoloController.deploy_side_resolve(true, true)
	assert_bool(bool(swap["ai_neg_z"])).is_true()
	assert_bool(bool(swap["flipped"])).is_true()


func test_persisted_flip_second_game_keep_and_swap() -> void:
	# Previous game left the colours flipped: human is DRAWN on +Z now.
	# Keep must leave him there -> AI on -Z (the old absolute code sent the AI
	# into the drawn human band here).
	var keep: Dictionary = SoloController.deploy_side_resolve(false, false)
	assert_bool(bool(keep["ai_neg_z"])).is_true()
	assert_bool(bool(keep["flipped"])).is_true()
	# Swap must bring him back to -Z -> AI on +Z, colours unflip.
	var swap: Dictionary = SoloController.deploy_side_resolve(false, true)
	assert_bool(bool(swap["ai_neg_z"])).is_false()
	assert_bool(bool(swap["flipped"])).is_false()


func test_short_edge_pair_resolves_the_same_way() -> void:
	var keep: Dictionary = SoloController.deploy_edge_resolve("x", true, false)
	assert_array([keep["human_edge"], keep["ai_edge"], keep["flipped"]]).is_equal(
		["neg_x", "pos_x", false]
	)
	var swap: Dictionary = SoloController.deploy_edge_resolve("x", true, true)
	assert_array([swap["human_edge"], swap["ai_edge"], swap["flipped"]]).is_equal(
		["pos_x", "neg_x", true]
	)
	assert_str(SoloController.opposite_edge("neg_x")).is_equal("pos_x")
	assert_str(SoloController.edge_axis("pos_z")).is_equal("z")


func test_deploy_edges_answers_the_legal_edges_from_the_core() -> void:
	var ep := AiActRecorder.PENDING_EPOCH_AOFS_DEPLOY_ANY_EDGE
	var aofs := SoloController.deploy_edges("aofs", ep)
	assert_int(aofs.size()).is_equal(4)
	assert_array([aofs[0]["edge"], aofs[0]["opposite"]]).is_equal(["neg_z", "pos_z"])
	assert_array([aofs[2]["edge"], aofs[2]["opposite"]]).is_equal(["neg_x", "pos_x"])
	assert_array([aofs[3]["edge"], aofs[3]["opposite"]]).is_equal(["pos_x", "neg_x"])
	assert_int(SoloController.deploy_edges("aofs", ep - 1).size()).is_equal(2)
	assert_int(SoloController.deploy_edges("gf", ep).size()).is_equal(2)
