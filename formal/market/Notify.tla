------------------------- MODULE Notify -------------------------
EXTENDS Naturals
\* One Notify kind, one desired hash at a time. Model attempt persistence separately from the remote create.
VARIABLES phase, failures, uncertain, remote, bound, retiring, fresh, delay, pools, sameHash
v == <<phase,failures,uncertain,remote,bound,retiring,fresh,delay,pools,sameHash>>
Init == /\ phase = "idle" /\ failures = 0 /\ uncertain = FALSE /\ remote = FALSE
        /\ bound = FALSE /\ retiring = FALSE /\ fresh = FALSE /\ delay = FALSE /\ pools = TRUE /\ sameHash = FALSE
Change ==
  /\ phase = "idle" /\ sameHash' = FALSE /\ pools' \in BOOLEAN /\ failures' = 0 /\ delay' = FALSE
  /\ fresh' = FALSE /\ uncertain' = FALSE /\ UNCHANGED <<phase,bound,retiring,remote>>
Tick ==
  /\ phase = "idle" /\ delay' = FALSE /\ fresh' \in {fresh,FALSE} /\ retiring' = FALSE
  /\ UNCHANGED <<phase,bound,uncertain,remote,failures,pools,sameHash>>
Lease ==
  /\ phase = "idle" /\ ~delay /\ ~fresh /\ phase' = "list" /\ delay' = TRUE
  /\ UNCHANGED <<bound,retiring,remote,uncertain,failures,pools,fresh,sameHash>>
Retry ==
  /\ phase \in {"list","cleanup","creating"} /\ phase' = "idle" /\ fresh' = FALSE
  /\ UNCHANGED <<bound,retiring,remote,failures,uncertain,pools,delay,sameHash>>
Sweep ==
  /\ phase = "list" /\ pools
  /\ LET n == failures + (IF uncertain /\ ~remote THEN 1 ELSE 0)
     IN /\ failures' = n /\ phase' = IF n >= 5 THEN "idle" ELSE "creating"
        /\ uncertain' = (n < 5)
  /\ remote' = FALSE /\ UNCHANGED <<bound,retiring,pools,fresh,delay,sameHash>>
RemoteCreate ==
  /\ phase = "creating" /\ remote' = TRUE /\ UNCHANGED <<phase,failures,bound,retiring,pools,uncertain,delay,fresh,sameHash>>
Settle ==
  /\ phase = "creating" /\ failures' = failures+1 /\ uncertain' = FALSE
  /\ phase' = IF remote THEN "bind" ELSE "idle"
  /\ UNCHANGED <<bound,retiring,remote,pools,delay,fresh,sameHash>>
Bind ==
  /\ (phase = "bind" \/ (phase = "list" /\ (~pools \/ (bound /\ sameHash))))
  /\ sameHash' = TRUE /\ phase' = "cleanup" /\ bound' = pools /\ retiring' = (pools /\ bound /\ phase = "bind")
  /\ uncertain' = FALSE /\ remote' = FALSE /\ UNCHANGED <<pools,failures,delay,fresh>>
Done ==
  /\ phase = "cleanup" /\ phase' = "idle" /\ fresh' = TRUE /\ delay' = FALSE /\ failures' = 0
  /\ UNCHANGED <<bound,retiring,remote,pools,uncertain,sameHash>>
Next == Change \/ Tick \/ Lease \/ Retry \/ Sweep \/ RemoteCreate \/ Settle \/ Bind \/ Done
Spec == Init /\ [][Next]_v
CreationBound == failures \in 0..5 /\ (phase = "creating" => failures < 5 /\ uncertain)
BindingOrder == (retiring => bound) /\ (fresh => (bound = pools /\ sameHash /\ ~uncertain /\ failures = 0))
=============================================================================
