# Tasks

## 1. What an update leaves, and the exchange

- [x] 1.1 The record of a try with its number and the lock; the first menu of a start compares every installed file with it and removes a try's folder
  when a whole version stands. No update writes a record yet, so a start finds none. Proof: one case for each version that can stand and each
  state of the record; a folder without our mark, and what the player has put into ours, stays. Depends on nothing.
- [x] 1.2 The exchange: the new files are laid into our folder and compared, names change, the old files go back. A start turns a mix back and runs the
  whole game once; what it cannot decide is put aside. Proof: a game closed before any single step is whole after the next start; every failure leaves
  the installed files byte for byte. Depends on 1.1.

## 2. The systems

- [x] 2.1 The app on a Mac takes this way, under its own name, and the old game waits for the answer of the new one. Unpacking is read back on every
  system. The menu's backdrop stands still while files change, and the notice after a failure says what happened. Depends on 1.2.
- [x] 2.2 Linux and Windows take the same way, renamed programs too, and the helper script goes. Whether a real Windows allows a running program
  another name is still to be seen there; a refusal costs comfort, never the game. Depends on 2.1.
