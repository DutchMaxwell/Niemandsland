# Design

The rules core counts qualifying units after joining and before play, including reserves. Keep the
starting count by army in match state. Carry it through saves and activation captures. The core
uses that count with the round's spent uses and checks the present unit separately. The table
supplies roster facts and keeps the existing choice among eligible units.

Adding the starting count is reversible for new matches. Older recordings lack that fact and
retain the live count. A save without the starting count must preserve its previous allowance
calculation across reloads. Joined membership affects both setup and activation at epoch 148.

Each released epoch is permanent for recordings. Gate the two corrections separately under ADR
0002 and advance the recorder with the core. Keep earlier results reproducible in both play and
simulation. Never enable another pending rule by skipping its release.
