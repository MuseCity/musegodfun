------------------------- MODULE Capacity -------------------------
EXTENDS Naturals, FiniteSets, Sequences
\* Two chains sharing one prepare budget. A key identifies one payload per chain.
Keys == {"base1","rh1","rh2"}
VARIABLES running, waiting, cached, recent, older, circuit, priority, normal, joined
v == <<running, waiting, cached, recent, older, circuit, priority, normal, joined>>
Init == /\ running = {} /\ waiting = <<>> /\ cached = {}
        /\ recent = 0 /\ older = 0 /\ circuit = FALSE /\ priority = 0 /\ normal = 0 /\ joined = {}
Queued == {waiting[i] : i \in DOMAIN waiting}
Join(k) == /\ k \in running \cup Queued /\ joined' = joined \cup {k}
           /\ UNCHANGED <<running,waiting,cached,recent,older,circuit,priority,normal>>
Admit(k,repeatId) ==
  /\ k \notin running \cup Queued /\ (~repeatId \/ k \notin cached)
  /\ IF Cardinality(running) = 1
     THEN /\ Len(waiting) < 2 /\ waiting' = Append(waiting,k) /\ UNCHANGED running
     ELSE /\ running' = {k} /\ UNCHANGED waiting
  /\ UNCHANGED <<cached,recent,older,circuit,priority,normal,joined>>
Timeout(i) ==
  /\ i \in DOMAIN waiting
  /\ waiting' = SubSeq(waiting,1,i-1) \o SubSeq(waiting,i+1,Len(waiting))
  /\ joined' = joined \ {waiting[i]}
  /\ UNCHANGED <<running,cached,recent,older,circuit,priority,normal>>
\* Collapse task completion into budget verdict + SDK result. 2/3 short, 3/4 long.
Finish(k,recovered,ok) ==
  LET allowed == ~circuit /\ recent < (IF recovered THEN 3 ELSE 2)
                 /\ recent + older < (IF recovered THEN 4 ELSE 3)
  IN /\ k \in running
     /\ running' = IF waiting = <<>> THEN {} ELSE {Head(waiting)}
     /\ waiting' = IF waiting = <<>> THEN <<>> ELSE Tail(waiting)
     /\ recent' = recent + (IF allowed THEN 1 ELSE 0)
     /\ normal' = normal + (IF allowed /\ ~recovered THEN 1 ELSE 0)
     /\ priority' = priority + (IF allowed /\ recovered THEN 1 ELSE 0)
     /\ joined' = joined \ {k}
     /\ cached' = IF allowed /\ ok THEN cached \cup {k} ELSE cached
     /\ UNCHANGED <<older,circuit>>
Rotate == /\ older' = recent /\ recent' = 0 /\ normal' = 0 /\ priority' = 0
          /\ cached' \in SUBSET cached
          /\ UNCHANGED <<running,waiting,circuit,joined>>
Next == Rotate \/ (circuit' = ~circuit /\ UNCHANGED <<running,waiting,cached,recent,older,priority,normal,joined>>)
        \/ (\E i \in DOMAIN waiting : Timeout(i))
        \/ \E k \in Keys : (\E hit \in BOOLEAN : Admit(k,hit)) \/ Join(k) \/ (\E r,o \in BOOLEAN : Finish(k,r,o))
Spec == Init /\ [][Next]_v
QueueSafe == /\ Cardinality(running) <= 1 /\ Cardinality(Queued) = Len(waiting)
             /\ running \cap Queued = {} /\ joined \subseteq running \cup Queued
             /\ (Len(waiting) > 0 => running # {})
BudgetSafe == recent = normal + priority /\ normal <= 2 /\ recent <= 3 /\ recent + older <= 4
=============================================================================
