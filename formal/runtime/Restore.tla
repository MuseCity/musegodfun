------------------------- MODULE Restore -------------------------
EXTENDS Naturals
VARIABLES snapshot, live, scope, prior, control, media, keys, used, captured, restored
v == <<snapshot, live, scope, prior, control, media, keys, used, captured, restored>>
Init == /\ snapshot = "none" /\ live \in 0..2 /\ scope \in {"restore","production","sqlite","wrongChain"}
        /\ prior \in {"none","paused","running"} /\ control = prior /\ media \in 0..2
        /\ keys = "none" /\ used \in BOOLEAN /\ captured = 0 /\ restored = FALSE
Backup ==
  /\ snapshot = "none" /\ snapshot' \in {"v1","v2","v3"}
  /\ captured' = IF snapshot' = "v3" THEN live ELSE 0
  /\ UNCHANGED <<live,scope,prior,control,media,keys,used,restored>>
OtherChain ==
  /\ live' \in 0..2 /\ UNCHANGED <<snapshot,scope,prior,control,media,keys,used,captured,restored>>
Restore ==
  /\ ~used /\ snapshot # "none" /\ (scope = "restore" \/ (scope = "sqlite" /\ snapshot = "v3" /\ prior = "none"))
  /\ used' = TRUE /\ restored' = TRUE
  /\ keys' = IF snapshot = "v3" THEN "revoked" ELSE "none"
  /\ media' = IF scope = "sqlite" /\ media > captured THEN media ELSE captured
  /\ IF prior = "none" THEN control' \in {"paused","running","none"} ELSE UNCHANGED control
  /\ UNCHANGED <<scope,snapshot,prior,live,captured>>
Next == Backup \/ Restore \/ OtherChain
Spec == Init /\ [][Next]_v
Isolated == restored => (scope \in {"restore","sqlite"} /\ media >= captured /\ used /\ (snapshot = "v3" => keys = "revoked"))
KeepShared == [][scope = "sqlite" => media' >= media]_v
PreserveControl == prior # "none" => control = prior
=============================================================================
