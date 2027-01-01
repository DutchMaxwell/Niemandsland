# menu/in-game-update Specification

## Purpose

How "Update & Restart" exchanges the installed game for a newer one on a Mac, on Linux and on Windows, and what it does when a step fails: the player
always has a whole game that starts, or a notice that does not promise one.

## Requirements

### Requirement: An update never leaves the player without a game
"Update & Restart" SHALL lay the new files into a folder of its own beside the game and compare them with the download before any installed
file is moved, and SHALL then only change names. When a step fails, every installed file SHALL have its name and its content back.

#### Scenario: The disk fills up while the new files are copied
- **WHEN** a new file cannot be written completely, also when the system reports the copy as done
- **THEN** the folder of the game is as it was before the update, and the game can be started

#### Scenario: A new file cannot take its place
- **WHEN** one of the new files cannot get the name of the old one
- **THEN** all old files get their names back

### Requirement: The old files go back when the new version does not start
The updating game SHALL start the new version and wait until that one answers that it has reached its menu. When the start fails, or two
minutes pass without an answer, the old files SHALL get their names back and the old game SHALL go on. Answer and giving up SHALL exclude each
other: the second one changes nothing. The updating game SHALL NOT remove an old file.

#### Scenario: The new version starts
- **WHEN** the new version has reached its menu
- **THEN** the old game ends, and the old files wait

#### Scenario: The new version does not get to its menu
- **WHEN** two minutes have passed without an answer, whatever the launcher of the system has reported
- **THEN** the old version has its place back, and its notice says so

#### Scenario: The answer comes too late
- **WHEN** the new version reaches its menu after the updating game has given up
- **THEN** the new one ends and no file is changed by it

### Requirement: Nothing but the files of this update is moved back
The old files SHALL get their names back only when the folder of the try has our mark, every old file is there as it was noted, and every noted
file that stands in a place now is of this update. This SHALL hold for the updating game and for a later start alike. Otherwise nothing SHALL be moved, and the
notice SHALL NOT say that the version still works.

#### Scenario: Another version was unzipped while the game waited
- **WHEN** the player replaces a file of the game while the new version is waited for, and the new version does not answer
- **THEN** the player's file stays where it is, also after the next start

#### Scenario: The giving up cannot be noted
- **WHEN** two minutes have passed and the updating game cannot note that it gives up
- **THEN** no file is moved, and the new version can still answer

#### Scenario: A file of the new version is gone
- **WHEN** a virus scanner has taken a file of the new version, and the new version does not answer
- **THEN** the whole old version has its place back

### Requirement: Only the new version of this try answers
Every try SHALL have a number of its own, which the new version gets when it is started. Only a game with the number of the open try SHALL be
heard as its answer. While the updating game waits, a game without any number SHALL be heard only when it can read the whole record, the new files
stand in their places, and its version is not the one from before the try.

#### Scenario: A game of an earlier try
- **WHEN** a game started by an earlier try reaches its menu while a later try waits
- **THEN** it ends, the later try goes on waiting, and no file is changed

#### Scenario: A start by hand
- **WHEN** the game the update has started hangs, and the player starts the new version by hand
- **THEN** the old game ends, and no file is moved under the one that is played

#### Scenario: An old copy comes to its menu while the record is being written
- **WHEN** another copy of the old version reads the record before it is whole
- **THEN** it does not answer, and the try goes on waiting

#### Scenario: A start by hand with the same version number
- **WHEN** the player starts a game by hand that has the version number from before the try
- **THEN** the try goes on waiting

### Requirement: Old files are removed only after every file was compared
Files of a try SHALL be removed only by a later start of the game, and only when every installed file is as the new version has it, or every one
as the old version had it. A mix of both SHALL be turned back into the whole old version. When a file is neither, or an old file is damaged,
nothing SHALL be moved or removed.

#### Scenario: The new version is whole
- **WHEN** a later start finds every file as the new version has it
- **THEN** the old files are removed

