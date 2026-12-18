# Design

Use one core answer for the table effect and the direct mission reveal with a dice
tray. The table reveals without a tray and then asks the effect to roll, so the
reveal itself must consume no dice there. Keep unrelated effects unchanged.

GF Advanced Rulebook v3.6.0 p.4 defines D3. Convert each raw D6 separately by
halving and rounding up, then sum the two results. Keep both raw faces in order.
The tray prompt and one battle-log line should name the same roll the core requested.

Follow ADR 0002. Gate the extra draw, hit calculation and wording at pending epoch
155 because the next save and all subsequent rolls can change. Keep the existing
D6+1 path below that epoch. Release the core and recorder together only after the
earlier pending changes.
