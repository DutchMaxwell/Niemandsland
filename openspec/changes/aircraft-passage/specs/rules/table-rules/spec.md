## ADDED Requirements

### Requirement: Aircraft action and straight route

Grimdark Future Core Rules v3.6.1 p.2, Aircraft, “May only use Advance actions,
moving in a straight line”. From epoch 154 the core SHALL apply this constraint
to manual declarations and placed routes as well as computer flights.

#### Scenario: An indirect flight
- **WHEN** an Aircraft declares Rush or Charge, or its Advance bends across two pickups
- **THEN** enforced play refuses the action or route
- **AND** a straight Advance split into two forward segments remains legal

### Requirement: Aircraft passage and landing

Aircraft, “Aircraft ignore all units and terrain when moving and stopping”.
From epoch 154 the core SHALL ignore unit and terrain obstructions, terrain
costs and Dangerous rolls for a moving Aircraft, including at the endpoint.

#### Scenario: A legal flight across a container
- **WHEN** an unshaken Aircraft with a six-inch Advance flies 36 inches straight across a container and stops over terrain or another base
- **THEN** human and computer resolution both measure 36 inches without a Dangerous roll
- **AND** the Aircraft may fire an otherwise legal volley

#### Scenario: A longer flight
- **WHEN** that Aircraft flies 37 inches, or a Shaken Aircraft flies 31 inches
- **THEN** the core refuses the flight against the respective 36 or 30 inch allowance

### Requirement: Aircraft cannot be engaged

Aircraft, “can’t be moved in contact with or charged”. From epoch 154 the
core SHALL reject a charge or an attempt to engage an Aircraft in contact.

#### Scenario: A nearby Aircraft
- **WHEN** a human selects an Aircraft within charge distance or tries to engage it by placing a model
- **THEN** enforced play refuses engagement just as the computer excludes the target
- **AND** passing beneath the Aircraft does not establish contact

#### Scenario: Human table modes
- **WHEN** a player attempts a prohibited action, route or engagement
- **THEN** an advisory table warns and permits manual placement
- **AND** free play remains unrestricted

#### Scenario: A recording below 154
- **WHEN** an earlier flight incurred terrain costs or a Dangerous roll
- **THEN** replay retains the same verdict, log and dice
