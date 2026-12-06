extends RefCounted
class_name CoreLoadNotice
## The rules core (the NmlCore GDExtension) is MANDATORY at runtime (maintainer 06.12.2026): every game rule runs in it,
## so a start without it gets one error screen (the start menu's, startup_menu.gd) and opens no table. The pure part:
## the boot line and the words of that screen. The caller passes the fact in, so this file touches neither ClassDB, OS
## nor the scene tree.

const TITLE := "Rules core missing"
const TEXT := "The game cannot start: its rules core (the NmlCore library) did not load, and every game rule runs in it. Download the full game again from the releases page and unzip it into an empty folder."
## The second paragraph, for a source checkout: it has no core until one is built.
const DEV_TEXT := "Running from source? Build the core (core/nml-core-godot, needs a Rust toolchain), then run core/install_gdextension.sh and re-import the project; docs/DEVELOPMENT.md has the commands."
const QUIT := "Quit"
## The log line of a refused start (after the boot line), so a support log shows the screen came up.
const REFUSED_LINE := "core: start refused - the Rules core missing screen is shown, no table opens"
## M-3 (16.11.): the one line a door shows (toast + battle log) when it refuses to seat NACHTMAHR or switch Automatic on.
## Since the start refuses without the core (above) no player reaches these doors without it.
const ENGINE_OFF_LINE := "The rules core did not load, so NACHTMAHR and Automatic rules are not available - Manual play only. Reinstall the game from the releases page."


## The one boot line, printed on every start so a support log shows whether the core loaded.
static func boot_line(core_loaded: bool) -> String:
	if core_loaded:
		return "core: NmlCore loaded"
	return "core: NmlCore NOT loaded - the game cannot start; reinstall the game"


## The error screen's text: the player's paragraph, then the developer's (the menu's card sets it back as a caption).
static func screen_text() -> String:
	return TEXT + "\n\n" + DEV_TEXT
