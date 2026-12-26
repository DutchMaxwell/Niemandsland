extends RefCounted
## Test facade for the #172 wound-allocation prompt (the private-access gate counts `_main._...` outside
## test/support/ only): the text of the card the prompt shows.


static func prompt_text(main: Node) -> String:
	return main._solo_deploy_ui_label.text if main._solo_deploy_ui_label != null else ""
