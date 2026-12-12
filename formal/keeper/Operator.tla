------------------------- MODULE Operator -------------------------
EXTENDS Naturals
\* Two command invocations. A protected source and an empty target for RH handoff.
VARIABLES chain, source, target, copied, audit, lock, running, ready, stopped
v == <<chain,source,target,copied,audit,lock,running,ready,stopped>>
Init == /\ chain \in {"Base","RH"} /\ source = "original" /\ target = "empty" /\ copied = 0
        /\ audit = FALSE /\ lock = 0 /\ running = {} /\ ready = FALSE /\ stopped = FALSE
Handoff ==
  /\ chain = "RH" /\ source = "original" /\ target = "empty" /\ lock = 0
  /\ source' = "fenced" /\ target' = "locked"
  /\ UNCHANGED <<chain,copied,audit,lock,running,ready,stopped>>
Copy ==
  /\ target = "locked" /\ copied < 2 /\ copied' = copied+1
  /\ UNCHANGED <<chain,source,target,audit,lock,running,ready,stopped>>
Sync ==
  /\ target = "locked" /\ copied = 2 /\ target' = "durable"
  /\ UNCHANGED <<chain,source,copied,audit,lock,running,ready,stopped>>
Check ==
  /\ ready' \in BOOLEAN /\ audit' \in BOOLEAN
  /\ UNCHANGED <<chain,source,target,copied,lock,running,stopped>>
Acquire(i) ==
  /\ ready /\ (IF chain = "Base" THEN audit ELSE target = "durable")
  /\ lock = 0 /\ lock' = i /\ stopped' = FALSE /\ running' = running \cup {i}
  /\ UNCHANGED <<chain,source,target,copied,audit,ready>>
Stop ==
  /\ lock # 0 /\ stopped' = TRUE /\ running' = {}
  /\ UNCHANGED <<chain,source,target,copied,lock,audit,ready>>
Release ==
  /\ lock # 0 /\ running' = {} /\ lock' = 0
  /\ UNCHANGED <<chain,source,target,copied,audit,ready,stopped>>
Next == Handoff \/ Copy \/ Sync \/ Check \/ Stop \/ Release \/ (\E i \in 1..2 : Acquire(i))
Spec == Init /\ [][Next]_v
Exclusive == running \subseteq {lock} /\ 0 \notin running /\ (stopped => running = {})
NoPartialHandoff == (chain = "RH" /\ running # {}) => (source = "fenced" /\ target = "durable" /\ copied = 2)
=============================================================================
