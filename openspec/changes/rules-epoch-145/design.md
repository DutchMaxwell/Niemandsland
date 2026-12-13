# Independent Growth markers

## Terms and ownership

Use the glossary's rules epoch and replay conventions. Piercing Frenzy belongs to the unit.
Regenerative Strength belongs to the model that ignored the wound. A combined count can describe
the total on screen, but it cannot say which rule earned a marker or which effect it pays for.

## Boundaries

Keep the two balances with their bearers in the rules core. Preserve the existing award sites
and log each award where it happens. Read the corresponding balance for each combat effect.
A kill at the cap leaves both counts untouched. Ignoring a wound can still change the model's count.

The activation input carries the table's existing named balances. Return absolute balances with
their rule and bearer so the table can apply the change once, even if it receives the same result
twice. Never infer a split from the total or credit the award again at the table. Preserve a
joined hero's own balance separately from the host's. Keep round and morale handling intact.

## Compatibility and risk

- Adding internal state and optional activation data is a two-way door with a small blast radius.
  Use the existing aggregate path for earlier epochs and omit new fields from their recordings.
- Enabling the correction is a one-way door for newly recorded games with a medium blast radius.
  Advance the recorder and core together after epoch 144. Keep the old reader and calculations for
  prior replays. Compare both balances and their effects because matching totals can hide a swap.
