# Tasks

## 1. Corrections behind epoch 113

- [x] 1.1 A deployed unit stands on its checked formation, core and table alike (#4110); proof: a 16-model unit in a disc zone keeps every base inside at 113 and not before, red on main first.
- [x] 1.2 The charge close-in and the book pile-in, per model on its own route (#4127, #4128, #4129, #4130, #4131); proof: the charge precision harness, red on main first.
- [x] 1.3 No charging model ends inside an enemy base (#4133); proof: `no_charger_ends_inside_an_enemy_base`, red on main first.

## 2. The bump

- [x] 2.1 Freeze the three placeholders, set `CURRENT_RULES_EPOCH` to 113, update the epoch pins and goldens, explain each golden change as layout or charge, archive this change. Depends on 1.1-1.3. Proof: a 24-game soak on terrain per system (gf, aof, gff, aofs) and the epoch gate, numbers in the pull request.
