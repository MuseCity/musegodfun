----------------------------- MODULE ClientFee -----------------------------
EXTENDS Naturals

\* Wallet-scoped NFT launch fee, send-record.ts & use-launch-fee.ts.
\* last names the decision evidence, not an RPC response cached forever.
VARIABLES state, nonce, last, slow, hidden
vars == <<state, nonce, last, slow, hidden>>
Open == state \in {"sending","pending"}
Init ==
    /\ state = "none" /\ nonce = "none" /\ last = "none" /\ slow = 0 /\ hidden = FALSE

BeforeSend ==
    /\ state = "none" /\ state' = "authorizing" /\ nonce' = "predicted"
    /\ last' = "none" /\ slow' = 0 /\ UNCHANGED hidden

WalletResult ==
    /\ state = "authorizing" /\ state' \in {"pending","sending","none"}
    /\ last' = IF state' = "none" THEN "refused" ELSE "none"
    /\ nonce' = IF state' = "none" THEN "none" ELSE nonce
    /\ UNCHANGED <<slow, hidden>>

ObserveNonce ==
    /\ state = "pending" /\ nonce' = "seen" /\ UNCHANGED <<state,last,slow,hidden>>

Poll(answer) ==
    /\ Open /\ ~hidden
    /\ (answer = "unknown" => state = "sending")
    /\ (answer = "differentNonceTx" => nonce = "seen")
    /\ (answer = "replacement" => state = "pending")
    /\ last' = answer
    /\ state' = CASE answer = "confirmed" -> "paid"
                  [] answer \in {"reverted","replacement","differentNonceTx"} -> "none"
                  [] OTHER -> state
    /\ nonce' = IF state' \in {"none","paid"} THEN "none" ELSE nonce
    /\ slow' = IF answer \in {"unknown","error"} THEN IF slow < 3 THEN slow + 1 ELSE 3 ELSE 0
    /\ UNCHANGED hidden

Release ==
    /\ ((state = "sending" /\ last = "unknown") \/ state = "paid")
    /\ last' = IF state = "paid" THEN "spentOrDiscarded" ELSE "explicit"
    /\ state' = "none" /\ nonce' = "none" /\ slow' = 0 /\ UNCHANGED hidden

Visibility == hidden' = ~hidden /\ UNCHANGED <<state,nonce,last,slow>>
Next ==
    \/ BeforeSend \/ WalletResult \/ ObserveNonce \/ Release \/ Visibility
    \/ \E answer \in {"waiting","error","unknown","confirmed","reverted","replacement","differentNonceTx"} : Poll(answer)

TypeOK ==
    /\ state \in {"none","authorizing","sending","pending","paid"}
    /\ nonce \in {"none","predicted","seen"} /\ slow \in 0..3 /\ hidden \in BOOLEAN
    /\ last \in {"none","refused","waiting","error","unknown","confirmed","reverted",
                 "replacement","differentNonceTx","explicit","spentOrDiscarded"}
KnownHashProtected == state = "pending" => last \notin {"explicit","unknown"}
RequiresStableEvidence == state = "paid" => last = "confirmed"
ManualRelease == [][last' = "explicit" /\ last # "explicit" =>
                         state = "sending" /\ last = "unknown" /\ state' = "none"]_vars
KeepPending == [][state = "pending" /\ state' = "none" =>
                       last' \in {"reverted","replacement","differentNonceTx"}]_vars
=============================================================================
