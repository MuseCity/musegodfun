----------------------------- MODULE ClientLive -----------------------------
EXTENDS Naturals

\* One mounted market, one interval. Two overlapping recovery reads.
\* Each section independently applies pushes above its own watermark.
Reads == 1..2
VARIABLES socket, due, started, pending, stale, published,
          watermark, buffer
vars == <<socket,due,started,pending,stale,published,watermark,buffer>>
reads == <<started,pending,stale,published,watermark,buffer>>
Max(a,b) == IF a > b THEN a ELSE b

Init ==
    /\ socket = "opening" /\ due = FALSE /\ started = 0
    /\ pending = {} /\ stale = {} /\ published = 0
    /\ watermark = 0 /\ buffer = [i \in Reads |-> 0]

Disconnect ==
    /\ socket' = "offline" /\ watermark' = 0
    /\ UNCHANGED <<due,started,pending,stale,published,buffer>>

Open ==
    /\ socket \in {"opening","offline"} /\ socket' = "online"
    /\ due' = (due \/ socket = "offline") /\ UNCHANGED reads

Quiet == socket = "live" /\ socket' = "online" /\ UNCHANGED <<due,reads>>
Signal(reorg) ==
    /\ socket \in {"online","live"} /\ due' = TRUE
    /\ stale' = IF reorg THEN pending ELSE stale
    /\ UNCHANGED <<socket,started,pending,published,watermark,buffer>>

Push(log) ==
    /\ socket \in {"online","live"}
    /\ socket' = IF log > watermark THEN "live" ELSE socket
    /\ watermark' = Max(watermark,log)
    /\ buffer' = [i \in Reads |-> IF i \in pending THEN Max(buffer[i],log) ELSE buffer[i]]
    /\ UNCHANGED <<due,started,pending,stale,published>>

ReadRest ==
    /\ due /\ started < 2 /\ started' = started + 1 /\ due' = FALSE
    /\ pending' = pending \cup {started'}
    /\ UNCHANGED <<socket,stale,published,watermark,buffer>>

Finish(i, snapshot) ==
    /\ i \in pending /\ pending' = pending \ {i} /\ stale' = stale \ {i}
    /\ IF i \notin stale /\ i >= published
       THEN /\ published' = i /\ watermark' = Max(snapshot,buffer[i])
       ELSE UNCHANGED <<published,watermark>>
    /\ UNCHANGED <<socket,due,started,buffer>>

Next ==
    \/ Disconnect \/ Open \/ Quiet \/ ReadRest
    \/ \E reorg \in BOOLEAN : Signal(reorg)
    \/ \E log \in 1..2 : Push(log)
    \/ \E i \in Reads, snapshot \in 0..2 : Finish(i,snapshot)

TypeOK ==
    /\ socket \in {"opening","online","offline","live"} /\ due \in BOOLEAN
    /\ started \in 0..2 /\ published \in 0..started /\ pending \subseteq 1..started
    /\ stale \subseteq pending /\ watermark \in 0..2 /\ buffer \in [Reads -> 0..2]
NoStalePublication == [][published' # published => published' \notin stale]_vars
OrderedRecovery == [][published' >= published]_vars
ReplayCoversBuffer == [][published' # published => watermark' >= buffer[published']]_vars
=============================================================================
