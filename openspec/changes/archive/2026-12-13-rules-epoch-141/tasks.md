# Tasks

## 1. The correction behind epoch 141 and played-path proof

- [x] 1.1 Separate terrain cover from sight-blocker cover on Takedown picks (`takedown_pick_info_after` / `resolve_volley_with_pick_label`) so rules-3.6 `Indirect` (held) and `Indirect` marks lift sight-blocker cover on Takedown picks while preserving terrain cover, gated on frozen `EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT` (Refs #1937). Proof: Rust tests red on main first asserting concrete outcomes at both epoch 140 and epoch 141, plus played-path tests in both Rust (`cover_screen.rs`) and Godot (`door_lines_defense_test.gd` / table door) covering sight-blocking terrain, intervening units, 3.6 `Indirect` lift, and Takedown, and identity games 0 diff.

## 2. The bump

- [x] 2.1 Set `CURRENT_RULES_EPOCH` to 141, mirror in `scripts/solo/act_recorder.gd`, update the epoch pins and archive this change (in the same PR as 1.1, closing #1937). Depends on `rules-epoch-140` (#4573) being merged first (epoch order).
