------------------------- MODULE BaseJournal -------------------------
EXTENDS Naturals
\* One Base source task. Enumerate interruptions between each durable write.
VARIABLES pc, disk, remote, sent, consumed, pair, finalized
v == <<pc,disk,remote,sent,consumed,pair,finalized>>
Init == /\ pc = "signed" /\ disk = "empty" /\ remote = "empty"
        /\ sent = FALSE /\ consumed = FALSE /\ pair = FALSE /\ finalized = FALSE
Local(s,next) == /\ disk' = s /\ pc' = next /\ UNCHANGED <<remote,sent,consumed,pair,finalized>>
Publish(s,next) == /\ remote' = s /\ pc' = next /\ UNCHANGED <<disk,sent,consumed,pair,finalized>>
Jump(next) == /\ pc' = next /\ UNCHANGED <<disk,remote,sent,consumed,pair,finalized>>
Start == \/ (pc = "signed" /\ Local("unknown","journal"))
         \/ (pc = "journal" /\ Publish("unknown","check"))
         \/ (pc \in {"signed","journal","check"} /\ Local("intent","abandon"))
         \/ (pc = "abandon" /\ Publish("abandoned","finishAbandon"))
         \/ (pc = "finishAbandon" /\ Local("abandoned","restart"))
Broadcast ==
  /\ pc = "check" /\ sent' = TRUE /\ pc' \in {"uncertain","broadcast"}
  /\ UNCHANGED <<disk,remote,consumed,pair,finalized>>
Persist == \/ (pc = "broadcast" /\ Local("broadcast","record"))
           \/ (pc = "record" /\ Publish("broadcast","restart"))
           \/ (pc = "uncertain" /\ Local("unknown","recordUnknown"))
           \/ (pc = "recordUnknown" /\ Publish("unknown","restart"))
Crash == /\ pc \in {"signed","journal","check","abandon","finishAbandon","uncertain","broadcast","record","recordUnknown"}
         /\ Jump("restart")
Restart ==
  /\ pc = "restart"
  /\ pair' = (disk = "abandoned" /\ remote = "abandoned")
  /\ pc' = IF disk = "empty" THEN "unused"
           ELSE IF disk = "abandoned" /\ remote = "abandoned" THEN "unused" ELSE "unknown"
  /\ UNCHANGED <<disk,remote,sent,consumed,finalized>>
Isolated == {"evidence_pending","asset_failed"}
Success == {"claimed","synced","released"}
Mined == Success \cup Isolated \cup {"cancelled","reverted"}
Reconcile(outcome) ==
  /\ pc \in Mined \cup {"reorg","unknown"} /\ sent
  /\ (~finalized \/ pc \in Isolated)
  /\ (finalized => outcome \in Success \cup Isolated)
  /\ (pc \in Isolated => outcome \notin {"cancelled","reverted"})
  /\ pc' = IF outcome = "missing" THEN (IF consumed THEN "reorg" ELSE "unknown") ELSE outcome
  /\ consumed' = (consumed \/ outcome # "missing")
  /\ UNCHANGED <<disk,remote,sent,pair,finalized>>
Finalize == /\ pc \in Mined /\ finalized' = TRUE
            /\ UNCHANGED <<pc,disk,remote,sent,consumed,pair>>
RetainedHeader ==
  /\ pc \in Isolated /\ Jump("evidence_pending")
Next == RetainedHeader \/ Start \/ Broadcast \/ Persist \/ Crash \/ Restart \/ Finalize
        \/ (\E out \in Mined \cup {"missing"} : Reconcile(out))
        \/ ((pc \in {"unused","unknown"} \/ finalized) /\ UNCHANGED v)
DurableBeforeSend == sent => (disk \in {"unknown","broadcast"} /\ remote \in {"unknown","broadcast"})
ReleaseUnsent == pc = "unused" => (~sent /\ (disk = "empty" \/ pair))
EvidenceIsLocal == pc \in Isolated => consumed /\ sent
FinalOutcome == finalized => pc \in Mined /\ consumed
Spec == Init /\ [][Next]_v
=============================================================================
