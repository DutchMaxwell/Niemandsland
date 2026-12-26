## ADDED Requirements

<!-- Sources: GF / AoF Core Rules v3.6.1 Caster(X) and Conduit; GF / AoF army books v3.6.1 Caster Group. Only
rule names, numbers and our own encoding here, never rule text. Every requirement is gated by pending rules
epoch 246 and by the unit being a `gf`/`aof` Caster Group unit. -->

### Requirement: A Caster Group unit has one living caster bearer
A `gf` or `aof` unit whose models carry Caster Group SHALL name one living model of the unit as its caster
bearer. The unit's spell tokens SHALL form one pool held by the unit, and every cast, boost, interference and
Conduit query SHALL use the bearer's own base. The skirmish books' Caster Group reading SHALL stay unchanged.

#### Scenario: Two models, one bearer
- **WHEN** a five-model Caster Group unit has three models left and one bearer
- **THEN** the unit has one token pool and one bearer, and no second model casts

#### Scenario: A skirmish Caster Group
- **WHEN** a `gff` or `aofs` Caster Group unit casts
- **THEN** it still counts as Caster(1) with its accumulating pool

### Requirement: The default bearer is visible at deployment
At deployment the rules core SHALL choose a default bearer and both seats SHALL see it on the unit card
before any cast. The default SHALL be the living model of the unit that offers the most legal
spell-and-target pairs, ties by roster order; no Hero or other model SHALL be substituted for it.

#### Scenario: Opponent sees the aimable model
- **WHEN** a Caster Group unit is set up and no cast has been made
- **THEN** both seats see the same bearer on the unit card and the aim preview uses that model

### Requirement: The owner may change the bearer until the first committed cast
Until the first cast is committed, the owner SHALL be able to designate another living model of the unit as
the bearer through a preview. The token pool SHALL stay with the unit and move with the designation, and the
legal targets SHALL be revalidated for the new bearer. Cancelling a designation or a cast SHALL leave the
current bearer unlocked.

#### Scenario: Change, cancel, change
- **WHEN** the owner designates a second model, cancels, and designates a third
- **THEN** the third model is the visible bearer and the pool is unchanged

#### Scenario: Swap rejected after the lock
- **WHEN** the first cast has been committed and the owner tries to designate another model in a later round
- **THEN** the swap is refused with the lock named

### Requirement: The first committed cast locks the bearer
The first cast attempt of the game SHALL lock the bearer when the cast die is rolled, even when the attempt
fails. The lock SHALL last for the game and a replacement after the bearer's death SHALL inherit it. The
battle log SHALL name the bearer and the lock.

#### Scenario: A failed first cast
- **WHEN** the bearer casts and the cast roll fails
- **THEN** the bearer stays locked for the rest of the game

### Requirement: The bearer dies and is replaced immediately
When the bearer dies, including before the first cast, the rules SHALL choose the new default immediately
and show it to both seats. The remaining token pool SHALL move once to the final bearer; when the last
bearer dies the pool SHALL retire. The owner SHALL be asked before further actions and the default SHALL
stand on no answer. A sole survivor SHALL be automatic. The commitment flag SHALL be preserved.

#### Scenario: The default dies before targeting
- **WHEN** the default bearer dies before any cast and the unit has two survivors
- **THEN** the new default is shown at once and the pool moves once to it

#### Scenario: A locked bearer dies mid-round
- **WHEN** the locked bearer dies with tokens left and the owner picks another model
- **THEN** all remaining tokens are on the final bearer and the lock stays set

### Requirement: Range and line of sight come from the same model
A cast SHALL measure range from the bearer's base and check line of sight from that same base, including
after the bearer moved. A target that only one model can see and another can reach SHALL NOT be cast at. A
Conduit SHALL still originate its own cast from its own model, and a cast through a Conduit SHALL measure
its distance to the Conduit from the bearer.

#### Scenario: Near model blind, far model sees
- **WHEN** one model of a Caster Group unit is in range of a target it cannot see and another sees the
  target but is out of range
- **THEN** the unit has no legal cast at that target

#### Scenario: A separate conduit
- **WHEN** a Caster Group unit casts through a Conduit that is not the bearer
- **THEN** the spell's distance to the Conduit is measured from the bearer and the Conduit originates the cast

### Requirement: Caster Group state survives save, load and online play
The bearer, the assignment, the token pool, the commitment flag and an explicit clear SHALL round-trip
through save, load, undo and the online wire by durable member identity and live slot. A save from an older
epoch without the fields SHALL recover the same default bearer as an eligible new game. An older recorded
epoch SHALL replay byte-identically.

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
