----------------------------- MODULE ClientSigner -----------------------------
EXTENDS Naturals

\* One frozen request per signer. Two tabs compete for the same
\* submission key. Each profile/posts call uses its own single-use signer.
Tabs == {1, 2}
Stages == {"idle", "check", "sent", "retry", "late", "accepted", "refused", "unknown"}
VARIABLES kind, pc, lease, marker, processed, retried
vars == <<kind, pc, lease, marker, processed, retried>>
Recorded == kind = "launch"
Typed == kind \in {"profile", "posts"}

Init ==
    /\ kind \in {"launch", "transaction", "profile", "posts"}
    /\ pc = [t \in Tabs |-> "idle"]
    /\ lease = 0 /\ marker = 0
    /\ processed = [t \in Tabs |-> 0] /\ retried = {}

Start(t) ==
    /\ pc[t] = "idle" /\ (Recorded => lease = 0 /\ marker = 0)
    /\ pc' = [pc EXCEPT ![t] = "check"]
    /\ lease' = IF Recorded THEN t ELSE 0
    /\ UNCHANGED <<kind, marker, processed, retried>>

DropLease == lease # 0 /\ lease' = 0 /\ UNCHANGED <<kind, pc, marker, processed, retried>>

\* Successful validate + beforeSend. Snapshot/guard/config, same provider,
\* RPC and account, lock renewal, timeout and marker write must succeed.
Forward(t) ==
    /\ pc[t] \in {"check", "retry"} /\ (Recorded => lease = t)
    /\ pc' = [pc EXCEPT ![t] = "sent"]
    /\ marker' = IF Recorded THEN t ELSE marker
    /\ retried' = IF pc[t] = "retry" THEN retried \cup {t} ELSE retried
    /\ UNCHANGED <<kind, lease, processed>>

Timeout(t) ==
    /\ Recorded /\ pc[t] = "sent"
    /\ pc' = [pc EXCEPT ![t] = "late"]
    /\ lease' = IF lease = t THEN 0 ELSE lease
    /\ UNCHANGED <<kind, marker, processed, retried>>

Unprocessed(t) ==
    /\ pc[t] = "sent" /\ ~Typed
    /\ pc' = [pc EXCEPT ![t] = "retry"]
    /\ UNCHANGED <<kind, lease, marker, processed, retried>>

Settle(t, result) ==
    /\ (pc[t] \in {"sent", "late"} \/ (pc[t] \in {"check", "retry"} /\ result = "refused"))
    /\ pc' = [pc EXCEPT ![t] = result]
    /\ lease' = IF lease = t THEN 0 ELSE lease
    /\ marker' = IF marker = t /\ result = "refused" THEN 0 ELSE marker
    /\ processed' = IF result = "refused" THEN processed ELSE [processed EXCEPT ![t] = @ + 1]
    /\ UNCHANGED <<kind, retried>>

Finished == \A t \in Tabs : pc[t] \in {"accepted", "refused", "unknown"}
                            \/ (pc[t] = "idle" /\ marker # 0)
Next ==
    \/ \E t \in Tabs : Start(t) \/ Forward(t) \/ Timeout(t) \/ Unprocessed(t)
                       \/ (\E r \in {"accepted", "refused", "unknown"} : Settle(t,r))
    \/ DropLease
    \/ (Finished /\ UNCHANGED vars)

TypeOK ==
    /\ kind \in {"launch", "transaction", "profile", "posts"}
    /\ pc \in [Tabs -> Stages] /\ lease \in 0..2 /\ marker \in 0..2
    /\ processed \in [Tabs -> 0..1] /\ retried \subseteq Tabs
Exclusive ==
    Recorded => ~(pc[1] \in {"sent", "late"} /\ pc[2] \in {"sent", "late"})
PotentiallyProcessedOnce == Recorded => processed[1] + processed[2] <= 1
NoSendWithoutMarker ==
    Recorded => \A t \in Tabs : pc[t] \in {"sent","late","accepted","unknown"} => marker = t
RetryOnlyWhenUnprocessed == Typed => retried = {} /\ (\A t \in Tabs : pc[t] # "retry")
=============================================================================
