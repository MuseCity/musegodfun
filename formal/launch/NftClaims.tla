----------------------------- MODULE NftClaims -------------------------------
EXTENDS Naturals

\* O is the original, R its verified refresh, X an unrelated competitor.
Plans == {"O","R","X"}
Keys == {"n","m","f","g"}
Modes == {"both","sameNFT","sameFee","muse"}
Empty == [owner |-> "-", ttl |-> 0, submitted |-> FALSE]
VARIABLES mode, rows
vars == <<mode,rows>>

Needs(p) ==
    CASE mode = "muse" -> {"n"}
      [] p # "X" \/ mode = "both" -> {"n","f"}
      [] mode = "sameNFT" -> {"n","g"}
      [] OTHER -> {"m","f"}

Init == mode \in Modes /\ rows = [k \in Keys |-> Empty]
Live(k) == rows[k].ttl > 0
Owns(p,k) == rows[k].owner = p
Max(a,b) == IF a > b THEN a ELSE b
CanTake(p,k,sent) ==
    \/ ~Live(k) \/ Owns(p,k)
    \/ ~sent /\ p = "R" /\ Owns("O",k) /\ ~rows[k].submitted

\* One SQLite transaction / musegod_claim_launch call (or ancestry retry).
\* Expired rows are swept even when a requested key is unavailable.
Claim(p,sent) ==
    LET can == \A k \in Needs(p) : CanTake(p,k,sent)
        duration == IF sent THEN 2 ELSE 1
    IN rows' = [k \in Keys |->
        IF can /\ k \in Needs(p) THEN
            IF Live(k) /\ Owns(p,k) THEN
                [owner |-> p, ttl |-> Max(rows[k].ttl,duration),
                 submitted |-> rows[k].submitted \/ sent]
            ELSE [owner |-> p, ttl |-> duration, submitted |-> sent]
        ELSE IF Live(k) THEN rows[k] ELSE Empty]

\* Recovery is UPDATE-only, including rows expired but not yet swept.
RenewOwned(p) ==
    rows' = [k \in Keys |-> IF k \in Needs(p) /\ Owns(p,k)
                THEN [owner |-> p, ttl |-> 2, submitted |-> TRUE]
                ELSE rows[k]]

Release(p,onlyUnsigned) ==
    rows' = [k \in Keys |-> IF Owns(p,k) /\ (~onlyUnsigned \/ ~rows[k].submitted)
                            THEN Empty ELSE rows[k]]

ExpireWindow ==
    rows' = [k \in Keys |-> IF Live(k) THEN [rows[k] EXCEPT !.ttl = @ - 1] ELSE rows[k]]

Next ==
    /\ UNCHANGED mode
    /\ \/ ExpireWindow
       \/ \E p \in Plans :
          \/ RenewOwned(p)
          \/ \E b \in BOOLEAN : Claim(p,b) \/ Release(p,b)

Spec == Init /\ [][Next]_vars
TypeOK ==
    /\ mode \in Modes
    /\ rows \in [Keys -> [owner : Plans \cup {"-"}, ttl : 0..2, submitted : BOOLEAN]]
    /\ \A k \in Keys : IF rows[k].owner = "-" THEN rows[k] = Empty
                       ELSE k \in Needs(rows[k].owner)
AllOrNothing ==
    \A p \in Plans : \A k,j \in Needs(p) :
        Owns(p,k) => rows[j] = rows[k]
SubmittedCannotMove ==
    [][\A k \in Keys : (Live(k) /\ rows[k].submitted /\ (Live(k))') =>
        (rows'[k].owner = rows[k].owner /\ rows'[k].submitted)]_vars
OnlyLineage ==
    [][\A k \in Keys : (Live(k) /\ (Live(k))' /\ rows[k].owner # rows'[k].owner) =>
        (rows[k].owner = "O" /\ rows'[k].owner = "R" /\ ~rows'[k].submitted)]_vars
=============================================================================
