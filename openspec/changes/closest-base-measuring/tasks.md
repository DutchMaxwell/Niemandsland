# Tasks

After this proposal merges, build 1.a first. It defines `PENDING_EPOCH_CLOSEST_BASE_MEASURING` (159). Tasks 1.b through 1.d depend on 1.a and can run in parallel. Each implementation pull request uses that same gate without advancing either shipped epoch. Start with failing examples on main, then prove the assigned scenarios on both sides of the gate, exact and exceeded reach where applicable, byte-identical earlier replays and unchanged stock seed 7 games in Grimdark Future and Age of Fantasy.

- [ ] 1.a Cover spell targets, cast origins through conduits, interference, caster boosts, battery funding and table lenders. Check the prompt and the tokens actually spent.
- [x] 1.b Cover Mend. Check the wounded model itself when a healthy squadmate is closer.
- [x] 1.c Cover utility buffs, Precision Spotter and the artillery reposition pick. Check explicit choices before movement.
- [x] 1.d Cover no-dice `reach_rescale`, Retreating Strike, the closest-valid bonus and Instinctive. Check applied attack counts, reversed proximity and unchanged tie handling.
- [ ] 2.1 After all four tasks and release of 158, release 159 alone with no other epoch release in flight. Freeze `EPOCH_159_CLOSEST_BASE_MEASURING` and advance `CURRENT_RULES_EPOCH` and `AiActRecorder.rules_epoch` together. Run `epoch_gate_check.py`, repeat replay checks and trace any seed 7 differences in both games to the first changed decision or roll. Tick all tasks and archive this change.
