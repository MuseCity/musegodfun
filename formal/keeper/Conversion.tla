------------------------- MODULE Conversion -------------------------
EXTENDS Naturals
\* A fresh verified engine and a single five-minute conversion window, 20 initial units.
VARIABLES pending, spent, phase, amount, quote, floor, sent, received
v == <<pending,spent,phase,amount,quote,floor,sent,received>>
Init == /\ pending = 20 /\ spent = 0 /\ phase = "idle" /\ amount = 0
        /\ quote = 0 /\ floor = 0 /\ sent = 0 /\ received = 0
Read(a,ref) ==
  /\ phase = "idle" /\ a <= pending /\ a <= 2-spent /\ ref > 0
  /\ phase' = "routes" /\ amount' = a /\ floor' = (ref*9900 + 9999) \div 10000
  /\ UNCHANGED <<pending,spent,quote,sent,received>>
Route(q) ==
  /\ phase = "routes" /\ q >= floor /\ phase' = "build" /\ quote' = q
  /\ UNCHANGED <<pending,spent,amount,floor,sent,received>>
Simulation ==
  /\ phase = "build" /\ amount <= pending /\ amount <= 2-spent /\ phase' = "preview"
  /\ UNCHANGED <<pending,spent,amount,quote,floor,sent,received>>
CompetingCall ==
  /\ spent < 2 /\ spent' = spent+1 /\ pending' = pending-1
  /\ UNCHANGED <<phase,amount,quote,floor,sent,received>>
Execute(actual) ==
  /\ phase = "preview" /\ amount <= 2-spent /\ actual >= floor
  /\ sent' = sent+amount /\ received' = received+actual /\ spent' = spent+amount
  /\ pending' = pending-amount /\ phase' = "settled" /\ UNCHANGED <<amount,quote,floor>>
Reject ==
  /\ phase \in {"routes","build","preview"} /\ phase' = "idle"
  /\ amount' = 0 /\ floor' = 0 /\ quote' = 0 /\ UNCHANGED <<pending,spent,sent,received>>
Next == (\E a \in 1..3, ref \in {99,100,101} : Read(a,ref))
        \/ (\E q \in 98..102 : Route(q) \/ Execute(q))
        \/ CompetingCall \/ Simulation \/ Reject
        \/ ((phase = "settled" \/ (spent = 2 /\ phase = "idle")) /\ UNCHANGED v)
Spec == Init /\ [][Next]_v
Inventory == pending + spent = 20 /\ sent <= spent /\ spent <= 2
FloorEnforced == sent > 0 => (received >= floor /\ quote >= floor /\ floor > 0)
NoPreviewSpend == phase # "settled" => sent = 0
=============================================================================
