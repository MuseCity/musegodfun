-------------------------- MODULE LaunchEvidence -----------------------------
EXTENDS Naturals

\* One tx, one catalog address; queue replacement is in LaunchQueue.
\* Foreign = a different NFT creator has a plan under this calldata id.
Plans == {"missing","saved","restored","attested","foreign"}
Statuses == {"absent","unverified","verified"}
Phases == {"idle","receipt","policy","anchor","execution","accounting",
           "persist","protect","enqueue","save","upgrade"}
VARIABLES plan, protected, queued, provenance, phase, signature, confirmed
state == <<plan,protected,queued,provenance,confirmed>>
vars == <<state,phase,signature>>
Init ==
    /\ plan \in {"missing","saved","foreign"}
    /\ protected = FALSE /\ queued = FALSE /\ provenance = "absent"
    /\ confirmed = FALSE /\ phase = "idle" /\ signature = FALSE

\* A valid platform MAC can be supplied or retained from the stored
\* backup. A saved server preview takes precedence over all backups.
Register(mac) ==
    /\ phase = "idle" /\ phase' = "receipt"
    /\ signature' = (mac \/ plan = "attested")
    /\ UNCHANGED state

\* Positive evidence predicates are abstract equalities. Rejection,
\* capacity refusal or interruption at any stage is RetryLater.
Advance(before,after) ==
    /\ phase = before /\ phase' = after
    /\ UNCHANGED <<state,signature>>

CheckReceipt == Advance("receipt",IF plan = "saved" THEN "execution" ELSE "policy")
CheckRegistryAndEncoding == Advance("policy","anchor")
CheckAnchorAndGuard == Advance("anchor","execution")

VerifyPrepared ==
    /\ phase = "execution" /\ phase' = "accounting"
    /\ queued' = (queued \/ plan = "saved")
    /\ UNCHANGED <<plan,protected,provenance,signature,confirmed>>

CheckPoolAccountingAndLock ==
    Advance("accounting",IF plan \in {"saved","foreign"} THEN "save" ELSE "persist")

PersistRecovery ==
    /\ phase = "persist" /\ phase' = "protect"
    /\ plan' = IF signature THEN "attested" ELSE IF plan = "missing" THEN "restored" ELSE plan
    /\ UNCHANGED <<protected,queued,provenance,signature,confirmed>>

ProtectRecovery ==
    /\ phase = "protect" /\ phase' = "enqueue" /\ protected' = TRUE
    /\ UNCHANGED <<plan,queued,provenance,signature,confirmed>>

TrackRecovery ==
    /\ phase = "enqueue" /\ phase' = "save" /\ queued' = TRUE
    /\ UNCHANGED <<plan,protected,provenance,signature,confirmed>>

Trusted == plan = "saved" \/ signature
Commit ==
    /\ phase = "save" /\ phase' = "upgrade"
    /\ provenance' = IF provenance # "absent" THEN provenance
                     ELSE IF Trusted THEN "verified" ELSE "unverified"
    /\ confirmed' = queued
    /\ UNCHANGED <<plan,protected,queued,signature>>

\* An interrupted upgrade may leave the original provenance but never a partial confirmation.
Upgrade ==
    /\ phase = "upgrade" /\ phase' = "idle"
    /\ provenance' = IF Trusted THEN "verified" ELSE provenance
    /\ signature' = FALSE
    /\ UNCHANGED <<plan,protected,queued,confirmed>>

RetryLater ==
    /\ phase # "idle" /\ phase' = "idle" /\ signature' = FALSE
    /\ UNCHANGED state

PruneOldPlan ==
    /\ phase = "idle" /\ ~queued /\ ~protected /\ plan \in {"saved","restored","attested"}
    /\ plan' = "missing"
    /\ UNCHANGED <<protected,queued,provenance,phase,signature,confirmed>>

Next ==
    \/ \E mac \in BOOLEAN : Register(mac)
    \/ CheckReceipt \/ CheckRegistryAndEncoding \/ CheckAnchorAndGuard
    \/ VerifyPrepared \/ CheckPoolAccountingAndLock
    \/ PersistRecovery \/ ProtectRecovery \/ TrackRecovery
    \/ Commit \/ Upgrade \/ RetryLater \/ PruneOldPlan
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ plan \in Plans /\ phase \in Phases /\ provenance \in Statuses
    /\ {protected,queued,signature,confirmed} \subseteq BOOLEAN
RecordingOrder ==
    /\ queued => plan \in {"saved","restored","attested"}
    /\ (queued /\ plan # "saved") => protected
    /\ confirmed => (queued /\ provenance # "absent")
    /\ plan = "foreign" => (~queued /\ ~protected)
    /\ (provenance # "absent" /\ plan # "foreign") => confirmed
ProvenanceMonotone ==
    [][ /\ provenance = "verified" => provenance' = "verified"
        /\ (provenance # "verified" /\ provenance' = "verified") =>
           (phase \in {"save","upgrade"} /\ Trusted) ]_vars
=============================================================================
