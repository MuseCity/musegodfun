----------------------------- MODULE ClientCatalog -----------------------------
EXTENDS Naturals

\* One non-featured address in a mainnet catalog. Opposite-chain
\* responses are made obsolete when the active chain changes.
VARIABLES chain, listed, cursor, page, card, reading, source, obsolete
vars == <<chain,listed,cursor,page,card,reading,source,obsolete>>
catalog == <<chain,listed,cursor,page>>

Init ==
    /\ chain \in {4663,8453} /\ listed = "absent" /\ cursor = FALSE /\ page = "first"
    /\ card = "none" /\ reading = FALSE /\ source = 0 /\ obsolete = FALSE

Switch ==
    /\ chain' = IF chain = 4663 THEN 8453 ELSE 4663
    /\ page' = "first" /\ listed' = "absent" /\ cursor' = FALSE
    /\ card' = "none" /\ reading' = FALSE /\ source' = 0
    /\ obsolete' = (obsolete \/ reading \/ page # "idle")

Load ==
    /\ page = "idle" /\ page' \in IF cursor THEN {"first","more"} ELSE {"first"}
    /\ UNCHANGED <<chain,listed,cursor,card,reading,source,obsolete>>

Receive(row) ==
    /\ page # "idle" /\ page' = "idle" /\ cursor' \in BOOLEAN
    /\ listed' = IF row = "absent" /\ page = "more" THEN listed ELSE row
    /\ IF listed' # "shown"
       THEN /\ card' = "none" /\ reading' = FALSE /\ source' = 0
            /\ obsolete' = (obsolete \/ reading)
       ELSE UNCHANGED <<card,reading,source,obsolete>>
    /\ UNCHANGED chain

Failed ==
    /\ page # "idle" /\ page' = "idle"
    /\ UNCHANGED <<chain,listed,cursor,card,reading,source,obsolete>>

BeginRead ==
    /\ listed = "shown" /\ ~reading /\ reading' = TRUE
    /\ UNCHANGED <<catalog,card,source,obsolete>>

ReadResult ==
    /\ reading /\ reading' = FALSE
    /\ card' \in IF card = "none" THEN {"fresh","stale","none"} ELSE {"fresh","stale"}
    /\ source' = IF card' = "none" THEN 0 ELSE chain
    /\ UNCHANGED <<catalog,obsolete>>

Expire ==
    /\ card # "none" /\ card' = "none" /\ source' = 0
    /\ UNCHANGED <<catalog,reading,obsolete>>

Discard ==
    /\ obsolete /\ obsolete' = FALSE
    /\ UNCHANGED <<catalog,card,reading,source>>

Next ==
    \/ Switch \/ Load \/ Failed \/ BeginRead \/ ReadResult \/ Expire \/ Discard
    \/ \E r \in {"shown","hidden","absent"} : Receive(r)

TypeOK ==
    /\ chain \in {4663,8453} /\ source \in {0,4663,8453}
    /\ page \in {"first","more","idle"} /\ cursor \in BOOLEAN
    /\ listed \in {"absent","shown","hidden"} /\ obsolete \in BOOLEAN
    /\ reading \in BOOLEAN /\ card \in {"none","fresh","stale"}
NoHiddenCard == (reading \/ card # "none") => listed = "shown"
SnapshotLifetime == (source = 0) <=> (card = "none")
ScopeIsolation == source \in {0,chain}
=============================================================================
