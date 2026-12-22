# Design

## Terms
- **Deployment phase**, **deployment zone**, **tray**, **battle log**: as in `docs/glossary.md`.
- **Physically impossible**: a base off the table, on impassable ground (forbidden rest), or overlapping another
  base on the table by more than the touch tolerance (0.5 mm: touching bases are not an overlap). Overlapping a
  model on the tray is not physically impossible: the tray is staging, not table.
- **Rule break**: outside the deployment zone, out of coherency, within 1" of an enemy. Warned, never refused.

## Module structure
- The rules core owns the split. The deployment verdict already lists its reasons in a fixed order; a new read-only
  list `impossible` returns the subset off the table, forbidden rest, overlaps own model, overlaps another unit, with
  the same texts in the same order. The texts and order of the full list do not change.
- The table only reads that list: the drop check (today forbidden rest only) and the Start gate both ask for
  `impossible` and refuse when it is not empty. One source, no second copy of the reason words.
- The opponent's no-free-spot placement is the core's existing last rung; the table names it in the battle log by an
  exact compare with the core's rule text (already on main).

## Risks
- A wrong subset would block players from deploying at all. The subset is pinned by a core test, and a planted
  fault (adding "out of zone") turns the zone-break guard red. Merge risk: two-way door, medium blast radius
  (every deployment drop).
- Online: the dropping peer's own client decides and sends the restore with the existing move batch, so the other
  peer never sees the refused pose. Two-way door, small blast radius.
- No rules epoch: a refused drop is not a recorded outcome, and the verdict reasons stay unchanged.
