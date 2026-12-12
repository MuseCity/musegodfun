------------------------- MODULE TaskPolicy -------------------------
EXTENDS Naturals
\* One task. 1 cost unit represents 0.0005 ETH. 2 = failed cap, 4 = per attempt cap.
VARIABLES recent, wait, attempt, gas, low, alerted, stuck, notified
v == <<recent,wait,attempt,gas,low,alerted,stuck,notified>>
Init == /\ recent = 0 /\ wait = FALSE /\ attempt = 0 /\ gas = 0
        /\ low = FALSE /\ alerted = FALSE /\ stuck = 0 /\ notified = FALSE
Book(cost) ==
  /\ attempt = 0 /\ ~wait /\ recent < 3 /\ gas < 2 /\ cost <= 4
  /\ attempt' = cost
  /\ UNCHANGED <<recent,wait,gas,low,alerted,stuck,notified>>
Resolution(reverted,fee) ==
  /\ attempt > 0 /\ fee <= attempt /\ attempt' = 0 /\ wait' = reverted
  /\ gas' = IF reverted THEN gas+fee ELSE gas
  /\ recent' = IF reverted THEN recent+1 ELSE recent
  /\ UNCHANGED <<low,alerted,stuck,notified>>
Tick(window) ==
  /\ wait' = FALSE
  /\ recent' = IF window = "retry" THEN recent ELSE 0
  /\ gas' = IF window = "day" THEN 0 ELSE gas
  /\ UNCHANGED <<attempt,low,alerted,stuck,notified>>
Balance(isLow,synced) ==
  /\ low' = isLow /\ alerted' = (isLow /\ (alerted \/ synced))
  /\ UNCHANGED <<recent,wait,attempt,gas,stuck,notified>>
Monitor(over) ==
  /\ stuck' = IF ~over THEN 0 ELSE IF stuck = 0 THEN 1 ELSE 2
  /\ notified' = (over /\ (notified \/ stuck >= 1))
  /\ UNCHANGED <<recent,wait,attempt,gas,low,alerted>>
Next == (\E a \in 1..5 : Book(a)) \/ (\E t \in {"day","hour","retry"} : Tick(t))
        \/ (\E r \in BOOLEAN, f \in 0..4 : Resolution(r,f))
        \/ (\E b,s \in BOOLEAN : Balance(b,s) \/ Monitor(b))
Spec == Init /\ [][Next]_v
GasBound == gas < 2+4 /\ attempt <= 4 /\ (attempt # 0 => ~wait /\ gas < 2)
CountBound == recent <= 3
Alerts == (alerted => low) /\ (notified => stuck = 2)
=============================================================================
