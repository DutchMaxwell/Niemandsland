## ADDED Requirements

<!-- Sources: GF / AoF Core Rules v3.6.1 Caster(X); GF / AoF / AoF: Regiments army books v3.6.1 Caster Group and Spell Conduit. Only
rule names, numbers and our own encoding here, never rule text. Every requirement is gated by pending rules
epoch 246 and by the unit being a `gf`, `aof` or `aofr` Caster Group unit. -->

### Requirement: A Caster Group unit has one living caster bearer
A `gf`, `aof` or `aofr` unit with Caster Group SHALL name one living model of the unit as its caster bearer.
In the printed books every unit with Caster Group has the rule on all its models, so every living model of the
unit is a carrier; a joined Hero is his own unit and SHALL never be a slot. A Hero with its own Caster(X) SHALL
keep its own spells and token pool apart from the group's pool. The skirmish books' Caster Group reading SHALL
stay unchanged.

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
The bearer's rating X SHALL equal the number of living models in the unit.
Like every caster under the core rules, the group SHALL hold at most six spell tokens in its one pool.
Unspent tokens SHALL expire at the end of the round. When no carrier lives the pool SHALL retire.

#### Scenario: Ten carriers share six tokens
- **WHEN** a Caster Group starts a round with ten living carriers
- **THEN** the bearer's rating X is ten and the group's pool holds six spell tokens

#### Scenario: No carrier lives
- **WHEN** the last living model carrying Caster Group dies and only models without the rule remain
- **THEN** the unit has no bearer and its token pool is gone

### Requirement: The default bearer is ranked when the core resolves the rules
The rules core SHALL rank a default bearer among the living models of the unit when it resolves the rules
without a stored choice: the model that offers the most legal spell-and-target pairs, ties by roster
order; no Hero or other model SHALL be substituted for it. The default SHALL NOT be stored, sent or
logged; only the owner's choice and the first cast die's lock are stored.

#### Scenario: The aim preview uses the ranked model
- **WHEN** a Caster Group unit is set up, no choice is stored and no cast has been made
- **THEN** the target picker's aim preview asks the core and uses its ranked model, and no default is written on the unit

### Requirement: The unit card names a caster only when the table has one
The unit card SHALL name a caster only when the table has one: a stored choice, an open activation's
caster ("suggested"), or a computer's cast ("locked"). At deployment with nothing chosen and no activation
open the card names nobody, and a Manual table without a pick or a guest who only watches sees no
suggestion.

#### Scenario: Nothing chosen and no activation open
- **WHEN** a Caster Group is deployed with nothing chosen and no activation open
- **THEN** the unit card names nobody, and a Manual table without a pick or a guest who only watches sees no suggestion

### Requirement: The owner may change the bearer until this group's first committed attempt
Until this group's first committed attempt, the owner SHALL be able to choose another living model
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
This group's first cast attempt SHALL lock the bearer when its cast die lies on the table and the activation
that threw it still runs, even when the attempt fails; an empty throw SHALL lock nothing, and a table
replaced while the die rolls SHALL keep no lock. Another caster's roll SHALL NOT lock this group. The lock
SHALL last for the game and a replacement after the bearer's death SHALL inherit it. The battle log SHALL
name the bearer and the lock.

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

### Requirement: The choice and the lock travel as one value
The choice and the lock SHALL travel and be stored as one value (`caster_pick: [model_index, locked]`),
by durable member identity, through save, load, undo and the online wire; the core's plain keys stay
`caster_bearer` and `caster_committed`.

#### Scenario: An earlier model is removed
- **WHEN** a model before the bearer is removed and the game is reloaded
- **THEN** the bearer still resolves to the same living model

### Requirement: A save holds the activation and older epochs read as they did
A file saved during an activation holds its start, lock and tokens together: loading it restarts the
activation from its start with the lock and the tokens as they were. A save from an older epoch without the
field SHALL recover the default bearer only in a game whose rules epoch knows the choice (246 and up);
games below 246 SHALL read as they did. An older recorded epoch SHALL replay byte-identically.

#### Scenario: Save before and after the lock
- **WHEN** a game is saved before the lock and after it
- **THEN** the loaded game has the same bearer, pool and lock state

### Requirement: Every applied Caster Group rule writes a battle-log line
Each applied Caster Group rule (the chosen bearer, a designation, the lock, a replacement and the token
transfer or retirement) SHALL write one battle-log line that names the rule.

#### Scenario: A replacement line
- **WHEN** the bearer dies and the tokens move to the new bearer
- **THEN** the battle log names the old bearer, the new bearer and the moved token count
