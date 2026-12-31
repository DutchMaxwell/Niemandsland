# Design

## Terms
- **Activation**, **block**, **joined Hero**, **battle log**, **tray**: as in `docs/glossary.md`.
- **Start**: what the Activate button does today: the checks, the start-of-activation rules and the opened activation.

## Module structure
- The start stays where it is (`main.core_activation_start`), untouched: one door, two callers.
- The table answers one question, "is the start the only thing this drag is missing?", from the same admission facts and
  the same start check that word today's refusal. No second copy of the rules.
- The object manager remembers a press it did not lift. When the pointer has carried 0.5" it calls the start and, with the
  activation open and the button still held, begins an ordinary drag from the press point.
- Nothing is held while the start runs, so the board the core reads is the board at rest.

## Risks
- A drag of the wrong unit starts it: the start dice (Spawn, Reanimation) are thrown, Cancel ends with the first die and
  the table stays with that unit until End or Cancel. This is the decided behaviour; 0.5" keeps a shaky click out. Two-way
  door, medium blast radius (every drag in an automated game).
- A start that asks or waits drops the drag instead of finishing it later: a figure never moves without a held button.
- Online: a guest's start waits for the host's word; without it nothing moves. Two-way door, small blast radius.
- No rules epoch: what a start does and what a move records are unchanged.
