--------------------------- MODULE RollingBudget ----------------------------
EXTENDS Naturals
CONSTANTS Width, Cap, Horizon
ASSUME Width >= 2 /\ Cap >= Width /\ Horizon >= 2 * Width

\* Independent chronological log versus the mutable circular FIFO.
VARIABLES now, first, count, latest, ring, active, spent, log
vars == <<now, first, count, latest, ring, active, spent, log>>
Slots == 0..(Width-1)
Times == 0..Horizon

Init ==
    /\ now = 0 /\ first = 0 /\ count = 0 /\ latest = 0
    /\ ring = [i \in Slots |-> [time |-> 0, value |-> 0]]
    /\ active = 0 /\ spent = 0 /\ log = [t \in Times |-> 0]

RECURSIVE Sum(_, _)
Sum(f, n) == IF n = 0 THEN 0 ELSE f[n-1] + Sum(f, n-1)

Bucket(i) == ring[(first + i) % Width]
Values == [i \in Slots |-> Bucket(i).value]
\* Count only the expired prefix, stopping at the first live bucket.
Expired == IF count = 0 \/ latest + Width <= now THEN count
           ELSE CHOOSE k \in 0..(count-1) :
              /\ Bucket(k).time + Width > now
              /\ \A j \in 0..(k-1) : Bucket(j).time + Width <= now
Rolling == IF count = Expired THEN 0 ELSE active - Sum(Values, Expired)
Live == count - Expired
Head == IF Live = 0 THEN 0 ELSE (first + Expired) % Width

Tick ==
    /\ now < Horizon /\ now' = now + 1
    /\ UNCHANGED <<first, count, latest, ring, active, spent, log>>

\* A failed price check or settlement atomically undoes the budget reservation.
Spend(amount) ==
    LET merge == Live # 0 /\ latest = now
        index == (Head + Live + Width - (IF merge THEN 1 ELSE 0)) % Width
    IN  /\ amount <= Cap - Rolling
        /\ first' = Head /\ count' = IF merge THEN Live ELSE Live + 1
        /\ ring' = [ring EXCEPT ![index] =
                [time |-> now, value |-> amount + (IF merge THEN @.value ELSE 0)]]
        /\ latest' = now /\ active' = Rolling + amount
        /\ spent' = spent + amount /\ log' = [log EXCEPT ![now] = @ + amount]
        /\ UNCHANGED now

Next == Tick \/ (\E amount \in 1..Cap : Spend(amount))
        \/ (now = Horizon /\ Rolling = Cap /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars

\* Look only at the reference log, no ring indices or expiry logic.
Reference == Sum([t \in Times |-> IF t + Width > now THEN log[t] ELSE 0], now + 1)
FIFO ==
    /\ count \in 0..Width /\ first \in Slots /\ active = Sum(Values, count)
    /\ (count > 0 => Bucket(count-1).time = latest /\ latest <= now)
    /\ \A i \in 0..(count-1) :
        /\ Bucket(i).value > 0 /\ Bucket(i).value = log[Bucket(i).time]
        /\ (i > 0 => Bucket(i-1).time < Bucket(i).time)
StrictBudget ==
    /\ Rolling = Reference /\ Reference \in 0..Cap
    /\ spent = Sum(log, now+1)
    /\ (Live = Width => latest = now)
=============================================================================
