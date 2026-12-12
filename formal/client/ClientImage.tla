----------------------------- MODULE ClientImage -----------------------------
EXTENDS Naturals

\* One image field and at most two outstanding tasks. A replacement
\* invalidates work even while an old pin request is in flight.
Jobs == 1..2
Kinds == {"upload","prefill"}
VARIABLES job, stage, active, field, last
vars == <<job,stage,active,field,last>>
Init ==
    /\ job = [j \in Jobs |-> "none"] /\ stage = [j \in Jobs |-> "idle"]
    /\ active = 0 /\ field \in {"empty","nft","custom"} /\ last = "none"

CurrentKind == IF active = 0 THEN "none" ELSE job[active]

Start(j,k) ==
    /\ stage[j] = "idle"
    /\ (k = "prefill" => field # "custom" /\ CurrentKind # "upload")
    /\ stage' = [stage EXCEPT ![j] = "convert"]
    /\ job' = [job EXCEPT ![j] = k] /\ active' = j
    /\ field' = IF k = "prefill" THEN "empty" ELSE field
    /\ last' = "start"

ManualOrReset ==
    /\ field' \in {"empty","custom","nft"} /\ active' = 0 /\ last' = "edit"
    /\ UNCHANGED <<job,stage>>

ChangeNft ==
    /\ field' = IF field = "nft" THEN "empty" ELSE field
    /\ active' = IF CurrentKind = "upload" THEN active ELSE 0
    /\ last' = "changeNft" /\ UNCHANGED <<job,stage>>

Converted(j) ==
    /\ stage[j] = "convert" /\ active = j
    /\ stage' = [stage EXCEPT ![j] = "pin"]
    /\ last' = "converted" /\ UNCHANGED <<active,field,job>>

Finish(j,ok) ==
    /\ stage[j] # "idle" /\ (ok => stage[j] = "pin" \/ active # j)
    /\ stage' = [stage EXCEPT ![j] = "idle"]
    /\ job' = [job EXCEPT ![j] = "none"]
    /\ active' = IF active = j THEN 0 ELSE active
    /\ last' = IF active # j THEN "ignored" ELSE IF ~ok THEN "error" ELSE job[j]
    /\ field' = CASE last' = "prefill" -> "nft"
                 [] last' = "upload" -> "custom"
                 [] OTHER -> field

Next ==
    \/ ManualOrReset \/ ChangeNft
    \/ \E j \in Jobs :
        \/ \E k \in Kinds : Start(j,k)
        \/ Converted(j)
        \/ \E ok \in BOOLEAN : Finish(j,ok)

TypeOK ==
    /\ job \in [Jobs -> Kinds \cup {"none"}] /\ stage \in [Jobs -> {"idle","convert","pin"}]
    /\ active \in 0..2 /\ (active # 0 => stage[active] # "idle")
    /\ field \in {"empty","nft","custom"}
    /\ last \in Kinds \cup {"none","start","edit","changeNft","converted","ignored","error"}
ManualPriority == CurrentKind = "prefill" => field = "empty"
StaleDiscard == [][last' = "ignored" => field' = field /\ active' = active]_vars
=============================================================================
