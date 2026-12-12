------------------------- MODULE RobinhoodJournal -------------------------
EXTENDS Naturals
\* One task, two distinct nonces. A new process always reconciles a prior public hash.
VARIABLES pc, saved, nonce, sent, resolved, outcome, failed, durable
v == <<pc,saved,nonce,sent,resolved,outcome,failed,durable>>
Init == /\ pc = "ready" /\ saved = "empty" /\ nonce = 0 /\ sent = {}
        /\ resolved = {} /\ failed = {} /\ durable = {} /\ outcome = "none"
Step(s) == /\ pc' = s /\ UNCHANGED <<saved,nonce,sent,resolved,outcome,failed,durable>>
Sign ==
  /\ pc = "ready" /\ nonce < 2 /\ nonce' = nonce+1 /\ pc' = "signed"
  /\ UNCHANGED <<saved,sent,resolved,outcome,failed,durable>>
Journal ==
  /\ pc = "signed" /\ pc' = "pending" /\ saved' = "signed" /\ durable' = durable \cup {nonce}
  /\ UNCHANGED <<nonce,sent,resolved,outcome,failed>>
Broadcast ==
  /\ pc = "pending" /\ sent' = sent \cup {nonce} /\ pc' \in {"sent","stopped"}
  /\ UNCHANGED <<saved,nonce,resolved,outcome,failed,durable>>
Remember ==
  /\ pc = "sent" /\ saved' = "broadcast" /\ pc' = "reconcile"
  /\ UNCHANGED <<nonce,sent,resolved,outcome,failed,durable>>
Restart ==
  /\ pc = "stopped"
  /\ pc' = IF saved = "empty" THEN "ready" ELSE "reconcile"
  /\ nonce' = IF nonce \notin durable THEN nonce-1 ELSE nonce
  /\ UNCHANGED <<saved,sent,resolved,outcome,failed,durable>>
Observe ==
  /\ pc = "reconcile" /\ nonce \in sent /\ pc' = "record"
  /\ outcome' \in {"confirmed","reverted"}
  /\ UNCHANGED <<nonce,saved,sent,resolved,failed,durable>>
Budget ==
  /\ pc = "record" /\ pc' = "commit"
  /\ failed' = IF outcome = "reverted" THEN failed \cup {nonce} ELSE failed \ {nonce}
  /\ UNCHANGED <<saved,nonce,sent,resolved,outcome,durable>>
Commit ==
  /\ pc = "commit" /\ saved' = outcome /\ pc' = "ready" /\ resolved' = resolved \cup {nonce}
  /\ UNCHANGED <<nonce,sent,outcome,failed,durable>>
Stop == /\ pc \in {"signed","pending","sent","record","commit","reconcile"} /\ Step("stopped")
Next == Sign \/ Journal \/ Broadcast \/ Remember \/ Restart \/ Observe \/ Budget \/ Commit \/ Stop
        \/ (pc = "ready" /\ nonce > 0 /\ Step("reconcile"))
        \/ (pc = "ready" /\ nonce = 2 /\ UNCHANGED v)
Spec == Init /\ [][Next]_v
JournalFirst == sent \subseteq durable /\ failed \subseteq sent
Serial == nonce = 2 => 1 \in resolved
ResolvedOnly == pc = "ready" => (sent = resolved /\ resolved = durable)
GasFirst == (pc = "ready" /\ saved = "reverted") => nonce \in failed
=============================================================================
