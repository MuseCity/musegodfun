------------------------- MODULE Profile -------------------------
EXTENDS Naturals, FiniteSets
\* Three requests in one runtime. One overlapping detail read. Ordered by issuedAt, not savedAt.
Request == 1..3
VARIABLES began, db, cache, committed, waiting, replying, epoch, reader, seen, snapshot
v == <<began,db,cache,committed,waiting,replying,epoch,reader,seen,snapshot>>
Init == /\ began = [i \in Request |-> 0] /\ db = 0 /\ cache = 0 /\ committed = {} /\ waiting = {} /\ replying = {}
        /\ epoch = 0 /\ reader = FALSE /\ seen = 0 /\ snapshot = 0
Check(i) == /\ db < i /\ i \notin waiting /\ waiting' = waiting \cup {i}
            /\ began' = [began EXCEPT ![i] = epoch]
            /\ UNCHANGED <<db,cache,committed,replying,epoch,reader,seen,snapshot>>
Write(i) == /\ i \in waiting /\ waiting' = waiting \ {i}
            /\ IF db < i
               THEN /\ db' = i /\ committed' = committed \cup {i} /\ replying' = replying \cup {i}
               ELSE UNCHANGED <<db,committed,replying>>
            /\ UNCHANGED <<began,cache,epoch,reader,seen,snapshot>>
Reply(i,lost) ==
  /\ i \in replying /\ replying' = replying \ {i}
  /\ cache' = IF lost THEN 0 ELSE IF cache >= i THEN cache ELSE IF began[i] = epoch THEN i ELSE 0
  /\ epoch' = epoch+1 /\ UNCHANGED <<began,db,committed,waiting,reader,seen,snapshot>>
Read == /\ ~reader /\ reader' = TRUE /\ seen' = epoch /\ snapshot' = db
        /\ UNCHANGED <<began,db,cache,committed,waiting,replying,epoch>>
Return == /\ reader /\ reader' = FALSE /\ cache' = IF seen = epoch THEN snapshot ELSE cache
          /\ UNCHANGED <<began,db,committed,waiting,replying,epoch,seen,snapshot>>
Next == Read \/ Return \/ (\E i \in Request : Check(i) \/ Write(i) \/ (\E lost \in BOOLEAN : Reply(i,lost)))
Spec == Init /\ [][Next]_v
Latest == (\A i \in committed : i <= db) /\ (db # 0 => db \in committed)
CacheOrigin == cache = 0 \/ cache \in committed
NoStaleCacheAfterReplies == (replying = {} /\ cache # 0) => cache = db
=============================================================================
