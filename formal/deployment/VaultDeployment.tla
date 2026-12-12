--------------------------- MODULE VaultDeployment ---------------------------
EXTENDS Naturals
Nodes == {"mainnet","local"}
Phases == {"idle","preflight","unsigned","rehearsal","receipt","runtime",
           "verified","evidenceWritten","done","failed"}
VARIABLES node, phase, reports, evidence, manifest, final
vars == <<node,phase,reports,evidence,manifest,final>>
Ready == phase \in {"idle","unsigned","done","failed"}
Init ==
    /\ node = "unproven" /\ phase = "idle" /\ final = FALSE
    /\ reports = {} /\ evidence = {} /\ manifest = {}

\* A fresh preflight and a direct verify with explicit deployer and nonce
\* are both legal. A saved report must match the node kind.
Command(n,op) ==
    /\ Ready
    /\ node' = n /\ final' = FALSE
    /\ phase' = CASE n = "unproven" -> "failed"
                  [] op = "preflight" -> IF "mainnet" \in manifest THEN "failed" ELSE "preflight"
                  [] op = "explicit" \/ n \in reports -> "receipt"
                  [] OTHER -> "failed"
    /\ UNCHANGED <<reports,evidence,manifest>>

Preflight ==
    /\ phase = "preflight" /\ phase' = "unsigned"
    /\ reports' = reports \cup {node}
    /\ UNCHANGED <<node,evidence,manifest,final>>

Move(a,b) ==
    /\ phase = a /\ phase' = b
    /\ UNCHANGED <<node,reports,evidence,manifest,final>>

Rehearse ==
    /\ node = "local" /\ Move("unsigned","rehearsal")

\* Runtime checked, then the confirmations and receipt block are read
\* a second time. Mainnet additionally requires finalized.
Recheck(stable,finalized) ==
    /\ phase = "runtime" /\ final' = finalized
    /\ phase' = IF stable /\ (node = "local" \/ finalized) THEN "verified" ELSE "failed"
    /\ UNCHANGED <<node,reports,evidence,manifest>>

WriteEvidence ==
    /\ phase = "verified" /\ "mainnet" \notin manifest
    /\ phase' = "evidenceWritten" /\ evidence' = evidence \cup {node}
    /\ UNCHANGED <<node,reports,manifest,final>>

WriteManifest ==
    /\ phase = "evidenceWritten" /\ manifest' = manifest \cup {node}
    /\ phase' = "done" /\ UNCHANGED <<node,reports,evidence,final>>

AlreadyRecorded ==
    /\ "mainnet" \in manifest /\ Move("verified","done")

\* Failed preflight writes a failure report. A manifest write can fail
\* after the evidence write. Only completed writes are represented.
Fail ==
    /\ ~Ready /\ phase' = "failed"
    /\ UNCHANGED <<node,reports,evidence,manifest,final>>

Next ==
    \/ \E n \in Nodes \cup {"unproven"}, op \in {"preflight","explicit","report"} : Command(n,op)
    \/ Preflight \/ Rehearse \/ Move("rehearsal","receipt") \/ Move("receipt","runtime")
    \/ \E s,f \in BOOLEAN : Recheck(s,f)
    \/ WriteEvidence \/ WriteManifest \/ AlreadyRecorded \/ Fail
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ node \in Nodes \cup {"unproven"} /\ phase \in Phases /\ final \in BOOLEAN
    /\ reports \subseteq Nodes /\ evidence \subseteq Nodes /\ manifest \subseteq Nodes
    /\ phase = "rehearsal" => (node = "local" /\ node \in reports)
ProofBeforeManifest == manifest \subseteq evidence
MainnetOnly ==
    [][("mainnet" \in manifest' /\ "mainnet" \notin manifest) =>
       (node = "mainnet" /\ final /\ phase = "evidenceWritten")]_vars
=============================================================================
