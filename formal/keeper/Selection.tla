------------------------- MODULE Selection -------------------------
EXTENDS Naturals, FiniteSets
\* Selection is advisory, not signature authority. One eligible pool + one asset.
Base == {"release","release_untracked","claim","sync_untracked"}
RH == {"claim","sync","forward","burn","convert","release_unpriced","forward_source","execute"}
VARIABLES network, remaining, current, step, attempted, order, armed, sampled, checked
v == <<network,remaining,current,step,attempted,order,armed,sampled,checked>>
Priority(k) == CASE k = "release" -> 1 [] k = "release_untracked" -> 2 [] k = "claim" -> 3 [] OTHER -> 4
Init == /\ network \in {"base","rh"} /\ armed \in BOOLEAN
        /\ remaining \in SUBSET (IF network = "base" THEN Base ELSE RH)
        /\ ~({"release_untracked","sync_untracked"} \subseteq remaining)
        /\ Cardinality(remaining \cap {"forward","burn","convert","release_unpriced"}) <= 1
        /\ step = "round" /\ attempted = {} /\ current = "-" /\ order = 0 /\ sampled = 0 /\ checked = 0
Choose(k) ==
  /\ step = "round" /\ k \in remaining
  /\ (network = "base" => \A other \in remaining : Priority(k) <= Priority(other))
  /\ current' = k /\ remaining' = remaining \ {k} /\ step' = "simulate"
  /\ UNCHANGED <<network,attempted,order,armed,sampled,checked>>
Preview ==
  /\ step = "simulate" /\ step' = "gate"
  /\ sampled' = IF current = "execute" THEN 1 ELSE 0
  /\ UNCHANGED <<network,remaining,current,attempted,order,armed,checked>>
Gate ==
  /\ armed /\ step = "gate" /\ step' = "ready"
  /\ checked' \in IF current = "execute" THEN {sampled,2} ELSE {0}
  /\ UNCHANGED <<network,remaining,current,attempted,order,armed,sampled>>
Submit ==
  /\ step = "ready" /\ step' = "submitted" /\ attempted' = attempted \cup {current}
  /\ order' = IF network = "base" THEN Priority(current) ELSE 0
  /\ UNCHANGED <<network,remaining,current,armed,sampled,checked>>
Continue ==
  /\ step \in {"simulate","gate","ready","submitted"} /\ step' = "round" /\ current' = "-"
  /\ sampled' = 0 /\ checked' = 0
  /\ UNCHANGED <<network,remaining,attempted,order,armed>>
Halt ==
  /\ step # "halt" /\ step' = "halt"
  /\ UNCHANGED <<network,remaining,current,attempted,order,armed,sampled,checked>>
Next == (\E k \in remaining : Choose(k)) \/ Preview \/ Gate \/ Submit \/ Continue \/ Halt
        \/ (step = "halt" /\ UNCHANGED v)
Spec == Init /\ [][Next]_v
AuditOnly == ~armed => attempted = {}
Schedule == network = "base" => (\A k \in remaining : Priority(k) >= order)
Recheck == (step = "submitted" /\ current = "execute") => checked >= sampled /\ sampled > 0
NoRepeat == attempted \cap remaining = {}
=============================================================================
