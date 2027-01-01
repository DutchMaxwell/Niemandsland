# Design

The preview is the only thing that knows whether a piece is "in the hand", so it owns the rule. It asks on its own
whether it may stay (its shelf is shown, the table takes input) instead of being told by each panel or mode that
can end that, and every drop, from a press or from Place, goes through its one drop function.

The table states whether it takes input in one place (`ObjectManager`), from the state it already keeps for the map
editor and a joining player.

Merge risk: two-way door, blast radius small (the scenery shelf only).
