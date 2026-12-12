---------------------------- MODULE FirstBuyLock -----------------------------
EXTENDS Naturals

\* One locked purchase: protected lower bound 2, Guard and Bundler
\* both report 3. Catalog is optional and may be missing or corrupt.
Days == {30,90,365}
Catalogs == {"none","verified","mismatch"}
Positions == {"missing","wrongCode","invalidShape","valid"}
VARIABLES catalog, days, chain, claimed, available, answer, transaction, matched
snapshot == <<chain,claimed,available,answer,transaction,matched>>
vars == <<catalog,days,snapshot>>
Init ==
    /\ days \in Days /\ catalog \in {"none","mismatch"}
    /\ chain = "missing" /\ claimed = 0 /\ available = 0
    /\ answer = "none" /\ transaction = FALSE /\ matched = FALSE

\* VestingCreated, GuardedLaunch and net ERC-20 transfers into custody.
Register(amount,custody,scheduleMatches) ==
    /\ catalog = "none" /\ scheduleMatches
    /\ amount >= 2 /\ amount = 3 /\ custody = amount
    /\ catalog' = "verified"
    /\ matched' = (answer = "ok")
    /\ UNCHANGED <<days,chain,claimed,available,answer,transaction>>

DropCatalog ==
    /\ catalog # "none" /\ catalog' = "none" /\ matched' = FALSE
    /\ UNCHANGED <<days,chain,claimed,available,answer,transaction>>

\* A GET reads all fields from one block. No server-side clock unlock:
\* the canonical Bundler supplies claimable. Unsupported shapes reject.
Read(position,used,left) ==
    LET status == IF position = "missing" THEN "none"
                  ELSE IF position = "valid" /\ used <= 3 /\ used+left <= 3
                    THEN "ok" ELSE "rejected"
    IN  /\ chain' = position /\ claimed' = used /\ available' = left
        /\ answer' = status
        /\ transaction' = (status = "ok" /\ left > 0)
        /\ matched' = (status = "ok" /\ catalog = "verified")
        /\ UNCHANGED <<catalog,days>>

Next ==
    \/ \E a,c \in 1..4, s \in BOOLEAN : Register(a,c,s)
    \/ DropCatalog
    \/ \E p \in Positions, u,v \in 0..4 : Read(p,u,v)
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ days \in Days /\ catalog \in Catalogs /\ chain \in Positions
    /\ {claimed,available} \subseteq 0..4 /\ {transaction,matched} \subseteq BOOLEAN
    /\ answer \in {"none","ok","rejected"}
CustodyBound ==
    /\ transaction => (chain = "valid" /\ claimed + available <= 3 /\ available > 0)
    /\ (answer = "ok" /\ available > 0) => transaction
    /\ matched => (catalog = "verified" /\ answer = "ok")
RecoverWithoutCatalog ==
    [][catalog' # catalog => UNCHANGED <<answer,transaction>>]_vars
=============================================================================
