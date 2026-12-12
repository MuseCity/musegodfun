----------------------------- MODULE ClientRecovery -----------------------------
EXTENDS Naturals

\* TransactionHistory.checkHistoryTransaction plus recoverMusegodTransaction.
\* Follow a single check, distinguishing an original and a replacement.
Kinds == {"launch","claim","payment","muse","buyback","other"}
Statuses == {"pending","success","failed","cancelled","replaced"}
Phases == {"due","backoff","track","lookup","scan","inspect","verify","register","done"}
VARIABLES kind, phase, status, replacement, seenNonce, receipt, registered, proof
vars == <<kind,phase,status,replacement,seenNonce,receipt,registered,proof>>
row == <<kind,status,replacement,seenNonce,registered>>
Init ==
    /\ kind \in Kinds /\ phase = "due"
    /\ status \in IF kind \in {"payment","claim","buyback"} THEN {"pending","cancelled","replaced"} ELSE {"pending"}
    /\ replacement = (status # "pending") /\ seenNonce \in BOOLEAN
    /\ receipt = "none" /\ registered = FALSE /\ proof = "none"

Start ==
    /\ phase \in {"due","backoff"}
    /\ phase' = IF kind = "buyback" THEN "track" ELSE "lookup"
    /\ UNCHANGED <<row,receipt,proof>>

Track ==
    /\ phase = "track" /\ registered' = TRUE
    /\ phase' = IF replacement THEN "done" ELSE "lookup"
    /\ UNCHANGED <<kind,status,replacement,seenNonce,receipt,proof>>

\* Transient RPC failure, not enough confirmations, missing replacement
\* identity, or a changed canonical block. No positive outcome inferred.
Wait ==
    /\ phase \in {"track","lookup","scan","inspect","verify"}
    /\ phase' = "backoff" /\ receipt' = "none"
    /\ UNCHANGED <<row,proof>>

Scan ==
    /\ kind = "muse" /\ phase = "lookup" /\ seenNonce
    /\ phase' = "scan" /\ UNCHANGED <<row,receipt,proof>>

ReadNonce ==
    /\ phase = "lookup" /\ kind \in {"payment","claim","muse"}
    /\ seenNonce' = TRUE
    /\ UNCHANGED <<kind,phase,status,replacement,registered,receipt,proof>>

Canonical ==
    /\ phase \in {"lookup","scan"} /\ phase' = "inspect"
    /\ receipt' \in {"success","failed"}
    /\ UNCHANGED <<row,proof>>

Inspect ==
    /\ phase = "inspect"
    /\ IF kind \in {"payment","claim"}
       THEN /\ (~replacement \/ seenNonce) /\ phase' = "verify" /\ status' = status
       ELSE /\ status' = receipt
            /\ phase' = IF kind = "launch" /\ receipt = "success" THEN "register" ELSE "done"
    /\ UNCHANGED <<kind,replacement,seenNonce,registered,receipt,proof>>

OtherCall ==
    /\ phase = "inspect" /\ replacement /\ seenNonce /\ kind \in {"payment","claim"}
    /\ registered' = TRUE /\ proof' = "differentCall" /\ phase' = "done"
    /\ UNCHANGED <<kind,replacement,seenNonce,receipt,status>>

\* Stable same-nonce match with another hash. Save the secondary row
\* before linking the original. Its receipt need not have succeeded.
FoundAlternative ==
    /\ kind = "muse" /\ phase = "scan"
    /\ proof' = "linked" /\ status' \in {"replaced","cancelled"}
    /\ phase' = "done" /\ replacement' = TRUE
    /\ UNCHANGED <<kind,seenNonce,registered,receipt>>

Verify ==
    /\ phase = "verify" /\ status' = IF replacement THEN status ELSE receipt
    /\ proof' = IF kind = "claim" THEN "claimCheck" ELSE "paymentCheck"
    /\ registered' = TRUE /\ phase' = "done"
    /\ UNCHANGED <<kind,replacement,seenNonce,receipt>>

Register ==
    /\ phase = "register" /\ phase' = "done" /\ registered' = TRUE
    /\ UNCHANGED <<kind,replacement,seenNonce,status,receipt,proof>>

Next ==
    \/ Start \/ Track \/ Wait \/ Scan \/ ReadNonce \/ Canonical \/ Inspect
    \/ OtherCall \/ FoundAlternative \/ Verify \/ Register
    \/ (phase \in {"done","register"} /\ UNCHANGED vars)

TypeOK ==
    /\ kind \in Kinds /\ phase \in Phases /\ status \in Statuses
    /\ replacement \in BOOLEAN /\ seenNonce \in BOOLEAN /\ registered \in BOOLEAN
    /\ receipt \in {"none","success","failed"}
    /\ proof \in {"none","claimCheck","paymentCheck","differentCall","linked"}
DurableSuccess == status = "success" => receipt = "success"
NoIdentityGuess == proof # "none" /\ replacement => seenNonce
NoPrematureRegistration ==
    /\ (kind = "launch" /\ registered => status = "success")
    /\ (kind = "claim" /\ registered => proof \in {"claimCheck","differentCall"})
    /\ (kind = "payment" /\ registered => proof \in {"paymentCheck","differentCall"})
=============================================================================
