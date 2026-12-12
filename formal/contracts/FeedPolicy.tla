----------------------------- MODULE FeedPolicy -----------------------------
EXTENDS Naturals

\* One configured asset, three feed addresses. Replacing a proposal (including
\* resubmitting the same feed) starts another seven-day delay.
VARIABLES day, current, candidate, proposedOn, executableAt, matchingCode, metadataOK, validPrice
proposal == <<candidate, proposedOn, executableAt, matchingCode, metadataOK, validPrice>>
vars == <<day, current, proposal>>
Feeds == 1..3

Init ==
    /\ day = 0 /\ current = 1 /\ candidate = 0 /\ proposedOn = 0 /\ executableAt = 0
    /\ matchingCode = TRUE /\ metadataOK = TRUE /\ validPrice = FALSE
Tick ==
    /\ day < 9 /\ day' = day + 1 /\ UNCHANGED <<current, proposal>>

\* Proposal creation requires matching metadata but no price read.
GovernorPropose ==
    /\ candidate' \in Feeds \ {current} /\ proposedOn' = day /\ executableAt' = day + 7
    /\ matchingCode' = TRUE /\ metadataOK' = TRUE /\ validPrice' \in BOOLEAN
    /\ UNCHANGED <<day, current>>
ObserveCandidate ==
    /\ candidate # 0
    /\ matchingCode' \in BOOLEAN /\ metadataOK' \in BOOLEAN /\ validPrice' \in BOOLEAN
    /\ UNCHANGED <<day, current, candidate, proposedOn, executableAt>>
Clear ==
    /\ candidate' = 0 /\ proposedOn' = 0 /\ executableAt' = 0
    /\ matchingCode' = TRUE /\ metadataOK' = TRUE /\ validPrice' = FALSE
    /\ UNCHANGED day
GovernorCancel == Clear /\ UNCHANGED current
Activate ==
    /\ candidate # 0 /\ day >= executableAt /\ matchingCode /\ metadataOK /\ validPrice
    /\ current' = candidate /\ Clear

Next == GovernorPropose \/ GovernorCancel \/ Activate \/ ObserveCandidate \/ Tick
Spec == Init /\ [][Next]_vars

FixedClass ==
    /\ current \in Feeds /\ candidate \in 0..3 /\ current # candidate
    /\ (candidate = 0 <=> executableAt = 0)
    /\ (candidate # 0 => proposedOn <= day /\ executableAt = proposedOn + 7)
TimeLock ==
    [][ current' # current =>
        /\ current' = candidate /\ candidate' = 0
        /\ day >= proposedOn + 7 /\ matchingCode /\ metadataOK /\ validPrice ]_vars
=============================================================================
