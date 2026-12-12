--------------------------- MODULE OperatorChecks ----------------------------
EXTENDS Naturals

Commands == {"guard","localGuard","collectorPreflight","collectorVerify",
             "baseRead","baseRecord","firstFlow","sourceFork","database",
             "robinhood","logos","website"}
Phases == {"idle","identity","dependencies","local","firstCheck","secondCheck",
           "write","checks","cleanup","report","passed","failed"}
VARIABLES cmd, phase, stale, record, cleanupNeeded, legs
vars == <<cmd,phase,stale,record,cleanupNeeded,legs>>
Init ==
    /\ cmd = "guard" /\ phase = "idle" /\ record = FALSE
    /\ stale = FALSE /\ cleanupNeeded = FALSE /\ legs = 0

Start(c) ==
    /\ phase \in {"idle","passed","failed"}
    /\ cmd' = c /\ phase' = "identity" /\ stale' = FALSE
    /\ cleanupNeeded' = FALSE /\ legs' = 0
    /\ UNCHANGED record

Move(a,b) ==
    /\ phase = a /\ phase' = b
    /\ UNCHANGED <<cmd,stale,record,cleanupNeeded,legs>>

Inspect ==
    /\ phase = "dependencies"
    /\ phase' = CASE cmd \in {"sourceFork","localGuard"} -> "local"
                  [] cmd = "baseRecord" -> "firstCheck"
                  [] cmd \in {"firstFlow","database"} -> "checks"
                  [] OTHER -> "report"
    /\ cleanupNeeded' = (cmd \in {"database","sourceFork"})
    /\ UNCHANGED <<cmd,record,stale,legs>>

\* Another writer may change the expected private record between read
\* and compare-and-set. The two anchor checks must both have passed.
CompetingWrite ==
    /\ phase \in {"firstCheck","secondCheck","write"}
    /\ stale' = TRUE /\ UNCHANGED <<cmd,phase,record,cleanupNeeded,legs>>

CAS ==
    /\ phase = "write"
    /\ phase' = IF stale THEN "failed" ELSE "report"
    /\ record' = (record \/ ~stale)
    /\ UNCHANGED <<cmd,stale,cleanupNeeded,legs>>

CheckLeg ==
    /\ cmd = "firstFlow" /\ phase = "checks" /\ legs < 6
    /\ legs' = legs+1 /\ UNCHANGED <<cmd,phase,record,stale,cleanupNeeded>>

FinishChecks ==
    /\ phase = "checks" /\ (cmd # "firstFlow" \/ legs = 6)
    /\ phase' = IF cleanupNeeded THEN "cleanup" ELSE "report"
    /\ UNCHANGED <<cmd,stale,record,cleanupNeeded,legs>>

Cleanup ==
    /\ phase = "cleanup" /\ cleanupNeeded' = FALSE /\ phase' = "report"
    /\ UNCHANGED <<cmd,stale,record,legs>>

\* RPC, precondition, cleanup or report failure is a failed command.
\* This is the outcome after any finally-block attempts. A private
\* activation already written before the report is not rolled back.
Fail ==
    /\ phase \notin {"idle","passed","failed"} /\ phase' = "failed"
    /\ UNCHANGED <<cmd,record,stale,cleanupNeeded,legs>>

Next ==
    \/ \E c \in Commands : Start(c)
    \/ Move("identity","dependencies") \/ Inspect
    \/ Move("firstCheck","secondCheck") \/ Move("secondCheck","write")
    \/ CompetingWrite \/ CAS
    \/ Move("local","checks") \/ CheckLeg \/ FinishChecks \/ Cleanup
    \/ Move("report","passed") \/ Fail
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ cmd \in Commands /\ phase \in Phases /\ legs \in 0..6
    /\ {stale,record,cleanupNeeded} \subseteq BOOLEAN
ReportScope ==
    /\ phase = "local" => cmd \in {"localGuard","sourceFork"}
    /\ phase = "passed" => ~cleanupNeeded
    /\ (cmd = "firstFlow" /\ phase = "passed") => legs = 6
    /\ (cmd = "baseRecord" /\ phase = "passed") => (record /\ ~stale)
OnlyExplicitAcceptance ==
    [][record' # record => (cmd = "baseRecord" /\ phase = "write" /\ ~stale)]_vars
=============================================================================
