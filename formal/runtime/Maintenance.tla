------------------------- MODULE Maintenance -------------------------
EXTENDS Naturals
Phases == 1..4
VARIABLES step, done, errors, work, idle, alarm
v == <<step,done,errors,work,idle,alarm>>
Init == /\ step = 0 /\ done = {} /\ errors = {} /\ work = {} /\ idle = FALSE /\ alarm = FALSE
Arm == /\ step = 0 /\ alarm' = TRUE /\ step' = 1 /\ UNCHANGED <<done,errors,work,idle>>
Run ==
  /\ step = 1 /\ alarm /\ alarm' = FALSE /\ done' = {} /\ errors' = {} /\ work' = {} /\ idle' = FALSE
  /\ step' \in {2,4} \* refresh failure skips cleanup and launches
Measure(p,outcome) ==
  /\ step = p+1 /\ p \in Phases
  /\ done' = done \cup {p}
  /\ errors' = IF outcome = "error" THEN errors \cup {p} ELSE errors
  /\ work' = IF outcome = "work" /\ p # 1 THEN work \cup {p} ELSE work
  /\ step' = IF p = 1 /\ outcome = "error" THEN 4 ELSE step+1
  /\ UNCHANGED <<idle,alarm>>
Record == /\ step = 6 /\ idle' = (done = Phases /\ errors = {} /\ work = {})
          /\ step' = 1 /\ alarm' = TRUE /\ UNCHANGED <<done,errors,work>>
Progress == Run \/ Record \/ (\E p \in Phases, o \in {"error","work","empty"} : Measure(p,o))
Next == Arm \/ Progress
Spec == Init /\ [][Next]_v /\ WF_v(Next)
FinallyRuns == step = 6 => {3,4} \subseteq done
IdleIsClean == idle => (done = Phases /\ errors = {} /\ work = {})
LaunchOrder == 2 \in done => 1 \in done \ errors
Rearmed == []<>(alarm)
=============================================================================
