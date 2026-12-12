----------------------------- MODULE ClientCommands -----------------------------
EXTENDS Naturals

\* One command instance, validated wallet scope. Covers callbacks into
\* WalletProvider. Chain and API checks are external predicates.
Direct == {"claim","sync","forward","forward_source","release_unpriced","burn"}
Quoted == {"convert","execute"}
Rewards == {"tradeFee","lpFee","vested"}
Commands == Direct \cup Quoted \cup Rewards
VARIABLES cmd, phase, preview, unresolved, eligible, mined
vars == <<cmd,phase,preview,unresolved,eligible,mined>>

Init ==
    /\ cmd \in Commands /\ phase = "load" /\ preview = "none"
    /\ unresolved \in IF cmd = "vested" THEN BOOLEAN ELSE {FALSE}
    /\ eligible = FALSE /\ mined = FALSE

Read ==
    /\ phase \in {"load","ready","review"}
    /\ eligible' \in BOOLEAN
    /\ phase' = IF phase = "load" THEN "ready" ELSE phase
    /\ UNCHANGED <<cmd,preview,unresolved,mined>>

ResolveOld ==
    /\ phase = "ready" /\ unresolved /\ unresolved' = FALSE
    /\ UNCHANGED <<cmd,phase,preview,eligible,mined>>

Preview ==
    /\ phase = "ready" /\ eligible /\ cmd \in Quoted
    /\ phase' = "simulating" /\ UNCHANGED <<cmd,preview,unresolved,eligible,mined>>

QuoteAnswer ==
    /\ phase = "simulating" /\ phase' \in {"review","ready"}
    /\ preview' = IF phase' = "review" THEN "live" ELSE "none"
    /\ UNCHANGED <<cmd,unresolved,eligible,mined>>

Expire ==
    /\ phase = "review" /\ preview' = "expired"
    /\ UNCHANGED <<cmd,phase,unresolved,eligible,mined>>

Send ==
    /\ eligible /\ ~unresolved
    /\ IF cmd \in Quoted THEN phase = "review" /\ preview = "live" ELSE phase = "ready"
    /\ phase' = "sign" /\ UNCHANGED <<cmd,preview,unresolved,eligible,mined>>

Invalidate ==
    /\ phase \in {"simulating","review","ready","sign"}
    /\ phase' = "load" /\ eligible' = FALSE /\ preview' = "none"
    /\ UNCHANGED <<cmd,unresolved,mined>>

OnHash ==
    /\ phase = "sign" /\ phase' = "pending" /\ unresolved' = (cmd = "vested")
    /\ UNCHANGED <<cmd,preview,eligible,mined>>

Receipt ==
    /\ phase = "pending" /\ mined' \in BOOLEAN
    /\ phase' = IF ~mined' THEN "failed" ELSE IF cmd = "vested" THEN "verifyNet" ELSE "done"
    /\ unresolved' = FALSE /\ UNCHANGED <<cmd,preview,eligible>>

VerifyTransfer ==
    /\ phase = "verifyNet" /\ phase' \in {"done","history"}
    /\ UNCHANGED <<cmd,preview,unresolved,eligible,mined>>

Next ==
    \/ Read \/ ResolveOld \/ Preview \/ QuoteAnswer \/ Expire \/ Send
    \/ Invalidate \/ OnHash \/ Receipt \/ VerifyTransfer
    \/ (phase \in {"pending","done","failed","history"} /\ UNCHANGED vars)

TypeOK ==
    /\ cmd \in Commands /\ preview \in {"none","live","expired"}
    /\ phase \in {"load","ready","simulating","review","sign","pending","verifyNet","done","failed","history"}
    /\ unresolved \in BOOLEAN /\ eligible \in BOOLEAN /\ mined \in BOOLEAN
GuardedPreview == cmd \in Quoted /\ phase \in {"sign","pending","done"} => preview = "live"
NoUnresolvedClaim == phase = "sign" => eligible /\ ~unresolved
NoEarlySuccess == phase \in {"verifyNet","done"} => mined
=============================================================================
