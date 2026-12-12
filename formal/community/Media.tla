------------------------- MODULE Media -------------------------
EXTENDS Naturals
\* One digest, two leases, one quota window. Reserve charges global first in SQLite.
VARIABLES current, state, pending, quota, shared, keyCount, pin, phase, readyBy
v == <<current,state,pending,quota,shared,keyCount,pin,phase,readyBy>>
Init == /\ current = 0 /\ state = "empty" /\ pending = {}
        /\ quota = 0 /\ shared = 0 /\ keyCount = 0 /\ pin = FALSE /\ phase = "idle" /\ readyBy = 0
Reserve ==
  /\ phase = "idle" /\ state \in {"empty","expired","failed"} /\ current < 2 /\ shared < 2
  /\ shared' = shared+1 /\ phase' = "reserving"
  /\ UNCHANGED <<current,state,pending,quota,keyCount,pin,readyBy>>
LocalCommit ==
  /\ phase = "reserving" /\ phase' = "idle" /\ current' = current+1
  /\ state' = "pending" /\ pending' = pending \cup {current+1}
  /\ quota' = quota+1 /\ keyCount' = keyCount+1 /\ UNCHANGED <<shared,pin,readyBy>>
Expire == /\ phase = "idle" /\ state = "pending" /\ state' = "expired"
          /\ UNCHANGED <<current,pending,quota,shared,keyCount,pin,phase,readyBy>>
Finish(i,outcome) ==
  LET match == i = current /\ state \in {"pending","expired"}
      refund == match /\ outcome = "refused"
      success == match /\ state = "pending" /\ outcome = "authorized"
  IN /\ phase = "idle" /\ i \in pending /\ pending' = pending \ {i}
     /\ phase' = IF refund THEN "refunding" ELSE "idle"
     /\ quota' = IF refund THEN quota-1 ELSE quota
     /\ state' = IF success THEN "ready" ELSE IF match THEN "failed" ELSE state
     /\ pin' = (pin \/ outcome \in {"authorized","revoked"})
     /\ readyBy' = IF success THEN i ELSE readyBy
     /\ UNCHANGED <<current,shared,keyCount>>
Refund == /\ phase = "refunding" /\ phase' = "idle" /\ shared' = shared-1
          /\ UNCHANGED <<current,state,pending,quota,keyCount,pin,readyBy>>
Crash == /\ phase # "idle" /\ phase' = "idle"
         /\ UNCHANGED <<current,state,pending,quota,shared,keyCount,pin,readyBy>>
Next == Reserve \/ LocalCommit \/ Expire \/ Refund \/ Crash
        \/ (\E i \in pending, o \in {"authorized","revoked","refused","failure"} : Finish(i,o))
        \/ (phase = "idle" /\ pending = {} /\ (state = "ready" \/ shared = 2 \/ current = 2) /\ UNCHANGED v)
Spec == Init /\ [][Next]_v
Conservative == quota \in 0..shared /\ shared <= 2 /\ quota <= keyCount /\ keyCount = current
LeaseBound == state = "ready" => (readyBy = current /\ pin /\ current \notin pending /\ quota > 0)
=============================================================================
