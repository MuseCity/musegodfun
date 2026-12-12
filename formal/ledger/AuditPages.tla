----------------------------- MODULE AuditPages ------------------------------
EXTENDS Naturals, FiniteSets, Sequences

\* Stable order of two economic IDs and one internal metadata ID.
\* Dense indices preserve order even if database sequences have gaps.
Public == {1,2}
Audit == 3
Keys == Public \cup {Audit}
First == 4
VARIABLES rows, value, expected, result, before, baseline, seen, count
store == <<rows, value>>
scan == <<before, baseline, seen, count>>
vars == <<store, expected, result, scan>>

Init ==
    /\ rows = <<>> /\ value = [id \in Keys |-> 0]
    /\ expected = 0 /\ result = "initial"
    /\ before = First /\ baseline = {} /\ seen = {} /\ count = 0

Upsert(id, payload) ==
    /\ rows' = IF value[id] = 0 THEN Append(rows,id) ELSE rows
    /\ value' = [value EXCEPT ![id] = payload]
Save(id, payload) ==
    /\ id \in Public /\ Upsert(id,payload)
    /\ result' = "save" /\ UNCHANGED <<expected, scan>>
ReadAudit ==
    /\ expected' = value[Audit] /\ result' = "read"
    /\ UNCHANGED <<store, scan>>
\* A competing client can compare its own fresh payload before our CAS.
AuditCAS(payload, competing) ==
    /\ IF competing \/ value[Audit] = expected
       THEN /\ Upsert(Audit,payload)
            /\ result' = IF competing THEN "competing" ELSE "accepted"
       ELSE /\ UNCHANGED store /\ result' = "rejected"
    /\ UNCHANGED <<expected, scan>>

PublicKeys == {id \in Public : value[id] # 0}
Page(limit) ==
    LET top == IF before = First THEN Len(rows) ELSE before - 1
        tail == IF top >= limit THEN top + 1 - limit ELSE 1
        raw == {rows[i] : i \in tail..top}
        page == raw \cap Public
    IN  /\ before > 0
        /\ baseline' = IF before = First THEN PublicKeys ELSE baseline
        /\ seen' = seen \cup page /\ count' = count + Cardinality(page)
        \* Cursor comes from the last raw row even for a filtered-empty page.
        /\ before' = IF Cardinality(raw) = limit THEN tail ELSE 0
        /\ result' = "page" /\ UNCHANGED <<store, expected>>
ReadPage == \E limit \in 1..2 : Page(limit)
Next == ReadPage \/ ReadAudit
        \/ (\E id \in Public, p \in 1..2 : Save(id,p))
        \/ (\E p \in 1..2, f \in BOOLEAN : AuditCAS(p,f))
Spec == Init /\ [][Next]_vars /\ WF_vars(ReadPage)

CompleteOnce ==
    /\ Len(rows) = Cardinality({id \in Keys : value[id] # 0})
    /\ seen \subseteq baseline /\ baseline \subseteq Public
    /\ Cardinality(seen) = count /\ (before = 0 => seen = baseline)
    /\ \A i,j \in DOMAIN rows : rows[i] = rows[j] => i = j
StableWrites ==
    [][ /\ (result' = "rejected" => UNCHANGED store)
        /\ (result' = "accepted" => expected = value[Audit])
        /\ (result' \in {"accepted","competing"} =>
             \A id \in Public : value'[id] = value[id])
        /\ (before # before' => before' < before)
        /\ \A i \in DOMAIN rows : rows'[i] = rows[i] ]_vars
Terminates == <>(before = 0)
=============================================================================
