------------------------- MODULE Dispatch -------------------------
EXTENDS Naturals
\* Path selector as parsed in server/app.ts and worker/index.ts.
Hosts == {"node","worker","forkBase","forkRH"}
Paths == {"v3","v4","rpc","rpcRH","stream","ready","api"}
VARIABLES host, path, requested, target, phase, rpc, canRead
v == <<host,path,requested,target,phase,rpc,canRead>>
Init == /\ host \in Hosts /\ path \in Paths /\ requested \in {0,4663,8453,1}
        /\ target = 0 /\ phase = "ingress" /\ rpc = 0 /\ canRead \in BOOLEAN
Resolve ==
  LET chain == IF requested # 0 THEN requested ELSE IF host = "forkBase" THEN 8453 ELSE 4663
      invalid == requested = 1 \/ (requested # 0 /\ path = "rpcRH")
              \/ (requested = 0 /\ (path \in {"v3","v4"} \/ (path = "stream" /\ host # "worker")))
              \/ (host = "forkBase" /\ chain # 8453) \/ (host = "forkRH" /\ chain # 4663)
  IN /\ phase = "ingress" /\ target' = (IF invalid THEN 0 ELSE chain)
     /\ phase' = IF invalid THEN "reject" ELSE "dispatch"
     /\ UNCHANGED <<host,path,requested,rpc,canRead>>
Route ==
  /\ phase = "dispatch"
  /\ phase' = CASE path = "v3" /\ target = 8453 -> "reject"
                [] path \in {"v3","v4"} -> "webhook"
                [] path = "stream" -> "socket"
                [] path \in {"rpc","rpcRH"} -> IF ~canRead \/ (path = "rpcRH" /\ host \in {"forkBase","forkRH"})
                                               THEN "reject" ELSE "read"
                [] OTHER -> "service"
  /\ rpc' = IF phase' # "read" THEN 0 ELSE IF path = "rpcRH" THEN 4663 ELSE target
  /\ UNCHANGED <<host,path,requested,target,canRead>>
Terminal == phase \notin {"ingress","dispatch"}
Next == Resolve \/ Route \/ (Terminal /\ UNCHANGED v)
Spec == Init /\ [][Next]_v
Explicit == phase = "webhook" => (requested = target /\ target # 0 /\ (path = "v3" => target = 4663))
ReadOnly == rpc # 0 => (canRead /\ (requested # 0 => rpc = requested))
ForkBound == host \in {"forkRH","forkBase"} => (rpc = 0 \/ (rpc = target /\ path = "rpc"))
=============================================================================
