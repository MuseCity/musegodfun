----------------------------- MODULE ClientHistory -----------------------------
EXTENDS Naturals

\* src/lib/transactions.ts. One distinct key per tab, ordered by (at,key).
\* Key 0 is already settled. Reduce the settled history limit from 200 to 1.
Tabs == 1..2
Keys == {0} \cup Tabs
VARIABLES pc, rows, prune
vars == <<pc, rows, prune>>

Init ==
    /\ pc = [t \in Tabs |-> "idle"]
    /\ rows = {0}
    /\ prune = [t \in Tabs |-> {}]

Prepare(t) ==
    /\ pc[t] = "idle"
    /\ pc' = [pc EXCEPT ![t] = "writing"]
    /\ UNCHANGED <<rows, prune>>

Save(t) ==
    /\ pc[t] = "writing"
    /\ rows' = rows \cup {t}
    /\ pc' = [pc EXCEPT ![t] = "pending"]
    /\ UNCHANGED prune

\* A successful launch still needs registration. Each transition overwrites
\* only its own key. Neither probe nor other tabs can rewrite this row.
Advance(t, before, after) ==
    /\ pc[t] = before /\ t \in rows
    /\ pc' = [pc EXCEPT ![t] = after]
    /\ UNCHANGED <<rows, prune>>

Settled == {0} \cup {t \in Tabs : pc[t] \in {"registered", "cleaning", "done"}}
Obsolete == {k \in rows \cap Settled : \E newer \in rows \cap Settled : k < newer}

Scan(t) ==
    /\ pc[t] = "registered"
    /\ prune' = [prune EXCEPT ![t] = Obsolete]
    /\ pc' = [pc EXCEPT ![t] = "cleaning"]
    /\ UNCHANGED rows

Remove(t, key) ==
    /\ pc[t] = "cleaning" /\ key \in prune[t]
    /\ rows' = IF key \in Settled THEN rows \ {key} ELSE rows
    /\ prune' = [prune EXCEPT ![t] = @ \ {key}]
    /\ UNCHANGED pc

Finish(t) ==
    /\ pc[t] = "cleaning" /\ prune[t] = {}
    /\ pc' = [pc EXCEPT ![t] = "done"]
    /\ UNCHANGED <<rows, prune>>

Done == \A t \in Tabs : pc[t] = "done"
Next ==
    \/ \E t \in Tabs :
        \/ Prepare(t) \/ Save(t)
        \/ Advance(t, "pending", "unregistered")
        \/ Advance(t, "unregistered", "registered")
        \/ Scan(t) \/ (\E k \in Keys : Remove(t, k)) \/ Finish(t)
    \/ Done /\ UNCHANGED vars

TypeOK ==
    /\ pc \in [Tabs -> {"idle", "writing", "pending", "unregistered", "registered", "cleaning", "done"}]
    /\ rows \subseteq Keys /\ prune \in [Tabs -> SUBSET Keys]
NoLostPending == {t \in Tabs : pc[t] = "pending"} \subseteq rows
NoLostUnregistered == {t \in Tabs : pc[t] = "unregistered"} \subseteq rows
NoFabricatedRows == \A t \in rows \cap Tabs : pc[t] \notin {"idle", "writing"}
KeepNewest == \A k \in Settled : (\A other \in Settled : other <= k) => k \in rows
CleanupComplete == Done => rows = {2}
=============================================================================
