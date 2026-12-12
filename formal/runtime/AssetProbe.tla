------------------------- MODULE AssetProbe -------------------------
EXTENDS Naturals
\* LaunchpadService.stocks. Time in minutes. One request owner and one joiner.
VARIABLES phase, joined, value, reply, ttl, misses
v == <<phase,joined,value,reply,ttl,misses>>
Init == /\ phase = "idle" /\ joined = FALSE /\ value = "none"
        /\ reply = "none" /\ ttl = 0 /\ misses = 0
Request ==
  /\ phase = "idle"
  /\ phase' = IF ttl > 0 THEN "hit" ELSE "probe"
  /\ joined' = FALSE /\ reply' = "none" /\ UNCHANGED <<value,ttl,misses>>
Join ==
  /\ phase = "probe" /\ ~joined /\ joined' = TRUE
  /\ UNCHANGED <<phase,value,reply,ttl,misses>>
Finish(r) ==
  LET verified == r \in {"ok","warning"}
  IN /\ phase = "probe" /\ phase' = "returned" /\ value' = r
     /\ misses' = IF verified THEN 0 ELSE IF misses < 5 THEN misses+1 ELSE 5
     /\ ttl' = IF verified THEN (IF r = "ok" THEN 5 ELSE 1) ELSE 2^(misses'-1)
     \* The shared promise resolves only after the network failure fallback.
     /\ reply' = IF ~joined THEN "none" ELSE r
     /\ UNCHANGED joined
Complete ==
  /\ phase \in {"hit","returned"} /\ phase' = "idle" /\ UNCHANGED <<joined,value,reply,ttl,misses>>
Minute ==
  /\ phase = "idle" /\ ttl > 0 /\ ttl' = ttl-1 /\ UNCHANGED <<phase,joined,value,reply,misses>>
Next == Request \/ Join \/ Complete \/ Minute
        \/ (\E r \in {"ok","warning","partial","unavailable"} : Finish(r))
Spec == Init /\ [][Next]_v
Backoff == misses \in 0..5 /\ ttl \in 0..16 /\ (misses > 0 => ttl <= 2^(misses-1))
Cache == (phase = "hit" => ttl > 0 /\ value # "none")
         /\ (value \in {"ok","warning"} => misses = 0)
         /\ (phase = "returned" /\ value = "warning" => ttl = 1)
SameProbeResult == (phase = "returned" /\ joined) => reply = value
=============================================================================
