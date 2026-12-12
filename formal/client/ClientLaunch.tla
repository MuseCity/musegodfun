----------------------------- MODULE ClientLaunch -----------------------------
EXTENDS Naturals

\* One (account, deployment, intent), conditional on readable storage.
\* Re-open after a timeout never re-enters the ordinary send path.
Kinds == {"plain", "direct", "convert"}
Steps == {"resetRouter", "approveRouter", "pay", "approveGuard", "launch"}
Checks == {"check","routerCleared","routerApproved","guardApproved"}
Phases == Checks \cup {"review", "prepare", "warning", "priced", "reconfirm",
           "wallet", "pending", "recover", "mined", "registered"}
VARIABLES flow, phase, marker, funded, accepted, evidence, consumed
vars == <<flow, phase, marker, funded, accepted, evidence, consumed>>

Init ==
    /\ flow \in Kinds /\ phase = "review" /\ marker = "none"
    /\ funded = FALSE /\ accepted = FALSE /\ evidence = FALSE /\ consumed = FALSE

\* Plain Confirm or automatic first-buy preview. A failure or stale plan
\* goes back for a fresh preview. Rechecking payment must succeed again.
Prepare ==
    /\ phase = "review" /\ phase' = "prepare"
    /\ UNCHANGED <<flow, marker, funded, accepted, evidence, consumed>>

Preview ==
    /\ phase = "prepare"
    /\ phase' \in IF flow = "plain" THEN {"warning","check"} ELSE {"priced","reconfirm"}
    /\ accepted' = (phase' = "check")
    /\ UNCHANGED <<flow, marker, funded, evidence, consumed>>

Accept ==
    /\ phase \in {"warning", "priced", "reconfirm"}
    /\ phase' = "check" /\ accepted' = TRUE
    /\ UNCHANGED <<flow, marker, funded, evidence, consumed>>

PriceMoved ==
    /\ phase \in Checks /\ flow # "plain"
    /\ phase' = "reconfirm" /\ accepted' = FALSE
    /\ UNCHANGED <<flow, marker, funded, evidence, consumed>>

AbandonPreview ==
    /\ phase \in (Checks \cup {"prepare","warning","priced","reconfirm"})
    /\ phase' = "review" /\ accepted' = FALSE
    /\ UNCHANGED <<flow, marker, funded, evidence, consumed>>

\* The allowance read is an external observation. In a conversion,
\* reset nonzero unequal allowance, approve exact amount or pay directly.
Allowed ==
    IF phase = "routerCleared" THEN {"approveRouter"}
    ELSE IF phase = "routerApproved" THEN {"pay"}
    ELSE IF phase = "guardApproved" THEN {"launch"}
    ELSE IF flow = "convert" /\ ~funded THEN {"resetRouter","approveRouter","pay"}
    ELSE IF flow = "plain" THEN {"launch"} ELSE {"approveGuard","launch"}

Broadcast(s) ==
    /\ phase \in Checks /\ accepted /\ s \in Allowed
    /\ marker' = s /\ phase' = "wallet"
    /\ UNCHANGED <<flow, funded, accepted, evidence, consumed>>

WalletAnswer ==
    /\ phase = "wallet" /\ phase' \in {"pending", "recover", "review"}
    /\ marker' = IF phase' = "review" THEN "none" ELSE marker
    /\ accepted' = (phase' # "review")
    /\ UNCHANGED <<flow, funded, evidence, consumed>>

\* Pending includes repriced equivalent calls. Timeout, reload, and
\* waiting for a manually supplied hash all preserve the stored marker.
Resume ==
    /\ phase \in {"pending", "recover"} /\ phase' = "recover"
    /\ UNCHANGED <<flow, marker, funded, accepted, evidence, consumed>>

ProvenFailure ==
    /\ phase \in {"pending","recover"}
    /\ phase' = "review" /\ marker' = "none" /\ accepted' = FALSE
    /\ UNCHANGED <<flow, funded, evidence, consumed>>

ProvenSuccess ==
    /\ phase \in {"pending","recover"}
    /\ funded' = (funded \/ marker = "pay")
    /\ evidence' = (marker = "launch")
    /\ marker' = IF marker = "launch" THEN marker ELSE "none"
    /\ phase' = IF marker = "launch" THEN "mined"
                ELSE IF phase = "recover" THEN "review"
                ELSE CASE marker = "resetRouter" -> "routerCleared"
                       [] marker = "approveRouter" -> "routerApproved"
                       [] marker = "approveGuard" -> "guardApproved"
                       [] OTHER -> "check"
    /\ accepted' = (phase' # "review")
    /\ UNCHANGED <<flow, consumed>>

\* A read or registration failure cannot drop a broadcast. With partial
\* payment evidence the launch may register while its payment stays saved.
Register ==
    /\ phase = "mined" /\ phase' = "registered" /\ marker' = "none"
    /\ consumed' \in IF funded THEN BOOLEAN ELSE {FALSE}
    /\ UNCHANGED <<flow, funded, accepted, evidence>>

Next ==
    \/ Prepare \/ Preview \/ Accept \/ PriceMoved \/ AbandonPreview
    \/ (\E s \in Steps : Broadcast(s))
    \/ WalletAnswer \/ Resume \/ ProvenFailure \/ ProvenSuccess \/ Register
    \/ (phase \in {"mined","registered"} /\ UNCHANGED vars)

TypeOK ==
    /\ phase \in Phases /\ flow \in Kinds /\ marker \in Steps \cup {"none"}
    /\ accepted \in BOOLEAN /\ funded \in BOOLEAN
    /\ evidence \in BOOLEAN /\ consumed \in BOOLEAN
MarkerLifetime == (marker # "none") <=> (phase \in {"wallet","pending","recover","mined"})
VerifiedFunding ==
    /\ (funded => flow = "convert" /\ marker \notin {"resetRouter","approveRouter","pay"})
    /\ (flow = "convert" /\ (marker = "launch" \/ evidence) => funded)
ApprovalOrder ==
    /\ (phase \in {"routerCleared","routerApproved"} => flow = "convert" /\ ~funded)
    /\ (phase = "guardApproved" => flow = "direct" \/ funded)
NoSilentRepricing == marker # "none" => accepted
RegistrationBoundary ==
    /\ (phase = "registered" => evidence)
    /\ (consumed => phase = "registered" /\ funded)
=============================================================================
