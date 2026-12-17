extends GdUnitTestSuite
## E13: the frozen `AiEv.charge_score` / `AiEv.classify` script vectors answer through the core doors and forwarders.
const FIXTURE := "res://test/fixtures/ai_charge_ev_vectors.json"
var _epoch0: int

func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch

func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0

func test_the_charge_score_and_classify_doors_answer_the_frozen_script_vectors() -> void:
	var core := AiEv.core
	assert_bool(core.has_method("ai_charge_score")).override_failure_message("NmlCore.ai_charge_score is missing").is_true()
	assert_bool(core.has_method("ai_classify")).override_failure_message("NmlCore.ai_classify is missing").is_true()
	var data := JSON.parse_string(FileAccess.get_file_as_string(FIXTURE)) as Dictionary
	assert_bool(data.has("charge_score") and data.has("classify")).override_failure_message("fixture lacks its two arrays").is_true()
	for row in data["charge_score"]:
		var r := row as Dictionary
		var epoch := int(r["epoch"])
		AiActRecorder.rules_epoch = epoch
		var want := float(r["score"])
		var direct: float = core.ai_charge_score(r["our_profiles"], r["us"], r["their_profiles"], r["them"], float(r["gap"]), epoch)
		assert_float(direct).override_failure_message("door charge_score %s: %s" % [r["label"], direct]).is_equal_approx(want, 1e-9)
		var through: float = AiEv.charge_score(r["our_profiles"], r["us"], r["their_profiles"], r["them"], float(r["gap"]))
		assert_float(through).override_failure_message("AiEv.charge_score %s: %s" % [r["label"], through]).is_equal_approx(want, 1e-9)
	for row in data["classify"]:
		var r := row as Dictionary
		var epoch := int(r["epoch"])
		AiActRecorder.rules_epoch = epoch
		var want := int(r["kind"])
		var direct: int = core.ai_classify(r["weapons"], r["ctx"], epoch)
		assert_int(direct).override_failure_message("door classify %s: %s" % [r["label"], direct]).is_equal(want)
		var through: int = AiEv.classify(r["weapons"], r["ctx"])
		assert_int(through).override_failure_message("AiEv.classify %s: %s" % [r["label"], through]).is_equal(want)
