## Why

"Update & Restart" can leave a player without a game. On a Mac the installed app is deleted before the new one is copied, so a copy that
stops half-way (a full disk, a missing right, a power cut) leaves nothing that starts. On Linux files are overwritten one after the other,
so the same fault leaves a mix of two versions. On every system the old version is gone before anybody knows whether the new one starts.
A copy that reports success although the end of a file did not fit on the disk is not noticed. The notice after a failure names none of this.

## What Changes

- The new files are laid into one folder of our own beside the game and compared with the download. Only then names change, and the old files wait
  in the same folder.
- The game that updates starts the new version and waits for its answer. Without an answer the old files go back, and the player still sits
  in the old game and reads why. It removes nothing.
- The old files go at a later start, and only when that start has looked at every file and found one whole version. A mix of two versions is
  turned back into the whole old one. What nobody can decide stays.
- Every try has a number of its own, so a game started by an earlier try cannot answer for a later one.
- Everything that can be refused is refused before an installed file is touched: an incomplete or damaged download, a program that cannot
  start on this system, no right to write, too little free space, the version that is already installed.
- A program or app the player has renamed is updated under its own name.
- A failed update says what happened, whether the old version still works, and what to do.

## Non-goals

- Signing or notarising the app, an update without a restart, downloading only what changed.
- The step from a version that still has the old updater: that update is done by the old one.
- A power cut in the very instant between two names, and a system that refuses two names in a row: then the files wait in our folder, and the
  documentation says how to put them back by hand.

## Impact

- Affected specs: menu/in-game-update (new)
- Affected code: `scripts/self_updater.gd`, `scripts/install_swap.gd` (new), `scripts/update_record.gd` (new), the menu's first frame, its
  failure notice and its backdrop in `scripts/startup_menu.gd` and `scripts/menu_diorama.gd`
