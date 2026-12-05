# Tasks

## 1. Corrections behind epoch 114

- [x] 1.1 The core's game loop offers the Delayed Action pass step (#4158); proof: `test_delayed_action_pass.py`, red on main first.
- [x] 1.2 A restored model's spot needs coherency by plain distance only (#4159); proof: `revive_coherency_is_plain_distance_from_its_epoch`, red on main first.
- [x] 1.3 Ravage(+1) base rows and the auras granting it, Wormhole Daemons of Plague (Firefight) and Rift Daemons of Plague (Skirmish); each base text checked against its skirmish book. Depends on nothing; parallel with 1.4 and 1.5. Proof: a mechanic test per system, red on main first.
- [x] 1.4 Increased Shooting Range base row and the aura granting it, Elven Jesters (Firefight); base text checked. Depends on nothing; parallel. Proof: a mechanic test, red on main first.
- [ ] 1.5 A unit arriving from Ambush stands on its checked formation, core (`deployment::arrive_unit`, the epoch passed in at its rollout call sites) and table (`_finish_reserve_arrival` on the checked leg). Depends on nothing; parallel. Proof: an Ambush unit arriving at 114 keeps every base on its checked footprint, red on main first, both sides.

## 2. The bump

- [ ] 2.1 Freeze the placeholders, set `CURRENT_RULES_EPOCH` to 114, update the epoch pins, recapture every golden or witness the change moves and explain each, and archive this change. Depends on 1.3-1.5. Proof: a 24-game soak on terrain per system (gf, aof, gff, aofs), the whole `test/one_core` group and the FT suites, and the epoch gate; the numbers go in the pull request.
