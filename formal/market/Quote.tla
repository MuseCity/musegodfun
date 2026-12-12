------------------------- MODULE Quote -------------------------
EXTENDS Naturals
\* server/musegod.ts and LaunchpadService.quote. Two clock ticks = 60 seconds.
VARIABLES venue, side, now, step, sampled, output, minimum, expiry, fee
v == <<venue,side,now,step,sampled,output,minimum,expiry,fee>>
Init == /\ venue \in {"v3","v4"} /\ side \in {"buy","sell"} /\ now = 0 /\ step = "start"
        /\ sampled = 0 /\ output = 0 /\ minimum = 0 /\ expiry = 0 /\ fee = "unknown"
Identity ==
  /\ step = "start" /\ step' = "simulate" /\ sampled' = now
  /\ UNCHANGED <<venue,side,now,output,minimum,expiry,fee>>
Time ==
  /\ now < 3 /\ now' = now+1 /\ UNCHANGED <<venue,side,step,sampled,output,minimum,expiry,fee>>
Simulate(q,known) ==
  /\ step = "simulate" /\ q > 0 /\ step' = "check"
  /\ output' = q /\ minimum' = (q*99) \div 100
  /\ fee' = IF venue = "v3" \/ known THEN "verified" ELSE "unknown"
  /\ UNCHANGED <<venue,side,now,sampled,expiry>>
Return ==
  /\ step = "check" /\ minimum > 0 /\ (venue = "v4" \/ now < sampled+2)
  /\ step' = "quoted" /\ expiry' = (IF venue = "v3" THEN sampled ELSE now)+2
  /\ UNCHANGED <<venue,side,now,sampled,output,minimum,fee>>
Reject ==
  /\ step \in {"start","simulate","check"} /\ step' = "error"
  /\ UNCHANGED <<venue,side,now,sampled,output,minimum,expiry,fee>>
Next == Time \/ Identity \/ Return \/ Reject \/ (\E q \in {0,1,2,100,101}, ok \in BOOLEAN : Simulate(q,ok))
        \/ (step \in {"quoted","error"} /\ UNCHANGED v)
Spec == Init /\ [][Next]_v
Positive == step = "quoted" => minimum > 0 /\ minimum <= output
Anchor == (step = "quoted" /\ venue = "v3") => expiry = sampled+2 /\ fee = "verified"
=============================================================================
