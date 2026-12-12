------------------------- MODULE Handoff -------------------------
EXTENDS Naturals
\* One valid non-NFT preview, one wallet transaction. Stable RPC after Stabilize.
\* Interleave wallet acknowledgement, tracking and atomic registration.
VARIABLES wallet, chain, tracked, db, phase, online, paused, frozen
v == <<wallet,chain,tracked,db,phase,online,paused,frozen>>
Init == /\ wallet = "preview" /\ chain = "none" /\ tracked = FALSE /\ db = "empty"
        /\ phase = "idle" /\ online = FALSE /\ paused = FALSE /\ frozen = FALSE
Pause == /\ paused' = ~paused /\ UNCHANGED <<wallet,chain,tracked,db,phase,online,frozen>>
Sign == /\ wallet = "preview" /\ ~paused /\ wallet' = "requested" /\ frozen' = TRUE
        /\ UNCHANGED <<chain,tracked,db,phase,online,paused>>
Accept == /\ wallet = "requested" /\ chain' = "pending" /\ wallet' \in {"unknown","hash"}
          /\ UNCHANGED <<tracked,db,phase,online,paused,frozen>>
FindHash == /\ wallet = "unknown" /\ wallet' = "hash"
            /\ UNCHANGED <<chain,tracked,db,phase,online,paused,frozen>>
Track == /\ wallet = "hash" /\ ~tracked /\ tracked' = TRUE
         /\ UNCHANGED <<wallet,chain,db,phase,online,paused,frozen>>
Mine == /\ chain = "pending" /\ chain' \in {"reverted","confirmed"}
        /\ UNCHANGED <<wallet,tracked,db,phase,online,paused,frozen>>
Start == /\ tracked /\ db # "registered" /\ phase = "idle" /\ chain = "confirmed"
         /\ phase' = "checking" /\ UNCHANGED <<wallet,chain,tracked,db,online,paused,frozen>>
Commit == /\ phase = "checking" /\ db' = "registered" /\ phase' = "idle"
          /\ UNCHANGED <<wallet,chain,tracked,online,paused,frozen>>
Interrupt == /\ ~online /\ phase # "idle" /\ phase' = "idle"
             /\ UNCHANGED <<wallet,chain,tracked,db,online,paused,frozen>>
Stabilize == /\ ~online /\ online' = TRUE /\ UNCHANGED <<wallet,chain,tracked,db,phase,paused,frozen>>
Notice == /\ wallet = "hash" /\ (db = "registered" \/ chain = "reverted")
          /\ wallet' = IF chain = "reverted" THEN "failed" ELSE "registered"
          /\ UNCHANGED <<chain,tracked,db,phase,online,paused,frozen>>
Work == Start \/ Commit
Next == Pause \/ Sign \/ Accept \/ FindHash \/ Track \/ Mine \/ Work \/ Interrupt \/ Stabilize \/ Notice
Spec == Init /\ [][Next]_v /\ WF_v(Stabilize) /\ WF_v(Work) /\ WF_v(Notice)
Durability == db # "empty" => (tracked /\ frozen /\ chain = "confirmed")
NoPrematureUI == wallet = "registered" => db = "registered"
TrackedProgress == (tracked /\ chain = "confirmed") ~> (wallet = "registered")
=============================================================================
