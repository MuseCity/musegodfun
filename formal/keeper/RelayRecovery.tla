------------------------- MODULE RelayRecovery -------------------------
EXTENDS Naturals
\* No new manual quote via app.ts. One historical batch, one received unit.
VARIABLES status, kind, prior, destination, step, cancelled, received, burned
v == <<status,kind,prior,destination,step,cancelled,received,burned>>
Init == /\ kind \in {"approval","deposit"}
        /\ status = (IF kind = "approval" THEN "approval_pending" ELSE "deposit_pending")
        /\ prior = {} /\ destination = FALSE /\ step = "none" /\ cancelled = FALSE
        /\ received = 0 /\ burned = 0
Source(s) ==
  /\ status' = s /\ received' = 0 /\ burned' = 0
  /\ UNCHANGED <<kind,prior,destination,step,cancelled>>
Missing ==
  \/ (cancelled /\ Source("reorg"))
  \/ (kind # "none" /\ Source(IF "source" \in prior THEN "reorg"
                             ELSE IF kind = "deposit" THEN "deposit_pending" ELSE "approval_pending"))
  \/ (kind # "none" /\ Source("failed"))
CancelSource ==
  /\ kind # "none" /\ "source" \notin prior /\ kind' = "none" /\ cancelled' = TRUE
  /\ status' = "prepared" /\ UNCHANGED <<prior,destination,step,received,burned>>
NoDeposit == /\ kind # "deposit" /\ (Source("expired") \/ Source("prepared"))
Relay(r) ==
  /\ kind = "deposit" /\ ~destination
  /\ prior' = prior \cup {"source"} /\ destination' = (r = "success")
  /\ status' = IF r = "refund" THEN "refunded" ELSE "bridging"
  /\ received' = 0 /\ burned' = 0 /\ UNCHANGED <<kind,step,cancelled>>
VerifyDestination(r) ==
  /\ destination
  /\ IF r = "missing"
     THEN Source(IF "dest" \in prior THEN "reorg" ELSE "bridging")
     ELSE /\ prior' = prior \cup {"dest"} /\ received' = 1 /\ burned' = 0
          /\ status' = IF step = "pending" THEN (IF "burn" \in prior THEN "reorg" ELSE "burn_pending") ELSE "received"
          /\ UNCHANGED <<kind,step,destination,cancelled>>
PrepareBurn ==
  /\ status = "received" /\ step = "none" /\ step' = "ready"
  /\ UNCHANGED <<status,kind,prior,destination,cancelled,received,burned>>
Track ==
  /\ step = "ready" /\ step' = "pending" /\ status' = "burn_pending"
  /\ UNCHANGED <<kind,prior,destination,cancelled,received,burned>>
VerifyBurn(r) ==
  /\ step = "pending" /\ received = 1 /\ status \in {"burn_pending","reorg","burned","failed"}
  /\ status' = CASE r = "exact" -> "burned" [] r = "revert" -> "failed" [] OTHER -> "received"
  /\ burned' = IF r = "exact" THEN 1 ELSE 0
  /\ cancelled' = (cancelled \/ r = "cancel")
  /\ step' = IF r = "cancel" THEN "none" ELSE step
  /\ prior' = CASE r = "cancel" -> prior \ {"burn"} [] r = "exact" -> prior \cup {"burn"} [] OTHER -> prior
  /\ UNCHANGED <<kind,destination,received>>
Next == Missing \/ CancelSource \/ NoDeposit \/ PrepareBurn \/ Track
        \/ (\E r \in {"refund","waiting","success"} : Relay(r))
        \/ (\E r \in {"missing","exact"} : VerifyDestination(r))
        \/ (\E r \in {"exact","revert","cancel"} : VerifyBurn(r))
Spec == Init /\ [][Next]_v
BurnBound == burned <= received /\ (burned = 1 => status = "burned" /\ {"source","dest","burn"} \subseteq prior)
NoRefundAsBurn == status \in {"refunded","bridging","reorg","failed","expired"} => burned = 0
DestinationRequired == received = 1 => kind = "deposit" /\ destination /\ "dest" \in prior
=============================================================================
