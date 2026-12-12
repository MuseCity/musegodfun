-------------------------- MODULE NftSettlement ------------------------------
EXTENDS Naturals

\* Two registration / CLI writers, one per coin. Read and commit are separate.
Coins == {1,2}
Modes == {"both","sameNFT","sameFee","muse"}
Final == {"verified","rejected"}
Open == {"legacy","unverified"}
Observations == {"paid","invalid","missing","unconfirmed"}
Controls == {"yes","no","rpc"}
Row(status,payment) == [badge |-> status, fee |-> payment]
Empty == Row("absent","none")
VARIABLES mode, old, db, staged
vars == <<mode,old,db,staged>>
Free == mode = "muse"
Other(i) == db[3-i]
SpentElsewhere(i) == mode \in {"both","sameFee"} /\ Other(i).fee = "spent"
VerifiedElsewhere(i) == mode # "sameFee" /\ Other(i).badge = "verified"

Init ==
    /\ mode \in Modes /\ old = {} /\ staged = [i \in Coins |-> Empty]
    /\ db \in [Coins -> {Empty, Row("legacy","none")}]

\* A missing transaction and an unreadable payment have different results
\* once the 600-second window closes. A consumed fee is not repriced.
Payment(i,seen) ==
    CASE Free -> "free"
      [] db[i].fee = "spent" -> "paid"
      [] db[i].badge = "legacy" -> "invalid"
      [] seen = "invalid" \/ (seen = "paid" /\ SpentElsewhere(i)) -> "invalid"
      [] seen = "paid" -> "paid"
      [] i \notin old -> "retry"
      [] seen = "missing" -> "invalid"
      [] OTHER -> "unconfirmed"

Verdict(i,fee,control) ==
    CASE fee = "retry" -> "retry"
      [] fee = "invalid" -> "rejected"
      [] VerifiedElsewhere(i) \/ control = "no" -> "rejected"
      [] control = "rpc" -> IF i \in old THEN "unverified" ELSE "retry"
      [] fee = "unconfirmed" -> "unverified"
      [] OTHER -> "verified"

\* A repeated register keeps a stored status. Only the CLI retries open
\* statuses; if evidence is still unavailable, it leaves the row alone.
Read(i,seen,control) ==
    LET fee == Payment(i,seen)
        badge == Verdict(i,fee,control)
        payment == CASE fee = "paid" -> "spent"
                     [] fee = "unconfirmed" /\ badge = "unverified" -> "claim"
                     [] OTHER -> "none"
        skip == badge = "retry" \/
                (db[i].badge \in Open /\ (fee = "unconfirmed" \/ badge = "unverified"))
    IN  /\ staged[i] = Empty /\ db[i].badge \notin Final
        /\ staged' = [staged EXCEPT ![i] = IF skip THEN Empty ELSE Row(badge,payment)]
        /\ UNCHANGED <<db,old,mode>>

\* Either partial unique index can refuse a write after the read. A paid
\* fee survives an NFT-only conflict. CLI conflict writes nothing.
Commit(i) ==
    LET r == staged[i]
        badFee == r.fee = "spent" /\ SpentElsewhere(i)
        badNFT == r.badge = "verified" /\ VerifiedElsewhere(i)
        resolved == CASE db[i].badge \in Open /\ (badFee \/ badNFT) -> db[i]
                      [] badFee -> Row("rejected","none")
                      [] badNFT -> Row("rejected",r.fee)
                      [] OTHER -> r
    IN  /\ r # Empty
        /\ db' = [db EXCEPT ![i] = resolved]
        /\ staged' = [staged EXCEPT ![i] = Empty]
        /\ UNCHANGED <<mode,old>>

BeyondWindow(i) ==
    /\ old' = old \cup {i}
    /\ UNCHANGED <<mode,db,staged>>

Next ==
    \E i \in Coins :
      \/ BeyondWindow(i) \/ Commit(i)
      \/ \E o \in Observations, c \in Controls : Read(i,o,c)

Spec == Init /\ [][Next]_vars
RowType == [badge : {"absent"} \cup Final \cup Open, fee : {"spent","claim","none"}]
TypeOK ==
    /\ mode \in Modes /\ old \subseteq Coins
    /\ db \in [Coins -> RowType] /\ staged \in [Coins -> RowType]
AtMostOne ==
    \A i \in Coins :
        /\ db[i].badge = "verified" => ~VerifiedElsewhere(i)
        /\ db[i].fee = "spent" => ~SpentElsewhere(i)
PaymentBound ==
    \A i \in Coins :
        /\ db[i].badge = "verified" => (Free \/ db[i].fee = "spent")
        /\ db[i].fee = "claim" => db[i].badge = "unverified"
        /\ Free => db[i].fee = "none"
KeepSettled ==
    [][\A i \in Coins :
        /\ db[i].badge \in Final => db'[i] = db[i]
        /\ db[i].fee = "spent" => db'[i].fee = "spent"]_vars
=============================================================================
