------------------------- MODULE Reinclusion -------------------------
EXTENDS Naturals
\* Two heights, one log id; one occurrence per height.
H == 1..2
VARIABLES main, alt, verified, rank
v == <<main,alt,verified,rank>>
Init == /\ main = 0 /\ alt = {} /\ verified = {} /\ rank = [b \in H |-> 0]
Receive(b,r) ==
  /\ b \in H /\ r >= rank[b] /\ rank' = [rank EXCEPT ![b] = r]
  /\ CASE main = 0 -> main' = b /\ UNCHANGED alt
       [] main = b \/ main \in verified -> UNCHANGED <<main,alt>>
       [] b \in verified \/ r > rank[main] -> main' = b /\ alt' = {main}
       [] OTHER -> main' = main /\ alt' = {b}
  /\ UNCHANGED verified
Drop(b) ==
  /\ b \notin verified /\ (b = main \/ b \in alt)
  /\ main' = IF b = main THEN (IF alt = {} THEN 0 ELSE 3-b) ELSE main
  /\ alt' = {} /\ UNCHANGED <<rank,verified>>
Canonical(b) ==
  /\ (b = main \/ b \in alt) /\ b \notin verified
  /\ verified' = verified \cup {b} /\ main' = b /\ alt' = alt \ {b} /\ UNCHANGED rank
Prune == /\ main # 0 /\ main' = 0 /\ alt' = {} /\ UNCHANGED <<rank,verified>>
Next == Prune \/ (\E b \in H : Drop(b) \/ Canonical(b) \/ (\E r \in 1..3 : Receive(b,r)))
Spec == Init /\ [][Next]_v
SingleOccurrence == main \notin alt /\ (main = 0 => alt = {})
Evidence == (\A b \in alt : rank[b] > 0) /\ (main # 0 => rank[main] > 0)
=============================================================================
