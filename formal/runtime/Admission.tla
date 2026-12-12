------------------------- MODULE Admission -------------------------
EXTENDS Naturals, FiniteSets
\* Two sources. HTTP class capacities shrunk to two, socket reservation to two.
Ids == 1..3
Kinds == {"read","workflow","recovery","upload","stream","webhook"}
VARIABLES slot, kind, risk, verdict, bucket, pass
v == <<slot,kind,risk,verdict,bucket,pass>>
Init == /\ slot = [i \in Ids |-> "free"] /\ kind = [i \in Ids |-> "read"]
        /\ risk = [i \in Ids |-> FALSE] /\ verdict = [i \in Ids |-> FALSE]
        /\ bucket = [b \in 0..1 |-> 0] /\ pass = {}
Same(k) == {i \in Ids : slot[i] # "free" /\ kind[i] = k}
Begin(i,k) ==
  LET b == i % 2
      costly == k \in {"workflow","upload"}
  IN /\ slot[i] = "free" /\ Cardinality(Same(k)) < 2
     /\ ~(\E j \in Same(k) : j % 2 = b)
     /\ bucket[b] < 3
     /\ slot' = [slot EXCEPT ![i] = "reserved"]
     /\ kind' = [kind EXCEPT ![i] = k]
     /\ risk' = [risk EXCEPT ![i] = (costly /\ bucket[b] > 0)]
     /\ bucket' = IF costly THEN [bucket EXCEPT ![b] = @+1] ELSE bucket
     /\ UNCHANGED <<pass,verdict>>
Admit(i,proof) ==
  /\ slot[i] = "reserved" /\ (~risk[i] \/ i % 2 \in pass \/ proof)
  /\ pass' = IF risk[i] THEN pass \cup {i % 2} ELSE pass
  /\ slot' = [slot EXCEPT ![i] = IF kind[i] = "stream" THEN "connected" ELSE "processing"]
  /\ verdict' = [verdict EXCEPT ![i] = (risk[i] /\ (proof \/ i % 2 \in pass))]
  /\ UNCHANGED <<risk,kind,bucket>>
Close(i) ==
  /\ slot[i] # "free"
  /\ slot' = [slot EXCEPT ![i] = "free"] /\ verdict' = [verdict EXCEPT ![i] = FALSE]
  /\ kind' = [kind EXCEPT ![i] = "read"] /\ risk' = [risk EXCEPT ![i] = FALSE]
  /\ UNCHANGED <<bucket,pass>>
Rotate == /\ pass' \in SUBSET pass /\ bucket' = [b \in 0..1 |-> 0]
          /\ UNCHANGED <<slot,kind,risk,verdict>>
Next == Rotate \/ \E i \in Ids : Close(i) \/ (\E k \in Kinds : Begin(i,k)) \/ (\E ok \in BOOLEAN : Admit(i,ok))
Spec == Init /\ [][Next]_v
Limits == \A k \in Kinds : Cardinality(Same(k)) <= 2 /\ ~({1,3} \subseteq Same(k))
Verified == \A i \in Ids : slot[i] = "processing" /\ risk[i] => verdict[i]
Recovery == \A i \in Ids : kind[i] = "recovery" => ~risk[i]
=============================================================================
