# Ranged Takedown from a joined hero

Restore the volley when only a joined hero carries a ranged Takedown weapon. The table asks
for a model pick using the host unit, but the rules core checks only the host's own weapons
and refuses the whole volley. The same choice reaches the core for human and AI turns.

Change `rules/table-rules`. Keep the existing choice owner, target slots, weapon eligibility,
automatic selection, attack order, melee and the separate Takedown Shot rule.
