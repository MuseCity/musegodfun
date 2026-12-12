----------------------------- MODULE LaunchQueue -----------------------------
EXTENDS FiniteSets, Naturals

\* One stored plan. A and B compete for one sender nonce and one address.
\* The observed canonical receipt has at least two confirmations.
Hashes == {"A", "B"}
None == "-"
VARIABLES row, token, canonical, result, finalized, deferred
vars == <<row, token, canonical, result, finalized, deferred>>

Init ==
    /\ row = [h \in Hashes |-> "absent"]
    /\ token = None /\ canonical = None /\ result = "unknown"
    /\ finalized = None /\ deferred = {}

Active(h) == row[h] \in {"pending", "confirmed"} /\ finalized # h
Due(h) == Active(h) /\ h \notin deferred

\* Same-hash retries do not reset status. Track is also the prefix of a
\* direct register request that has not been seen before.
Track(h) ==
    /\ row[h] = "absent"
    /\ row' = [row EXCEPT ![h] = "pending"]
    /\ UNCHANGED <<token, canonical, result, finalized, deferred>>

Observe(h, r) ==
    /\ finalized = None /\ row[h] # "absent"
    /\ canonical' = h /\ result' = r
    /\ UNCHANGED <<row, token, finalized, deferred>>

LoseReceipt ==
    /\ finalized = None /\ canonical # None
    \* No receipt, with or without proof of a different block at the
    \* incumbent's height. RPC uncertainty cannot justify a reset.
    /\ canonical' = None /\ result' \in {"unknown","orphan"}
    /\ UNCHANGED <<row, token, finalized, deferred>>

\* One catalog + queue commit. A direct call that sees a different
\* incumbent first needs UndoOrphan; a failed write changes neither.
Register(h) ==
    /\ canonical = h /\ result = "success" /\ row[h] # "absent"
    /\ token \in {None,h} /\ token' = h
    /\ row' = [k \in Hashes |-> IF k = h THEN "confirmed"
                 ELSE IF row[k] = "pending" THEN "replaced" ELSE row[k]]
    /\ UNCHANGED <<canonical, result, finalized, deferred>>

\* A due background check, or a direct client with fresh evidence, can
\* reopen a plan. Only a changed block and a matching anchor permit it.
UndoOrphan(h) ==
    /\ Active(h) /\ row[h] = "confirmed" /\ token = h
    /\ Due(h) \/ (canonical # h /\ result = "success")
    /\ result # "unknown" /\ (canonical # h \/ result # "success")
    /\ row' = [k \in Hashes |-> IF k = h \/ row[k] = "replaced" THEN "pending" ELSE row[k]]
    /\ token' = None /\ deferred' = {k \in deferred : k # h /\ row[k] # "replaced"}
    /\ UNCHANGED <<canonical, result, finalized>>

ConfirmedRevert(h) ==
    /\ Due(h) /\ row[h] = "pending" /\ canonical = h /\ result = "reverted"
    /\ row' = [row EXCEPT ![h] = "failed"]
    /\ UNCHANGED <<token, canonical, result, finalized, deferred>>

Finality(h) ==
    /\ Due(h) /\ row[h] = "confirmed" /\ token = h
    /\ canonical = h /\ result = "success"
    /\ finalized' = h
    /\ UNCHANGED <<row, token, canonical, result, deferred>>

Defer(h) ==
    /\ Due(h)
    /\ deferred' = deferred \cup {h}
    /\ UNCHANGED <<row, token, canonical, result, finalized>>

Retry(h) ==
    /\ h \in deferred /\ deferred' = deferred \ {h}
    /\ UNCHANGED <<row, token, canonical, result, finalized>>

Next ==
    \/ LoseReceipt
    \/ \E h \in Hashes :
       \/ Track(h) \/ Register(h) \/ UndoOrphan(h)
       \/ ConfirmedRevert(h) \/ Finality(h) \/ Defer(h) \/ Retry(h)
       \/ \E r \in {"success", "reverted"} : Observe(h,r)
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ row \in [Hashes -> {"absent","pending","confirmed","failed","replaced"}]
    /\ {token, canonical} \subseteq Hashes \cup {None}
    /\ result \in {"unknown","success","reverted","orphan"}
    /\ deferred \subseteq Hashes /\ finalized \in Hashes \cup {None}

SingleConfirmation == Cardinality({h \in Hashes : row[h] = "confirmed"}) <= 1
FinalityAnchored ==
    finalized # None => (token = finalized /\ canonical = token /\
                  row[token] = "confirmed" /\ result = "success")
CanonicalReplacementTracked ==
    \A h \in Hashes :
        (canonical = h /\ result = "success" /\ token = None /\
         row[h] \notin {"absent","failed"}) => Active(h)
ConfirmedHasMatchingToken ==
    \A h \in Hashes : row[h] = "confirmed" => token = h
CatalogIsAnchored ==
    \A h \in Hashes : token = h => row[h] = "confirmed"
DisplacedWake ==
    [][ (token # None /\ token' = None) =>
        (\A h \in Hashes : row[h] = "replaced" => (row'[h] = "pending" /\ h \notin deferred')) ]_vars
=============================================================================
