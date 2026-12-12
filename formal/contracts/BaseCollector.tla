--------------------------- MODULE BaseCollector ---------------------------
EXTENDS Naturals

\* One Base asset.  Independent counters for verified fees vs. excess deposits.
VARIABLES paused, intact, verified, cash, fees, unknown,
          claimed, synced, released, recovered, sent
vars == <<paused, intact, verified, cash, fees, unknown,
          claimed, synced, released, recovered, sent>>

Init == /\ paused = TRUE /\ intact = TRUE /\ verified = FALSE
        /\ cash = 0 /\ fees = 0 /\ unknown = 0
        /\ claimed = 0 /\ synced = 0 /\ released = 0 /\ recovered = 0 /\ sent = 0

\* Changes of dependency code and token balance are outside the collector.
Environment ==
    /\ \/ /\ intact' = ~intact /\ UNCHANGED cash
       \/ /\ UNCHANGED intact /\ cash' \in 0..4
    /\ UNCHANGED <<paused, verified, fees, unknown, claimed, synced, released, recovered, sent>>

Govern ==
    /\ (paused => intact) /\ paused' = ~paused
    /\ UNCHANGED <<intact, verified, cash, fees, unknown, claimed, synced, released, recovered, sent>>

\* d is the aggregate successful balance delta of one or both managers.
\* A zero-credit claim can register currencies. Two failed managers revert.
ClaimFees(d) ==
    /\ intact /\ claimed + d <= 3 /\ cash + d <= 4
    /\ verified' = TRUE /\ claimed' = claimed + d
    /\ cash' = cash + d /\ fees' = fees + d
    /\ UNCHANGED <<paused, intact, unknown, synced, released, recovered, sent>>

SyncUntracked ==
    LET excess == cash - (fees + unknown) IN
    /\ intact /\ verified /\ cash > fees + unknown /\ synced + excess <= 3
    /\ unknown' = unknown + excess /\ synced' = synced + excess
    /\ UNCHANGED <<paused, intact, verified, cash, fees, claimed, released, recovered, sent>>

Release(d, isFee) ==
    /\ ~paused /\ intact /\ cash >= fees + unknown
    /\ IF isFee THEN d <= fees ELSE verified /\ d <= unknown
    /\ fees' = IF isFee THEN fees - d ELSE fees
    /\ released' = IF isFee THEN released + d ELSE released
    /\ unknown' = IF isFee THEN unknown ELSE unknown - d
    /\ recovered' = IF isFee THEN recovered ELSE recovered + d
    /\ cash' = cash - d /\ sent' = sent + d
    /\ UNCHANGED <<paused, intact, verified, claimed, synced>>

Next == Environment \/ Govern \/ SyncUntracked
        \/ (\E d \in 0..2 : ClaimFees(d))
        \/ (\E d \in 1..3, f \in BOOLEAN : Release(d,f))

Spec == Init /\ [][Next]_vars

Books ==
    /\ {paused, intact, verified} \subseteq BOOLEAN
    /\ cash \in 0..4 /\ {fees, unknown, claimed, synced, released, recovered} \subseteq 0..3
    /\ claimed = fees + released /\ synced = unknown + recovered
    /\ sent = released + recovered
    /\ (~verified => claimed + synced = 0)

GuardedTransfers ==
    [][ /\ (sent' > sent =>
             /\ ~paused /\ intact /\ verified /\ cash >= fees + unknown
             /\ cash' + sent' = cash + sent /\ cash' >= fees' + unknown')
        /\ (verified => verified')
        /\ (synced' > synced => claimed' = claimed /\ verified /\ intact)
        /\ (paused /\ ~paused' => intact) ]_vars
=============================================================================
