------------------------- MODULE Posts -------------------------
EXTENDS Naturals
\* One token, one key ID and one idempotency key, two possible payloads.
VARIABLES owner, issuer, key, phase, digest, deleted, inserts, reply, auth, charged
v == <<owner,issuer,key,phase,digest,deleted,inserts,reply,auth,charged>>
Init == /\ owner = 1 /\ issuer = 0 /\ key = "empty" /\ phase = "idle"
        /\ digest = 0 /\ deleted = FALSE /\ inserts = 0 /\ reply = "none"
        /\ auth = 0 /\ charged = 0
Issue == /\ key = "empty" /\ issuer' = owner /\ key' = "live"
         /\ UNCHANGED <<owner,phase,digest,deleted,inserts,reply,auth,charged>>
Transfer == /\ owner' = 3-owner /\ UNCHANGED <<issuer,key,phase,digest,deleted,inserts,reply,auth,charged>>
Revoke == /\ key \in {"live","expired"} /\ key' = "revoked"
          /\ UNCHANGED <<owner,issuer,phase,digest,deleted,inserts,reply,auth,charged>>
Expire == /\ key = "live" /\ key' = "expired"
          /\ UNCHANGED <<owner,issuer,phase,digest,deleted,inserts,reply,auth,charged>>
Authenticate ==
  /\ phase = "idle" /\ key = "live"
  /\ IF issuer = owner
     THEN /\ phase' \in {"post","delete"} /\ auth' = owner /\ UNCHANGED key
     ELSE /\ key' = "revoked" /\ UNCHANGED <<phase,auth>>
  /\ UNCHANGED <<owner,issuer,digest,deleted,inserts,reply,charged>>
StorePost(d) ==
  LET result == CASE key # "live" -> "revoked"
                  [] digest = d -> IF deleted THEN "tombstone" ELSE "duplicate"
                  [] digest # 0 -> "conflict"
                  [] charged >= 2 -> "limited"
                  [] OTHER -> "created"
  IN /\ phase = "post" /\ phase' = "idle" /\ reply' = result
     /\ digest' = IF result = "created" THEN d ELSE digest
     /\ inserts' = IF result = "created" THEN inserts+1 ELSE inserts
     /\ charged' = IF result = "created" THEN charged+1 ELSE charged
     /\ UNCHANGED <<owner,issuer,key,deleted,auth>>
Delete(byOwner) ==
  LET write == digest # 0 /\ ~deleted /\ (byOwner \/ (key = "live" /\ charged < 2))
  IN /\ IF byOwner THEN phase = "idle" ELSE phase = "delete"
     /\ phase' = "idle" /\ deleted' = (deleted \/ write)
     /\ reply' = IF write THEN "deleted" ELSE "unchanged"
     /\ charged' = IF write /\ ~byOwner THEN charged+1 ELSE charged
     /\ UNCHANGED <<owner,issuer,key,digest,inserts,auth>>
Next == Issue \/ Transfer \/ Revoke \/ Expire \/ Authenticate
        \/ (\E d \in 1..2 : StorePost(d)) \/ (\E b \in BOOLEAN : Delete(b))
        \/ (charged' = 0 /\ UNCHANGED <<owner,issuer,key,phase,digest,deleted,inserts,reply,auth>>)
Spec == Init /\ [][Next]_v
AtMostOnce == inserts = (IF digest = 0 THEN 0 ELSE 1) /\ charged \in 0..2
SignedIdentity == phase # "idle" => auth = issuer /\ issuer # 0
Tombstone == deleted => (digest # 0 /\ reply \notin {"created","duplicate"})
KeepDigest == [][digest # 0 => digest' = digest]_v
=============================================================================
