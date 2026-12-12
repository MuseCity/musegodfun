------------------------- MODULE Snapshots -------------------------
EXTENDS Naturals
\* Robinhood first candle page. disk = 0 absent, 1 fresh, 2 stale, 3 too old.
VARIABLES disk, local, backoff, step, bankr, result, hasBars, usable, persisted
v == <<disk,local,backoff,step,bankr,result,hasBars,usable,persisted>>
Init == /\ disk = 0 /\ local = FALSE /\ backoff = FALSE /\ step = "idle"
        /\ bankr = "none" /\ result = "none" /\ hasBars = FALSE /\ usable = FALSE /\ persisted = FALSE
Age == /\ step = "idle" /\ local' = FALSE /\ backoff' \in {FALSE,backoff}
       /\ disk' = CASE disk = 1 -> 2 [] disk = 2 -> 3 [] OTHER -> disk
       /\ UNCHANGED <<step,bankr,result,hasBars,usable,persisted>>
Read(storeOK) ==
  LET cached == local \/ (storeOK /\ disk = 1)
      previous == storeOK /\ disk = 2
  IN /\ step = "idle" /\ step' = IF cached \/ ~storeOK \/ backoff THEN "idle" ELSE "bankr"
     /\ result' = IF cached THEN "fresh" ELSE IF backoff /\ previous THEN "stale"
                  ELSE IF ~storeOK \/ backoff THEN "unavailable" ELSE "pending"
     /\ usable' = previous /\ bankr' = "none" /\ persisted' = (storeOK /\ disk = 1 /\ ~local)
     /\ UNCHANGED <<disk,local,backoff,hasBars>>
First(r) ==
  /\ step = "bankr" /\ bankr' = r /\ step' = IF r = "bars" THEN "bars" ELSE "gt"
  /\ UNCHANGED <<disk,local,backoff,result,hasBars,usable,persisted>>
Fallback(r) ==
  /\ step \in {"gt","cg"}
  /\ step' = CASE r = "bars" -> "bars"
               [] step = "gt" /\ bankr = "fail" /\ r = "fail" -> "cg"
               [] step = "cg" /\ r = "fail" -> "error"
               [] usable /\ hasBars /\ (r = "fail" \/ bankr = "fail") -> "error"
               [] OTHER -> "empty"
  /\ UNCHANGED <<disk,local,backoff,result,bankr,hasBars,usable,persisted>>
Save(ok) ==
  /\ step \in {"bars","empty"} /\ result' = "fresh" /\ step' = "idle"
  /\ disk' = (IF ok THEN 1 ELSE disk) /\ persisted' = ok
  /\ hasBars' = IF ok THEN step = "bars" ELSE hasBars
  /\ local' = ~ok /\ backoff' = FALSE /\ UNCHANGED <<bankr,usable>>
Failure ==
  /\ step = "error" /\ result' = IF usable THEN "stale" ELSE "unavailable"
  /\ backoff' = TRUE /\ step' = "idle"
  /\ UNCHANGED <<disk,local,bankr,hasBars,usable,persisted>>
Next == Age \/ Failure \/ (\E ok \in BOOLEAN : Read(ok) \/ Save(ok))
        \/ (\E r \in {"bars","empty","fail"} : First(r) \/ Fallback(r))
Spec == Init /\ [][Next]_v
StaleBound == result = "stale" => usable
NoPhantomWrite == local => ~persisted
FallbackOrder == step = "cg" => bankr = "fail"
=============================================================================
