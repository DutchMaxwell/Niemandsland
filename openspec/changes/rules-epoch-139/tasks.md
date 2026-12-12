# Tasks

## 1. The correction behind epoch 139

- [ ] 1.1 A joined hero whose host is destroyed may activate, gated on epoch 139; every pool caller passes the epoch and the Python binding requires it. Proof: Rust tests red on main first, nml-core-py and tools tests green.

## 2. The bump

- [ ] 2.1 Set `CURRENT_RULES_EPOCH` to 139, update the epoch pins and archive this change. Depends on rules-epoch-138 being merged first (epoch order).
