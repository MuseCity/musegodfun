-------------------------- MODULE GuardedLaunch ------------------------------
EXTENDS Naturals

\* Guard initially holds one unit unrelated to this launch.
ValidDays == {0,30,90,365}
VARIABLES phase, days, amount, minimum, expired, native,
          caller, guard, allowance, output, cliff, duration
request == <<days, amount, minimum, expired, native>>
money == <<caller, guard, allowance, output, cliff, duration>>
vars == <<phase, request, money>>

Baseline ==
    /\ caller = 3 /\ guard = 1 /\ allowance = 0
    /\ output = 0 /\ cliff = 0 /\ duration = 0
Init ==
    /\ phase = "start" /\ Baseline
    /\ days \in (ValidDays \cup {1}) /\ amount \in 0..2 /\ minimum \in 0..2
    /\ expired \in BOOLEAN /\ native \in BOOLEAN

Valid == days \in ValidDays /\ amount > 0 /\ minimum > 0 /\ ~expired /\ ~native
\* days=0 projects both createAndBuy and the unlocked createAndBuyLocked call.
Collect ==
    /\ phase = "start" /\ Valid /\ phase' = "collected"
    /\ caller' \in 0..3 /\ guard' \in 1..4
    /\ UNCHANGED <<request, allowance, output, cliff, duration>>
ExactInput == caller + amount = 3 /\ guard = 1 + amount
Approve ==
    /\ phase = "collected" /\ ExactInput /\ phase' = "approved" /\ allowance' = amount
    /\ UNCHANGED <<request, caller, guard, output, cliff, duration>>
Bundle ==
    /\ phase = "approved" /\ phase' = "bundled"
    /\ guard' \in 0..guard /\ output' \in 0..2
    /\ cliff' = days /\ duration' = days
    /\ UNCHANGED <<request, caller, allowance>>
Clear ==
    /\ phase = "bundled" /\ output >= minimum /\ phase' = "cleared"
    /\ allowance' \in {0,allowance}
    /\ UNCHANGED <<request, caller, guard, output, cliff, duration>>
Commit ==
    /\ phase = "cleared" /\ guard = 1 /\ allowance = 0 /\ phase' = "launched"
    /\ UNCHANGED <<money, request>>
\* Any failing nested call or pre/postcondition reverts the whole transaction.
Rollback ==
    /\ phase \notin {"launched","reverted"} /\ phase' = "reverted"
    /\ caller' = 3 /\ guard' = 1 /\ allowance' = 0 /\ output' = 0 /\ cliff' = 0 /\ duration' = 0 /\ UNCHANGED request
Next == Collect \/ Approve \/ Bundle \/ Clear \/ Commit \/ Rollback
        \/ (phase \in {"launched","reverted"} /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars
AtomicLaunch ==
    /\ (phase = "reverted" => Baseline)
    /\ (phase = "launched" =>
           /\ Valid /\ caller + amount = 3 /\ guard = 1 /\ allowance = 0
           /\ output >= minimum /\ cliff = days /\ duration = days)
    /\ (phase = "approved" => ExactInput /\ allowance = amount)
=============================================================================