#### Scenario: The game was closed while names changed
- **WHEN** a later start finds new and old files mixed
- **THEN** the old files get their names back, the record of the try is closed, and the game starts once more as a whole one

#### Scenario: The updating game was closed on the way back
- **WHEN** the old files were going back, the updating game is closed, and the new version reaches its menu with some files of each version
- **THEN** it ends and removes nothing, and the next start turns the mix back

#### Scenario: A third version was copied over the game
- **WHEN** a later start finds a file that is neither the new nor the old one
- **THEN** everything stays, the log names the folder of the try, and a new update can begin

#### Scenario: A try that was put aside
- **WHEN** a later update has come out whole
- **THEN** the folder of the earlier try is removed as well

#### Scenario: Nobody has answered yet
- **WHEN** every file is new, no answer was given, and the version from before starts
- **THEN** no file is changed, the try is put aside, and the next update can begin

### Requirement: One update at a time
Only one copy of the game on a computer SHALL install or remove files of an update at a time. Another copy SHALL refuse an update and say so,
also when a foreign program holds what the game uses as its lock. The lock SHALL NOT be open to the network. While a try is open, a further
update SHALL be refused with the advice to start the game once more.

#### Scenario: A second copy of the game
- **WHEN** one copy waits for its new version and a second one is told to update
- **THEN** the second one refuses, and no file is touched by it

#### Scenario: An old file could not be put back
- **WHEN** an old file waits because the system has refused its name
- **THEN** the next update is refused, and the notice does not say that the version still works

### Requirement: What can be refused is refused before anything is touched
An update SHALL be refused before an installed file is moved when the download is damaged, when a file the game needs is missing or empty, when
its program cannot be started on this system, when the game may not write to its folder, when less than twice the size of the release and
50 MB are free, or when it holds the version that is installed already.

#### Scenario: No room
- **WHEN** less than twice the size of the release and 50 MB are free
- **THEN** nothing is copied, and the notice names the disk space and how much is needed

#### Scenario: A folder the player may not write to
- **WHEN** the game may not write to the folder it is in
- **THEN** nothing is changed, and the notice says so

### Requirement: A renamed game is updated under its own name
When the player has renamed the program or the app, the update SHALL keep that name and SHALL NOT put a second game beside it. When the program
was renamed and its data file was not found, the update SHALL be refused and the notice SHALL say so.

#### Scenario: A renamed app on a Mac
- **WHEN** the app is called "My table.app" and an update is installed
- **THEN** "My table.app" is the new version and no "Niemandsland.app" appears

### Requirement: Files of the player stay
An update SHALL overwrite, move and remove only files of the release and files in its own folder that its record names. It SHALL take a folder for
its own only when the mark in it has the number of the record.

#### Scenario: A folder with a name like ours
- **WHEN** the player keeps a folder whose name looks like one of an update
- **THEN** it is not touched

#### Scenario: Something of the player in our folder
- **WHEN** the player has put a file into the folder of a try, and that folder is cleaned up
- **THEN** the player's file stays

### Requirement: A failed update says what happened
After a failed update the menu SHALL show one notice that names the reason in plain words, says whether the installed version still works, and
says what to do and where the newest version lies, and SHALL then open the download in the browser. It SHALL say that the version works only when
this copy of the game could look at it and found it whole. Otherwise the menu SHALL NOT read the files of the game again, and the game SHALL end when the player closes the notice.

#### Scenario: The old version still works
- **WHEN** an update fails and the old files are in place
- **THEN** the notice says that the installed version still works, and tells the player to unzip the download over the game's folder

#### Scenario: Another copy of the game is at work
- **WHEN** an update fails while another copy of the game changes names
- **THEN** the notice does not say that the installed version works, also when its app stands there at that moment, and closing it ends this game

#### Scenario: An update nobody has answered for was put aside
- **WHEN** an update fails, and the files in place are those of an earlier try that was put aside without an answer
- **THEN** the notice does not say that the installed version works, also when this update has put exactly these files back
