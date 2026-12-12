---------------------------- MODULE EngineJournal -----------------------------
EXTENDS Naturals, Sequences

\* One serialized operator and seven construction stages. A recorded hash
\* and a recorded module address are distinct durability boundaries.
Names == <<"oracle","swapper","executor","assetOracle","vault","forwarder","engine">>
Phases == {"idle","preflight","inspect","signed","journaled","waiting",
           "resume","receipt","runtime","failed","stopped","complete"}
VARIABLES done, phase, mode, receiver, journal, chain, broadcasts
vars == <<done,phase,mode,receiver,journal,chain,broadcasts>>
Init ==
    /\ done = 0 /\ phase = "idle" /\ mode = "verify" /\ receiver = FALSE
    /\ journal = "none" /\ chain = "none" /\ broadcasts = <<>>

Start(m,accountReady) ==
    /\ phase \in {"idle","failed","stopped","complete"}
    /\ mode' = m /\ receiver' = accountReady /\ phase' = "preflight"
    /\ UNCHANGED <<done,journal,chain,broadcasts>>

Move(a,b) ==
    /\ phase = a /\ phase' = b
    /\ UNCHANGED <<done,mode,receiver,journal,chain,broadcasts>>

\* Preflight includes review and fixture rules for this deployment mode.
\* A missing module is never constructed during verification.
Allowed == mode # "verify" /\ (done < 6 \/ (mode = "full" /\ receiver))
Inspect ==
    Move("inspect", CASE done = 7 -> "complete"
                      [] ~Allowed -> "stopped"
                      [] journal # "none" -> "resume"
                      [] OTHER -> "signed")

PersistHash ==
    /\ phase = "signed" /\ phase' = "journaled" /\ journal' = "broadcasting"
    /\ UNCHANGED <<done,mode,receiver,chain,broadcasts>>

Send ==
    /\ phase = "journaled" /\ phase' = "waiting" /\ chain' = "unknown"
    /\ broadcasts' = Append(broadcasts,Names[done+1])
    /\ UNCHANGED <<done,mode,receiver,journal>>

\* The node may learn the outcome after the operator has stopped.
Mined(r) ==
    /\ chain = "unknown" /\ chain' = r
    /\ UNCHANGED <<done,phase,mode,receiver,journal,broadcasts>>

RecordReceipt ==
    /\ phase \in {"waiting","resume"} /\ chain \in {"success","reverted"}
    /\ (phase = "resume" => chain = "success")
    /\ journal' = IF chain = "success" THEN "confirmed" ELSE "reverted"
    /\ phase' = IF chain = "success" THEN "receipt" ELSE "failed"
    /\ UNCHANGED <<done,mode,receiver,chain,broadcasts>>

\* The swapper's event and subsequent clone validation are combined here.
CommitAddress ==
    /\ phase = "runtime" /\ done' = done + 1 /\ phase' = "inspect"
    /\ chain' = "none" /\ journal' = "none"
    /\ UNCHANGED <<mode,receiver,broadcasts>>

\* Includes a failed durable write. A failure after a successful rename
\* is represented by advancing once before stopping.
Stop ==
    /\ phase \notin {"idle","failed","stopped","complete"} /\ phase' = "failed"
    /\ UNCHANGED <<done,mode,receiver,journal,chain,broadcasts>>

Next ==
    \/ \E m \in {"verify","bootstrap","full"}, r \in BOOLEAN : Start(m,r)
    \/ Move("preflight","inspect") \/ Inspect \/ PersistHash \/ Send
    \/ \E r \in {"success","reverted"} : Mined(r)
    \/ RecordReceipt \/ Move("receipt","runtime") \/ CommitAddress \/ Stop
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ done \in 0..7 /\ phase \in Phases /\ receiver \in BOOLEAN
    /\ mode \in {"verify","bootstrap","full"}
    /\ journal \in {"none","broadcasting","confirmed","reverted"}
    /\ chain \in {"none","unknown","success","reverted"}
NoRepeatedStage ==
    /\ Len(broadcasts) \in {done,done+1} /\ Len(broadcasts) <= 7
    /\ \A i \in 1..Len(broadcasts) : broadcasts[i] = Names[i]
JournalBeforeSend ==
    [][Len(broadcasts') > Len(broadcasts) =>
        (journal = "broadcasting" /\ mode # "verify" /\
          (done # 6 \/ (mode = "full" /\ receiver)))]_vars
CommitAfterConfirmation ==
    [][done' > done => (journal = "confirmed" /\ chain = "success")]_vars
=============================================================================
