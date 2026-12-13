## ADDED Requirements

### Requirement: Mixed-wounds Reanimation keeps every model within its own maximum wounds
From rules epoch 140, when a unit with Reanimation contains models with different Tough values, the Reanimation pool
SHALL count only each standing model's actual missing wounds and each fallen casualty's maximum wounds, and no heal or
automatic restore SHALL leave any model above its own maximum wounds.

#### Scenario: Healthy lower-Tough survivors behind fallen Tough casualties
- **WHEN** a Reanimation unit has two fallen Tough(3) casualties and two standing Tough(1) models at full wounds
- **THEN** the Reanimation pool rolls 6 dice (for the two fallen Tough(3) models), the standing Tough(1) models are not
  offered as heal targets, and no standing model is healed above 1 wound

#### Scenario: Automatic restore with ascending mixed casualties
- **WHEN** a Reanimation unit has a fallen Tough(1) casualty ahead of a fallen Tough(3) casualty and rolls 3 Reanimation
  successes with automatic allocation
- **THEN** both casualties stand back up (the Tough(1) model at 1 wound and the Tough(3) model at 2 wounds) and no model
  ends above its own maximum wounds

#### Scenario: Recorded games below epoch 140 replay unchanged
- **WHEN** a recorded game stamped at rules epoch 139 or lower replays a mixed-wounds Reanimation activation
- **THEN** the core replays the activation using the pre-epoch-140 pool and restore behaviour byte-identically
