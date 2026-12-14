# Count unit kills and ignored wounds separately

## Why

With one marker for an ignored wound, destroying two enemy units leaves the rules core at two
markers while the table shows three. Even the first award is ambiguous when the table receives
a total for two rules. The Grimdark Future Dark Elf Raiders and Alien Hives army books, both
version 3.6.1 (unpaginated), assign the two awards to different bearers with different limits.

## What Changes

From rules epoch 145, Piercing Frenzy counts up to two enemy units fully destroyed by the unit.
Regenerative Strength counts wounds ignored by the model without a cap. Each rule uses only its
own markers. Compare both counts after each award, including when an item grants the second rule.

Keep the existing triggers, joined unit eligibility, round awards, Shaken losses and earlier
recordings unchanged. The mixed example tests the rules together without changing army lists.

## Capabilities

### Modified Capabilities

- `rules/table-rules` covers the separate awards and their effects.

## Impact

The table and the rules core must agree on each balance across activations. Solo decisions and
combat results can change when a bearer has both rules or ignores more than four wounds.
