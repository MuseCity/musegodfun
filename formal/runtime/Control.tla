------------------------- MODULE Control -------------------------
EXTENDS Naturals, FiniteSets
\* Two control writers. 0 = cold graph, 1 = disabled, 2 = enabled.
Ops == {"a","b"}
VARIABLES paused, rev, reads, applied, graph, display, request, decision, observed
v == <<paused,rev,reads,applied,graph,display,request,decision,observed>>
Init == /\ paused = TRUE /\ rev = 0 /\ reads = [o \in Ops |-> 3] /\ applied = {}
        /\ graph = 0 /\ display = "none" /\ request = 0 /\ decision = "none" /\ observed = 3
Status(o) == /\ reads' = [reads EXCEPT ![o] = rev]
             /\ UNCHANGED <<paused,rev,applied,graph,display,request,decision,observed>>
Update(o) == /\ o \notin applied /\ reads[o] = rev
             /\ paused' \in BOOLEAN /\ rev' = rev+1 /\ applied' = applied \cup {o}
             /\ UNCHANGED <<reads,graph,display,request,decision,observed>>
StartDisplay == /\ display = "none" /\ display' = "inflight"
                /\ UNCHANGED <<graph,paused,rev,reads,applied,request,decision,observed>>
Load(g,fresh) ==
  /\ (fresh \/ display # "none")
  /\ graph' = IF ~fresh /\ display = "superseded" THEN graph ELSE g
  /\ display' = IF ~fresh \/ display = "none" THEN "none" ELSE "superseded"
  /\ UNCHANGED <<paused,rev,reads,applied,request,decision,observed>>
Begin ==
  /\ request = 0 /\ graph # 0 /\ request' = graph /\ decision' = "pending"
  /\ UNCHANGED <<paused,rev,reads,applied,graph,display,observed>>
ReadControl(ok) ==
  /\ request # 0 /\ request' = 0
  /\ decision' = IF ~ok \/ paused \/ request = 1 THEN "block" ELSE "allow"
  /\ observed' = IF ok THEN rev ELSE 3
  /\ UNCHANGED <<graph,display,paused,rev,reads,applied>>
Next == StartDisplay \/ Begin \/ (\E o \in Ops : Status(o) \/ Update(o))
        \/ (\E ok \in BOOLEAN : ReadControl(ok) \/ (\E g \in 1..2 : Load(g,ok)))
Spec == Init /\ [][Next]_v
CAS == rev = Cardinality(applied) /\ \A o \in Ops : reads[o] = 3 \/ reads[o] <= rev
NoCachedAuthority == decision = "allow" => (observed <= rev /\ (observed = rev => ~paused))
DoNotClobber == [][(display = "superseded" /\ display' = "none") => graph' = graph]_v
=============================================================================
