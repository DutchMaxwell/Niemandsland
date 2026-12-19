extends GdUnitTestSuite
## W1.1a (0.3.16, rules 3.6): the rule maps declare the core rules this build plays, so a book on
## the same major.minor imports silently and an older book gets the warning. GF, AoF, GFF and AoFS play
## the 3.6.1 core (GF/AoF since rules epoch 110); AoF: Regiments stays on 3.5.1 for this release.
## Every case reads the real maps through `rules_core_version` (their `_meta`) and the real warning
## text, never a second constant.


func before_test() -> void:
	# The reader caches per system; every case starts from the files on disk.
	OPRApiClient._core_versions.clear()


func test_gf_and_aof_maps_declare_rules_361() -> void:
	for system: String in ["gf", "aof"]:
		assert_str(OPRApiClient.rules_core_version(system)).override_failure_message(
			"the %s rule map does not declare 3.6.1" % system).is_equal("3.6.1")


func test_a_360_book_imports_silently_on_gf_and_aof() -> void:
	for system: String in ["gf", "aof"]:
		var warning := OPRApiClient.rules_version_warning("3.6.0", OPRApiClient.rules_core_version(system))
		assert_str(warning).override_failure_message(
			"a 3.6.0 book warns on %s: '%s'" % [system, warning]).is_empty()


func test_gff_and_aofs_maps_declare_rules_361() -> void:
	for system: String in ["gff", "aofs"]:
		assert_str(OPRApiClient.rules_core_version(system)).override_failure_message(
			"the %s rule map does not declare 3.6.1" % system).is_equal("3.6.1")


func test_a_361_book_imports_silently_on_gff_and_aofs() -> void:
	for system: String in ["gff", "aofs"]:
		var warning := OPRApiClient.rules_version_warning(
			"3.6.1", OPRApiClient.rules_core_version(system), system)
		assert_str(warning).override_failure_message(
			"a 3.6.1 book warns on %s: '%s'" % [system, warning]).is_empty()


func test_an_old_353_book_warns_on_gf_and_aof() -> void:
	for system: String in ["gf", "aof"]:
		var warning := OPRApiClient.rules_version_warning("3.5.3", OPRApiClient.rules_core_version(system))
		assert_str(warning).override_failure_message(
			"a 3.5.3 book imports silently on %s" % system).is_not_empty()


## A book OLDER than the rules must not be told the game runs on old rules: it runs on newer ones.
func test_an_older_book_is_told_its_list_is_the_older_side() -> void:
	var warning := OPRApiClient.rules_version_warning("3.5.3", "3.6.0")
	assert_str(warning).contains("3.5.3")
	assert_str(warning).contains("3.6.0")
	assert_str(warning).override_failure_message(
		"an older book is told the game runs on old rules: '%s'" % warning).not_contains("runs on the old rules")
	assert_str(warning).override_failure_message(
		"an older book is not told its list is the older side: '%s'" % warning).contains("older rules")
	assert_str(warning).not_contains("refuse")


## CONTROL (passes with and without the change): a 3.5.3 book against 3.6.0 rules warns.
func test_control_a_353_book_warns_on_360_rules() -> void:
	assert_str(OPRApiClient.rules_version_warning("3.5.3", "3.6.0")).is_not_empty()


## CONTROL: a book NEWER than the rules keeps today's sentence.
func test_control_a_newer_book_keeps_todays_sentence() -> void:
	var warning := OPRApiClient.rules_version_warning("3.7.0", "3.6.0")
	assert_str(warning).contains("3.7.0")
	assert_str(warning).contains("3.6.0")
	assert_str(warning).contains("the game runs on the old rules")
	assert_str(warning).not_contains("refuse")


## CONTROL: versions compare as numbers, so a two-digit minor ("3.10") is the newer side.
func test_control_a_two_digit_minor_counts_as_newer() -> void:
	assert_str(OPRApiClient.rules_version_warning("3.10.0", "3.9.0")).contains(
		"the game runs on the old rules")


## CONTROL: AoF: Regiments keeps the 3.5.1 core in this release, so a 3.6 Army Forge book warns
## with the book/core sentence rather than "the game runs on the old rules".
func test_control_aofr_keeps_351_and_warns_on_a_36_book() -> void:
	var core := OPRApiClient.rules_core_version("aofr")
	assert_str(core).override_failure_message("aofr does not stay on 3.5.1").is_equal("3.5.1")
	var warning := OPRApiClient.rules_version_warning("3.6.1", core, "aofr")
	assert_str(warning).override_failure_message("a 3.6.1 book imports silently on aofr").is_not_empty()
	assert_str(warning).contains("Army Forge serves 3.6.1 books")
	assert_str(warning).contains("this build plays the 3.5.1 core rules")


## GFF and AoFS now play the 3.6.1 core, so an older 3.5 book is the older side there too.
func test_an_old_book_on_gff_and_aofs_is_the_older_side() -> void:
	for system: String in ["gff", "aofs"]:
		var warning := OPRApiClient.rules_version_warning(
			"3.5.3", OPRApiClient.rules_core_version(system), system)
		assert_str(warning).override_failure_message(
			"a 3.5.3 book is silent on %s" % system).is_not_empty()
		assert_str(warning).override_failure_message(
			"%s calls an older book the old game: '%s'" % [system, warning]).not_contains(
				"the game runs on the old rules")
		assert_str(warning).contains("older rules")
