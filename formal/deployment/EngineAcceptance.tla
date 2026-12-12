-------------------------- MODULE EngineAcceptance ---------------------------
EXTENDS Naturals
\* One unchanged deployment graph. Deployment and source inspection do
\* not themselves constitute a finalized activation or a cutover.
Phases == {"idle","sources","activation","record","dry","write","checked","failed"}
VARIABLES phase, status, exact, activation, cutover, candidate
vars == <<phase,status,exact,activation,cutover,candidate>>
Init ==
    /\ phase = "idle" /\ status = "unverified" /\ exact = FALSE
    /\ activation = FALSE /\ cutover = 0 /\ candidate = 0

Ready == phase \in {"idle","failed","checked"}
VerifyRuntime ==
    /\ Ready /\ phase' = "sources" /\ status' = "runtime"
    /\ UNCHANGED <<activation,exact,cutover,candidate>>

SourceResult(allMatch) ==
    /\ phase = "sources" /\ phase' = "activation" /\ exact' = allMatch
    /\ UNCHANGED <<activation,status,cutover,candidate>>

RecordActivation ==
    /\ Ready /\ status = "verified" /\ phase' = "record"
    /\ UNCHANGED <<status,activation,exact,cutover,candidate>>

Settle(ok) ==
    /\ phase \in {"activation","record"}
    /\ activation' = (ok \/ activation)
    /\ status' = IF exact THEN "verified" ELSE "runtime"
    /\ phase' = IF ~exact \/ (~ok /\ (activation \/ phase = "record"))
                THEN "failed" ELSE "checked"
    /\ UNCHANGED <<exact,cutover,candidate>>

\* Candidate block classes: 1 before activation, 2 before not-before,
\* 3/4 admissible finalized blocks, 5 after the finalized head.
Cutover(b,write) ==
    /\ Ready /\ status = "verified" /\ activation /\ cutover = 0
    /\ b >= 2 /\ b >= 3 /\ b <= 4
    /\ candidate' = b /\ phase' = IF write THEN "write" ELSE "dry"
    /\ UNCHANGED <<status,activation,exact,cutover>>

Save ==
    /\ phase \in {"dry","write"}
    /\ cutover' = IF phase = "write" THEN candidate ELSE cutover
    /\ phase' = "checked"
    /\ UNCHANGED <<status,activation,exact,candidate>>

RefuseOrFailWrite ==
    /\ phase' = "failed"
    /\ UNCHANGED <<status,activation,exact,cutover,candidate>>

Next ==
    \/ VerifyRuntime \/ RecordActivation \/ Save \/ RefuseOrFailWrite
    \/ \E yes \in BOOLEAN : SourceResult(yes) \/ Settle(yes)
    \/ \E b \in 1..5, w \in BOOLEAN : Cutover(b,w)
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ phase \in Phases /\ status \in {"unverified","runtime","verified"}
    /\ {activation,exact} \subseteq BOOLEAN /\ {candidate,cutover} \subseteq {0,3,4}
    /\ status = "verified" => exact
FixedCutover ==
    [][cutover' # cutover =>
        (cutover = 0 /\ phase = "write" /\ status = "verified" /\
         activation /\ cutover' = candidate /\ candidate \in 3..4)]_vars
RetainActivation == [][activation => activation']_vars
=============================================================================
