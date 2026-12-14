# Tasks

- [ ] 1.1 After this proposal merges (and coordinated with defender pile-in landing), implement the
  minimum-separating post-melee pullback and `apply_post_melee` minimum-distance allowance behind
  `PENDING_EPOCH_POST_MELEE_SEPARATION = 146` in `core/nml-core`. Start with red-first tests on the
  five-vs-ten melee contact board (asymmetric casualties without wrap, wrapped flanks after pile-in,
  partial block by terrain/edge/units, completely boxed in, joined heroes, human drag acceptance, and
  unchanged `< 146` replay). Leave `CURRENT_RULES_EPOCH` unchanged until epochs 144 and 145 ship.
- [ ] 1.2 After rules epochs 144 and 145 merge, ship rules epoch 146 in one serial pull request:
  promote `EPOCH_146_POST_MELEE_SEPARATION = 146`, advance `CURRENT_RULES_EPOCH` and
  `scripts/solo/act_recorder.gd` together, verify old-leg (`145`) and new-leg (`146`) pins and the
  epoch gate, tick these tasks, and archive this change.
