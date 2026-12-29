# Design

## Terms
- **Model**, **unit**, **joined Hero**, **host**, **base**, **bearer**, **Slow**, **Advance**, **Rush**, **Charge**, **Hold**,
  **battle log**, **live slot**: as in `docs/glossary.md` and the rules core.
- **Affected model**: the one living model picked by a Speed Debuff application. A joined Hero and its host are separate
  models and separate affected models.
- **Pending adjustment**: the one Speed Debuff reduction waiting on an affected model for its next committed Advance, Rush
  or Charge. It is independent of Slow.
- **Allowance**: the movement distance a model may use for the committed move after the pending adjustment and every
  normal cap.

## Module structure
- The rules core keeps one pending adjustment per affected model in state, keyed by stable member/model identity and the
  current live slot. `mods` owns the record and its one-reduction rule; `io` reads and writes it with the same
  compatibility gate the existing per-model Speed Debuff record uses; losses compact the live slot and remove the record
  with the model. Slow is not rewritten.
- The Utility Buff picker in the rules core owns the legal pair: a living visible enemy base within 18 inches of the
  bearer, offered once before attacking. The same picker validates the chosen pair when it applies. A joined Hero and its
  host are distinct candidates. The door carries the pick and the resulting delta to the table; no second copy of
  legality lives in GDScript.
- A dedicated per-model allowance module computes the remaining Advance, Rush or Charge for a mover from its pending
  adjustment and the normal caps, floored at zero. It knows no Speed Debuff labels; Speed Debuff only supplies the
  adjustment. Movement, charge band, close-in planning and path caches read this allowance for each planned mover and
  contact. Charge uses the full travelled trail.
- The table's movement presentation reads the same allowance per mover for the remaining ring and the actual base. A
  rigid group drag takes the minimum allowance of its movers; a partial mover keeps its own. The table's Speed Debuff
  pick selects a model and shows the remaining allowance; save, wire and undo carry the model identity, slot and spend
  through the existing state paths.
- The new reading is gated behind pending epoch 247, declared in `core/nml-core/src/pending/speed_debuff_model.rs`; live
  play stays on the current epoch until the epoch is released.

## Risks
- **Wrong target or duplicate adjustment**, medium blast radius: a hidden or out-of-range model could be affected, or two
  applications could stack. Pinned by a core test red on two adjacent models priced alike and by repeated-application and
  death cases. Merge risk: two-way door.
- **Wrong move spend or stale plan**, medium blast radius: a cancelled declaration or Hold could consume the adjustment,
  or a planned contact could use the old allowance. Each planning and drag path gets its own red case before the fix. Merge
  risk: two-way door.
- **Save, wire and undo drift**, medium blast radius: a reload or duplicate peer spend could duplicate or lose the
  adjustment. Stable identity and slot plus a duplicate-spend test bound it. Merge risk: two-way door.
- **Recorded replay**, one-way door if a recorded outcome moves: the change is behind pending epoch 247 and older records
  must stay byte-identical. Merge risk: one-way door until the epoch is released, small blast radius while gated.
- **Joined movement overlap**, small blast radius: the per-model allowance module is narrow and has no Speed Debuff
  knowledge so joined-unit movement can reuse it later without a second implementation.
