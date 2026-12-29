# Tasks

The core pick and record ship together. The table pick and persistence follow the movement and planning changes.

## 1. Pick one visible enemy model

- [x] 1.1 Reuse the landed single-target picker: offer Speed Debuff once before attacking, accept only a visible
  enemy base within 18 inches of a bearer, treat a joined Hero and its host as distinct picks, and validate the pair
  again on apply. Depends on this change folder.
  Proof: a Rust test red on main where the front base is visible and the back base is hidden or out of range, and where
  a joined Hero and host offer distinct legal picks; the log line names the rule.

## 2. Keep one pending adjustment per model

- [x] 2.1 Store one pending Speed Debuff adjustment per affected member and live model, independent of Slow;
  deduplicate repeated applications as the existing unit case does; compact after losses and remove on death; no
  transfer. Depends on 1.
  Proof: a Rust test red on main that hits one base twice, marks a second base and kills a neighbour; one reduction per
  surviving recipient even from different sources; killing an earlier model keeps the live slot; a dead model loses the
  adjustment.

## 3. Movement allowance and spend

- [x] 3.1 Compute the per-model allowance: subtract 2 inches on Advance and 4 inches on Rush or Charge before the
  normal caps, floored at zero, with the full travelled charge trail. Spend at commitment of Advance, Rush or Charge,
  including at zero inches; Hold, Cancel, placement, reaction, preview, refusal and round change retain it. Match the
  movement spend lines. Depends on 2 and on the `model_allowance` interface delivered by the joined-movement work
  (#5890); do not write a second interface.
  Proof: a Rust movement test red on main for each action at zero and after Cancel; 12 reduced to 8; a difficult cap
  gives 6; 4 and 5.5 inches coherent succeeds, 4.5 on the first move fails, an incoherent pair fails; the charge band
  door test.

## 4. Planning, close-in and cached paths

- [x] 4.1 Use the per-model allowance for every planned mover and contact, including close-in; key cached paths
  by affected identity and allowance; log application and spend once. Depends on 3.
  Proof: a Rust menu test and the charge close-in door test red on main where one member can reach but the chosen
  contact cannot; choose another contact and reverse the debuff; no stale plan, false charge or double spend; one log
  line each for application and spend.

## 5. Save, wire and undo

- [x] 5.1 Round-trip stable identity, live slot and spend state through save, network and undo. Depends on 2.

  Proof: a save/reload test red on main after killing an earlier model; a peer spend applied twice leaves one live
  effect and one receipt; undo and replay over the relay.

## 6. Table pick, drag and remaining allowance

- [x] 6.1 Add the Speed Debuff pick on the table: select and show the actual base, display the remaining allowance
  per mover from 3, and take the minimum only on a rigid drag. Depends on 3 and 5.
  Proof: a table suite red on main for the model pick, a re-pick after a partial move and an undo/relay replay; an unaffected neighbour
  keeps full reach; the movement-line suite names the rolled rule.
