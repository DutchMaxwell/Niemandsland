# Startup update check

When the desktop game starts, Niemandsland checks whether a newer release has been
published and, if so, offers the player a download — without ever blocking the menu.
This is the launcher-style "an update is available" prompt you know from Steam and
similar clients.

> **Status:** live — releases are published on GitHub and the checker compares against them.
> With no GitHub Releases the check resolves to "up to date" and the menu shows
> nothing. Publishing a release (see [Activating it](#activating-it)) turns it on with
> no code change.

## How it works

| Piece | File | Role |
|---|---|---|
| `UpdateChecker` (autoload) | `scripts/update_checker.gd` | Fetches releases, compares versions, emits `update_available`. Holds the pure, unit-tested SemVer logic. |
| `UpdatePrompt` (dialog) | `scripts/update_prompt.gd` | Non-blocking "Update & Restart / Later / Skip this version" popup. |
| `SelfUpdater` | `scripts/self_updater.gd` | Downloads the release `.zip`, lays it beside the running install, exchanges the files and starts the new version (see [The old game stays until the new one runs](#the-old-game-stays-until-the-new-one-runs)). |
| `CoreSelfHeal` | `scripts/core_self_heal.gd` | Windows export only, at boot: restores a missing `nml_core_godot.dll` once after an in-game update from `0.3.12.0`. |
| Startup wiring | `scripts/startup_menu.gd` | Starts the check and shows the prompt on a hit. |

Flow on launch:

1. `startup_menu.gd` → `_maybe_check_for_updates()` runs **only** for the live main
   scene (so gdUnit's `scene_runner` tests never hit the network).
2. `UpdateChecker.check_for_updates()` GETs the project's GitHub Releases list.
3. The newest non-draft release tag is compared against the running
   `application/config/version` (the same string the multiplayer version handshake
   uses — see `network_manager.gd`).
4. If it is strictly newer and not skipped, `update_available` fires and the menu pops
   the `UpdatePrompt` over itself.
5. **Update & Restart** downloads this platform's release `.zip`, installs it over the running
   install and relaunches. With no matching `.zip` asset it opens the release page instead. When the
   self-update fails, a notice says why, whether the installed version still works and where the newest
   one lies, and the `.zip` opens in the browser (`OS.shell_open`). **Later** dismisses it;
   **Skip this version** persists so that exact version is never offered again.

Everything is best-effort and the menu simply carries on. A check that fails (no answer, or
an HTTP status other than 200 and 404) logs `update check failed: result …, HTTP …` and is
tried once more ten seconds later, which logs `update check: second try`. There is no third
try, and leaving the startup menu drops the pending one. A 404 (no releases yet) or a response
that is not a release list ends the check quietly.

## The old game stays until the new one runs

No installed file is overwritten. `InstallSwap` lays the new files into a folder of its own beside the game
(`niemandsland-update-<number>`), compares every file with the package and only then changes names; the old files wait
in the same folder under `old`. The running game starts the new one and waits up to two minutes for its answer that it
has reached its menu. Then the old game ends. Without an answer the old files get their names back,
unless another version was put over the game in the meantime: then no file moves. No file moves either when the system refuses
to note that the old game gives up: the new one may still answer then, and both are open until
the notice is closed, which ends the old one. A new version the player starts by hand in the meantime answers as well.

The game that updates removes nothing. A later start compares every installed file with the sums noted for the new and the
old version: one whole version that runs, and the folder goes; a mix, and the old files go back and the game starts once more; anything
else, and everything stays, with one line in the log that starts with `[Update]`. Until then the old version takes its
space, about 300 MB. A folder that stayed goes after the next update that came out whole; it may also be deleted by hand.

What an update has begun stands in `user://update_<hash of the place>_<number>.<state>` (`UpdateRecord`), so a second copy
of the game and every later start know it. Only what is named there is ever removed, and only from a folder with our mark and
this number in it. One copy at a time installs or removes: it holds port 28461 on `127.0.0.1` while it does. A start without
an open update opens no port.

**Putting the files back by hand.** If the power goes in the instant between two names, the program, its data file or
the app of a Mac can be missing under its name, and seconds later a new file can be damaged; then the game may not
start. The files are in `niemandsland-update-<number>/old` beside the game: move everything in that folder back to
where the game was, over what lies there, and start the game.

**Known limits.** The notice of a failed update says that the installed version works after looking at the program and at the
updates on record, not at a data file that was deleted by hand while the game ran. When another program holds the port, the
notice promises nothing, and closing it ends the game in its menu, although the files may be whole. Three copies of the game that were
all started before an update and are held up at just the right instants can remove the old files of an update whose new
version does not start. A release whose tag is newer than the version number in it can be offered again after the update.

## Windows updates and the rules core

The Windows exports carry the Rust rules core (`nml_core_godot.dll`) next to `Niemandsland.exe`,
and since `0.3.15.0` the game data as `Niemandsland.pck` beside them. The program and the core file cannot
be overwritten or removed while the game runs, but they can get another name. Should a system refuse that, every
file gets its name back, and the notice sends the player to the download. Up to `0.3.17.0` a helper script
exchanged the files after the game had ended.

The `0.3.12.0` helper replaced only the `.exe`, so an in-game update from `0.3.12.0` leaves the new
build without its core file and NACHTMAHR and Automatic rules would be switched off (Manual play only). On its first start a
Windows export without `NmlCore` therefore looks in the release the old updater left in
`user://_update/extracted`. Only if that staged `Niemandsland.exe` is byte-identical (sha256) to the
running one does it copy `nml_core_godot.dll` next to the game and restart once
(`CoreSelfHeal`, started from `UpdateChecker._ready`). A marker in `user://core_selfheal.txt` is
written before the restart, so a start that is still without the core gives up: the game stays on Manual play and
never restarts again. A failed copy, or no matching staged release, also restarts nothing. Every outcome prints exactly one log line starting with `core self-heal:`; after a successful
heal it reads `core self-heal: NmlCore loaded after the self-heal relaunch`. Updates that start from
`0.3.13.0` or later install every file, and the self-heal stays silent. The self-heal restores only
the core file: an in-game update from `0.3.12.0` or older to `0.3.15.0` or newer also lacks
`Niemandsland.pck`, so those players download the zip by hand once.

## Why the list endpoint (not `/releases/latest`)

GitHub's `/releases/latest` returns the latest **stable** release and skips
prereleases and drafts. Alpha releases used to be published as GitHub *prereleases*
(since 25.09.2026 every release is published as the current one). We read the list
endpoint and pick the highest version ourselves (`INCLUDE_PRERELEASES = true`).

## Version comparison

`UpdateChecker` implements a SemVer-precedence subset that handles the project's
`MAJOR.MINOR.PATCH.BUILD-prerelease` scheme (up to four numeric core fields):

- A leading `v` and any `+build` metadata are tolerated/ignored.
- Numeric core fields compare numerically (`0.4.0 > 0.3.9`).
- A stable release outranks its matching prerelease (`0.3.1 > 0.3.1-alpha`).
- Prerelease identifiers compare per SemVer §11 (`alpha < beta`, `alpha.2 > alpha`).
- Malformed input never counts as "newer" — the check fails safe.

## Activating it

Publish a GitHub Release whose **tag matches `config/version`** in `project.godot`
(e.g. tag `0.4.0-alpha` for version `0.4.0-alpha`). A leading `v` (`v0.4.0-alpha`) is
fine. The next time a player on an older build launches the desktop game, they get the
prompt. Mark alpha/beta builds as *prereleases* — they are still picked up.

The release job enforces the match: it fails right after checkout when the tag differs from
`config/version` (`.github/workflows/build.yml:354-360`). A tag ahead of `project.godot` would ship a
build that reports the old version, sees its own release as newer and offers the same update on
every start.

## Privacy

The check is one unauthenticated `GET` to the public GitHub API, and one more if the first
fails. No telemetry,
identifiers, or game data are sent. Players can turn it off (persisted in
`user://update_check.cfg`, key `update_check/enabled`) or skip a specific version from
the prompt.

## Repointing at a self-hosted endpoint

If GitHub's unauthenticated rate limit (60 req/h per IP) ever becomes a concern, or you
prefer to serve version info from the existing asset host (see `scripts/asset_cdn.gd`), the
source is isolated to a few constants in `update_checker.gd`
(`RELEASES_API_URL`, `RELEASES_PAGE_URL`) and the response parsing in
`_on_request_completed()`/`_select_newest_release()`. Point those at a small
`version.json` and the rest of the flow (comparison, prompt, skip) is unchanged.
