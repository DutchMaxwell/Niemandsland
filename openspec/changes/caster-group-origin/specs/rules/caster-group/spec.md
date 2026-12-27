## ADDED Requirements

<!-- Sources: GF / AoF Core Rules v3.6.1 Caster(X); GF / AoF / AoF: Regiments army books v3.6.1 Caster Group and Spell Conduit. Only
rule names, numbers and our own encoding here, never rule text. Every requirement is gated by pending rules
epoch 246 and by the unit being a `gf`, `aof` or `aofr` Caster Group unit. -->

### Requirement: A Caster Group unit has one living caster bearer
A `gf`, `aof` or `aofr` unit whose models carry Caster Group SHALL name one living model that carries Caster Group
itself as its caster bearer. A model without the rule, including a joined Hero, SHALL never be the bearer,
also not as the last model alive. A Hero with its own Caster(X) SHALL keep its own spells and token pool
apart from the group's pool. The skirmish books' Caster Group reading SHALL stay unchanged.

#### Scenario: Two models, one bearer
- **WHEN** a five-model Caster Group unit has three models left and one bearer
- **THEN** the unit has one token pool and one bearer, and no second model casts

#### Scenario: A skirmish Caster Group
- **WHEN** a `gff` or `aofs` Caster Group unit casts
- **THEN** it still counts as Caster(1) with its accumulating pool

#### Scenario: A Hero with its own Caster(X)
- **WHEN** a joined Hero carries its own Caster(X) inside a Caster Group unit
- **THEN** the Hero keeps its own spells and tokens apart from the group's pool and is not the group's bearer

### Requirement: The caster's rating and token pool
The bearer's rating X SHALL equal the number of living carriers of Caster Group in the unit.
Like every caster under the core rules, the group SHALL hold at most six spell tokens in its one pool.
Unspent tokens SHALL expire at the end of the round. When no carrier lives the pool SHALL retire.

#### Scenario: Ten carriers share six tokens
- **WHEN** a Caster Group starts a round with ten living carriers
- **THEN** the bearer's rating X is ten and the group's pool holds six spell tokens

#### Scenario: No carrier lives
- **WHEN** the last living model carrying Caster Group dies and only models without the rule remain
- **THEN** the unit has no bearer and its token pool is gone

### Requirement: The default bearer is visible at deployment
At deployment the rules core SHALL choose a default bearer among the living models of the unit that carry
Caster Group themselves, and both seats SHALL see it on the unit card before any cast. The default SHALL be
the carrier of the rule that offers the most legal spell-and-target pairs, ties by roster order; no Hero or
other model SHALL be substituted for it.

#### Scenario: Opponent sees the aimable model
- **WHEN** a Caster Group unit is set up and no cast has been made
- **THEN** both seats see the same bearer on the unit card and the aim preview uses that model

### Requirement: The owner may change the bearer until this group's first committed attempt
Until this group's first committed attempt, the owner SHALL be able to choose another living carrier
through the preview only before starting the unit's activation. The unit's pool SHALL move with the
designation, and legal targets SHALL be revalidated for the new bearer. Cancelling before this group's
first die SHALL leave the current bearer unlocked.

#### Scenario: Change, cancel, change
- **WHEN** the owner designates a second carrier, cancels, and designates a third
- **THEN** the third model is the visible bearer and the pool is unchanged

#### Scenario: Swap rejected after the lock
- **WHEN** this group's first attempt has been committed and the owner tries to designate another carrier in a later round
- **THEN** the swap is refused with the lock named

### Requirement: This group's first committed cast locks the bearer
This group's first cast attempt SHALL lock the bearer when its cast die is rolled, even when the attempt
fails; another caster's roll SHALL NOT lock this group. The lock SHALL last for the game and a replacement
after the bearer's death SHALL inherit it. The battle log SHALL name the bearer and the lock.

#### Scenario: A failed first cast
- **WHEN** this group's bearer casts and the cast roll fails
- **THEN** the bearer stays locked for the rest of the game

### Requirement: The bearer dies and is replaced immediately
When the bearer dies, the default replacement SHALL take over at once, even before this group's first
attempt, and reviving the fallen bearer SHALL NOT return the role to it. Both seats SHALL see the new
default. A sole surviving carrier SHALL take over automatically. With several carriers left, the owner
SHALL be asked before further actions and the default SHALL stand on no answer. The final replacement
SHALL inherit the commitment flag.

#### Scenario: The default dies before targeting
- **WHEN** the default bearer dies before this group's first attempt and the unit has two surviving carriers
- **THEN** the new default is shown at once

### Requirement: The token pool moves or retires
The remaining token pool SHALL move once to the final bearer on replacement. When no carrier of the rule
lives the pool SHALL retire.

#### Scenario: A locked bearer dies mid-round
- **WHEN** the locked bearer dies with tokens left and the owner picks another carrier
- **THEN** all remaining tokens are on the final bearer and the lock stays set

### Requirement: Direct casts use the bearer's own base
A direct cast SHALL measure range and line of sight from the bearer's own base, including after the bearer
moved. A target that only one model can see and another can reach SHALL NOT be cast at.

#### Scenario: Near model blind, far model sees
- **WHEN** one carrier of a Caster Group unit is in range of a target it cannot see and another sees the
  target but is out of range, with no usable conduit
- **THEN** the unit has no legal direct cast at that target

### Requirement: Spell Conduit is an army book rule
Spell Conduit SHALL be treated as an army book rule, not a core rule. A cast through a conduit SHALL require
the bearer within 12 inches of a model with Spell Conduit in another friendly unit that is not Shaken; range
and line of sight to the target SHALL both be taken from that model, the roll SHALL get +1, and the bearer
SHALL still pay.

#### Scenario: A separate conduit
- **WHEN** the bearer is within 12 inches of a model with Spell Conduit in another friendly unit that is not
  Shaken and casts through it
- **THEN** range and line of sight to the target are taken from that model, the roll gets +1, and the bearer
  still pays

### Requirement: Caster Group state survives save, load and online play
The bearer, the assignment, the token pool, the commitment flag and an explicit clear SHALL round-trip
through save, load, undo and the online wire by durable member identity and live slot. A save from an older
epoch without the fields SHALL recover the default bearer only in a game whose rules epoch knows the choice
(246 and up); a choice cleared on purpose SHALL stay cleared; games below 246 SHALL read as they did. An
older recorded epoch SHALL replay byte-identically.

#### Scenario: Save before and after the lock
- **WHEN** a game is saved before the lock and after it
- **THEN** the loaded game has the same bearer, pool and lock state

#### Scenario: An earlier model is removed
- **WHEN** a model before the bearer is removed and the game is reloaded
- **THEN** the bearer still resolves to the same living model

### Requirement: Every applied Caster Group rule writes a battle-log line
Each applied Caster Group rule (the chosen bearer, a designation, the lock, a replacement and the token
transfer or retirement) SHALL write one battle-log line that names the rule.

#### Scenario: A replacement line
- **WHEN** the bearer dies and the tokens move to the new bearer
- **THEN** the battle log names the old bearer, the new bearer and the moved token count
