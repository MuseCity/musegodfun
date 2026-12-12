----------------------------- MODULE LaunchPlan ------------------------------
EXTENDS Naturals

\* One creator/intent/pair. Amounts are abstract raw units with 100 bps
\* slippage. Order, rounding and equality at the signing boundary matter.
Prices == {100, 110, 120}
MinOut(x) == (x * 9900) \div 10000
Floors == {MinOut(x) : x \in Prices}
Max(a,b) == IF a > b THEN a ELSE b
Kinds == {"plain", "buy", "lock"}
Sources == {"none", "legacy", "v2", "recovered"}
VARIABLES src, kind, age, expected, accepted, minimum, gate, stage, protected
plan == <<src,kind,age,expected,accepted,minimum>>
vars == <<plan,gate,stage,protected>>
Init ==
    /\ src = "none" /\ kind = "plain" /\ age = 0
    /\ expected = 0 /\ accepted = 0 /\ minimum = 0
    /\ gate = "ready" /\ stage = "idle" /\ protected = FALSE

\* Age 1 = opening price expired, but within the v2 signing window.
\* Age 2 = signing window over. Restored backups are never signable.
Open == src \in {"legacy","v2"} /\ age < (IF src = "legacy" THEN 1 ELSE 2)
Review == expected < minimum
CanValidate == Open /\ ~Review /\ gate = "ready"

\* All deterministic checks on the draft, guard and snapshot are upstream.
\* Legacy and recovered are persisted initial inputs, not new previews.
Load(s,k,x,a) ==
    /\ src = "none" /\ (s # "v2" \/ gate = "ready")
    /\ s # "legacy" \/ a = MinOut(x)
    /\ (src' = s /\ kind' = k /\ age' = 0)
    /\ expected' = IF k = "plain" THEN 0 ELSE x
    /\ accepted' = IF k = "plain" THEN 0 ELSE a
    /\ minimum' = Max(accepted',MinOut(expected'))
    /\ protected' = (s = "recovered")
    /\ stage' = "preview" /\ UNCHANGED gate

\* Same lineage and reviewed purchase, after matching the previous plan.
\* Reconfirm is allowed only on a blocked plan and uses the exact minimum
\* re-derived from its previous simulated output.
Refresh(x,a,reconfirm) ==
    /\ src \in {"legacy","v2"} /\ gate = "ready"
    /\ reconfirm => (Review /\ a = MinOut(expected))
    /\ accepted' = IF kind = "plain" THEN 0 ELSE IF reconfirm THEN a ELSE Max(accepted,a)
    /\ expected' = IF kind = "plain" THEN 0 ELSE x
    /\ minimum' = Max(MinOut(expected'),accepted')
    /\ src' = "v2" /\ age' = 0 /\ protected' = FALSE
    /\ stage' = IF reconfirm THEN "reconfirmed" ELSE "refresh"
    /\ UNCHANGED <<gate,kind>>

Age ==
    /\ src # "none" /\ age < 2 /\ age' = age + 1
    /\ stage' = IF stage = "simulating" THEN stage ELSE "idle"
    /\ UNCHANGED <<src,kind,expected,accepted,minimum,gate,protected>>

Config(g) ==
    /\ g # gate /\ gate' = g
    /\ stage' = IF stage = "simulating" THEN stage ELSE "idle"
    /\ UNCHANGED <<plan,protected>>

Validate(signing) ==
    /\ CanValidate
    /\ stage' = IF signing THEN "authorized" ELSE "validated"
    /\ protected' = (protected \/ signing)
    /\ UNCHANGED <<plan,gate>>

BeginSimulation ==
    /\ CanValidate /\ stage' = "simulating"
    /\ UNCHANGED <<plan,gate,protected>>

EndSimulation(funded,output) ==
    /\ stage = "simulating"
    /\ stage' = IF CanValidate /\ (kind = "plain" \/ (funded /\ output >= minimum))
                THEN "simulated" ELSE "declined"
    /\ UNCHANGED <<plan,gate,protected>>

Next ==
    \/ \E g \in {"ready","paused","policyChanged"} : Config(g)
    \/ Age
    \/ \E k \in Kinds, s \in Sources \ {"none"}, x \in Prices, a \in Floors : Load(s,k,x,a)
    \/ \E x \in Prices, a \in Floors, r \in BOOLEAN : Refresh(x,a,r)
    \/ \E s \in BOOLEAN : Validate(s)
    \/ BeginSimulation
    \/ \E ok \in BOOLEAN, x \in Prices \cup Floors : EndSimulation(ok,x)

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ src \in Sources /\ kind \in Kinds /\ age \in 0..2
    /\ expected \in Prices \cup {0} /\ {accepted,minimum} \subseteq Floors \cup {0}
    /\ gate \in {"ready","paused","policyChanged"} /\ protected \in BOOLEAN
    /\ stage \in {"idle","preview","refresh","reconfirmed","authorized","validated",
                  "simulating","simulated","declined"}

FloorHeld == minimum = Max(accepted,MinOut(expected)) /\ (kind = "plain" <=> minimum = 0)
SafeDecision ==
    /\ stage = "authorized" => protected
    /\ stage \in {"authorized","validated","simulated"} =>
        (src \in {"v2","legacy"} /\ age < 2 /\ (src = "v2" \/ age = 0)
         /\ gate = "ready" /\ expected >= minimum)
NoSilentReduction == [][accepted' < accepted =>
    (stage' = "reconfirmed" /\ expected < minimum /\ accepted' = MinOut(expected))]_vars
=============================================================================
