# Tasks

## 1. The correction behind epoch 140

- [x] 1.1 Read standing models' max wounds from the tail of `wounds_max` in Reanimation (`reanimation_entries`) and keep each automatically restored casualty aligned with a slot of at least its own max wounds (preserving each restored model's own wounds and spot in `restored_of`), gated on frozen `EPOCH_140_REANIMATION_TAIL_WOUNDS` (Refs #4293). Proof: Rust tests red on main first asserting concrete outcomes at both epoch 139 and epoch 140 (6 dice vs 10 dice on `[3, 3, 1, 1]`, no slot above `wounds_max[d + m]` on heal or ascending `[1, 3, 1, 3]` restore, and `restored_of` wounds/spots aligned per casualty), plus Godot Reanimation suites green and identity games 0 diff.

## 2. The bump

- [x] 2.1 Set `CURRENT_RULES_EPOCH` to 140, mirror in `scripts/solo/act_recorder.gd`, update the epoch pins and archive this change (in the same PR as 1.1, closing #4293).
