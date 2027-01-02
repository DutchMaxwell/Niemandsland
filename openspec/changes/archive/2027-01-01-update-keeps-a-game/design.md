# Design

## Terms

- *Installed files*: the game in the player's folder; on a Mac the one app folder. *Place*: where one of them stands.
- *Our folder*: `niemandsland-update-<number>` beside the game, with `new`, `old` and a small file with the number in it, our mark.
- *Try*: one "Update & Restart" that got as far as copying. It has a random number.
- *Answer*: the new version notes that it has reached its menu.
- *Mix*: every file is the new one, the old one or has no name at this moment, but together they are no whole version.

## Module structure

- `UpdateRecord` is the note of a try on disk, and the lock. It knows the number, the version from before, the sums of all new and old files and
  one of four states. It knows nothing about files.
- `InstallSwap` takes only a list "this goes there, and this is what it must hold". It knows no system and no release: it lays beside,
  compares, changes names, puts back, looks and cleans up.
- `SelfUpdater` knows the systems: which files a release must have, how the game is started, how long it waits for the answer.

## Decisions

- *Copy first, then change names.* Changing a name on one disk needs no space and is done in an instant; copying is what fails.
- *Compare with the package, twice.* While the package is unpacked the sum of every file is noted. The copy has to match it after copying,
  and again under its final name: the engine can report a copy as written although its end is missing, and a virus scanner may take a file.
- *Who started the new version removes nothing.* The game that updates decides only between "leave it" and "put it back", so there is no moment in
  which a wrong decision costs the last copy. It puts back only after it has noted that it gives up. When that cannot be noted, the new game may
  still answer: no file moves then, and the notice does not promise that the old version works.
- *Looked at, not remembered.* A later start compares every file with both lists of sums. A note, an answer or a version number alone never
  makes it remove anything.
- *The state is the name of the note.* Changing it is one renaming, which succeeds for one copy of the game only. So the old game giving up
  and the new game answering cannot both happen; who is second does nothing.
- *The number comes with the start.* The new game gets it as its argument. A game of an earlier try answers for nobody.
- *The new version started by hand answers too.* When the game the update has started hangs, a player starts the new one. It has reached its menu,
  which is the proof the old game waits for, and without an answer its files would go away under it after two minutes. It answers only while the old
  game holds the lock, over the new files of this try, and when its version is not the one from before. A record it cannot read whole says nothing.
- *All new, but nobody has answered.* When the game that starts has the number from before, it cannot know whether the new one starts. It changes no
  file and puts the try aside. Waiting for a start with another number would refuse every later update when the release has the same number.
- *A mix is turned back, once.* The game closes the record and then starts itself again, so a second mix cannot make it go round in circles.
- *What nobody can decide is put aside.* A file is neither the new nor the old one, or an old file is damaged: nothing moves, one line in the log
  names our folder, and the next update may begin. The folder goes after an update that came out whole.
- *Looked at before every way back.* The updating game waits up to two minutes, and a player may unzip another version over it in that time. So it
  looks as a later start does: without our mark, with something in the way in our folder, or with a file that is not ours, nothing moves. A file
  that is only missing does not stop the way back: a virus scanner may have taken it, and the whole old version is there.
- *A promise needs a look.* The notice says "still works" only when this copy holds the lock and has found a whole version. While another copy is at
  work, or while nobody could note that the new version is given up, it says that the version may not be complete, and the backdrop of the menu
  stays a still picture: what lies there is not read again. Closing that notice ends the game: nobody
  plays on over files that may have changed underneath.
- *One folder with a mark.* Only what the record names in our folder is removed, and only when the mark has the number of the record. What a
  player puts there stays, and no other name is touched. A folder that has lost its mark stays as well, but its record is closed once a whole
  version stands: an open one would refuse every later update.
- *Hidden files of the old version decide nothing.* A system writes its own into an app and changes them whenever it likes.
- *The file that tells the version changes last and goes back first.* A game of several files that is closed between two names then starts as the
  old version with a few new files, which the look turns back.
- *The lock is a port on this computer only.* The system frees it when its holder ends, however it ends; a file could not tell a holder that
  is gone from one that is slow. It listens on 127.0.0.1 only, where no other computer can reach it. Whether a firewall asks about it on a real
  Windows or Mac has not been looked at yet. When another program has the port, the update is refused and says so.
- *An ordinary start opens no port.* The lock is asked for only when a try is open.
- *Two minutes.* A new version that comes up after that ends again, because its files are gone. The player sits in the old game and has read why.
- *The menu stands still while files change.* The running game reads its data file, which is about to change, so the live scene behind the menu
  gives way to its still picture and nothing more is loaded.
- *The program is looked at, not trusted.* A Mac app must name its program, and that program must be one for both kinds of Mac and lie whole
  in the file.

## Risks

| Part | Door | Blast radius |
|---|---|---|
| The exchange on a Mac | two-way | medium: every later update of a Mac player |
| The exchange on Linux and Windows | two-way | medium: every later update |
| Removing old files | one-way | small: only in our own folder, after every file was compared |

- The old version takes about 300 MB until the next start, and that start reads every file once.
- For some seconds two games run side by side. The old one shows only the window of the update, which takes no input, and holds no room.
- A power cut in the instant in which the app, the program or the data file has no name: nothing starts then that could put it back. The files lie
  in our folder.
- A power cut seconds after the exchange, before the system has written the new files to the disk: a file can then be damaged although it was
  compared. That is no mix, so a later start leaves everything, and the old files wait in our folder.
- On a Mac the look before a way back knows only the files that were noted. A file that somebody has laid into the new app in the meantime goes with
  that app into our folder and is removed with it.
- A system that refuses for good to change a name or to remove the note leaves the try open, and every later update is then refused with a sentence.
  Nobody can install anything in such a folder.
- When the system refuses to note the giving up, the old game stops waiting and the new one may still answer. Two games are open then until the
  player closes the notice, which ends the old one. No file has moved.
- A data file that somebody deletes by hand while the game runs is not noticed: the notice of a failed download still says that the version works.
- A release with a newer tag but the version number of the installed one can be offered again.
- A package with an empty file counts as damaged, because the unpacking cannot tell the two apart. Today's releases have none.
- The record lies in the game's folder for user data. A version that moved this folder could not be installed this way: every update to it
  would be taken back.
- A mistake in the updater reaches players only one release later, and it is the running version that does the work.
