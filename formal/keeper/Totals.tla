------------------------- MODULE Totals -------------------------
EXTENDS Naturals
\* RobinhoodBuybackSummaryReader. One read owner per key, one optional pending caller.
VARIABLES supply, dead, stale, cached, phase, endpoint, fork, answer, joined
v == <<supply,dead,stale,cached,phase,endpoint,fork,answer,joined>>
Init == /\ supply = 0 /\ dead = 0 /\ stale = FALSE /\ cached = FALSE
        /\ phase = "idle" /\ endpoint = "summary" /\ fork \in BOOLEAN
        /\ answer = "none" /\ joined = FALSE
Request(k) ==
  /\ phase = "idle" /\ endpoint' = k /\ answer' = "none" /\ joined' = FALSE
  /\ phase' = IF fork \/ cached THEN "serve" ELSE "sample"
  /\ UNCHANGED <<supply,dead,stale,cached,fork>>
Join == /\ phase = "sample" /\ ~joined /\ joined' = TRUE
        /\ UNCHANGED <<supply,dead,stale,cached,phase,endpoint,fork,answer>>
Refresh(total,burn,complete) ==
  LET ok == complete /\ total > 0 /\ burn <= total
  IN /\ phase = "sample" /\ phase' = "serve" /\ cached' = TRUE
     /\ supply' = IF ok THEN total ELSE supply
     /\ dead' = IF ok THEN burn ELSE dead
     /\ stale' = (~ok /\ supply > 0)
     /\ UNCHANGED <<endpoint,fork,answer,joined>>
Serve ==
  /\ phase = "serve" /\ phase' = "idle"
  /\ answer' = CASE fork -> "error"
                 [] supply = 0 -> IF endpoint = "stats" THEN "error" ELSE "unavailable"
                 [] OTHER -> IF stale THEN "stale" ELSE "fresh"
  /\ UNCHANGED <<supply,dead,stale,cached,endpoint,fork,joined>>
Expire == /\ phase = "idle" /\ cached /\ cached' = FALSE
          /\ UNCHANGED <<supply,dead,stale,phase,endpoint,fork,answer,joined>>
Next == Join \/ Serve \/ Expire \/ (\E k \in {"stats","summary"} : Request(k))
        \/ (\E t,b \in 0..2, valid \in BOOLEAN : Refresh(t,b,valid))
Spec == Init /\ [][Next]_v
Counters == dead <= supply /\ (stale => supply > 0)
Response == (answer \in {"fresh","stale"} => ~fork /\ supply > 0 /\ (stale = (answer = "stale")))
            /\ (answer = "unavailable" => endpoint = "summary" /\ ~fork /\ supply = 0)
            /\ (fork => answer \in {"none","error"})
RetainSample == [][(phase = "sample" /\ stale') => UNCHANGED <<supply,dead>>]_v
=============================================================================
