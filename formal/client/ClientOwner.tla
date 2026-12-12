----------------------------- MODULE ClientOwner -----------------------------
EXTENDS Naturals

\* Account-scoped view of an ordinary token or an NFT token.
\* Each run fixes one permission snapshot; switching scope unmounts dialogs.
Roles == {"creator","holder","holderModeOff","delegate","other","fork"}
Actions == {"profile","list","create","revoke","delete"}
VARIABLES role, action, phase, secret, stale, created
vars == <<role,action,phase,secret,stale,created>>

Init ==
    /\ role \in Roles /\ phase = "idle" /\ action = "none"
    /\ secret = FALSE /\ created = FALSE /\ stale \in BOOLEAN

Start(a) ==
    /\ phase = "idle"
    /\ (secret => a \in {"list","revoke"})
    /\ IF a = "profile"
       THEN role \in {"creator","holder","delegate"} /\ ~stale
       ELSE role \in {"creator","holder","holderModeOff"}
    /\ action' = a /\ phase' = IF a \in {"revoke","delete"} THEN "confirm" ELSE "sign"
    /\ UNCHANGED <<role,secret,stale,created>>

Confirm ==
    /\ phase = "confirm" /\ phase' = "sign"
    /\ UNCHANGED <<role,action,secret,stale,created>>

Signed ==
    /\ phase = "sign" /\ phase' = "sending"
    /\ UNCHANGED <<role,action,secret,stale,created>>

Saved ==
    /\ phase = "sending" /\ phase' = "idle"
    /\ secret' = CASE action = "create" -> TRUE
                   [] action = "revoke" -> FALSE
                   [] OTHER -> secret
    /\ created' = (created \/ action = "create")
    /\ UNCHANGED <<role,action,stale>>

Dismiss ==
    /\ phase' = "idle" /\ secret' = FALSE
    /\ UNCHANGED <<role,action,stale,created>>

Failure ==
    /\ phase' = "idle" /\ UNCHANGED <<role,action,secret,stale,created>>
Next == (\E a \in Actions : Start(a)) \/ Confirm \/ Signed \/ Saved \/ Dismiss \/ Failure
TypeOK ==
    /\ action \in Actions \cup {"none"} /\ role \in Roles
    /\ phase \in {"idle","confirm","sign","sending"}
    /\ secret \in BOOLEAN /\ stale \in BOOLEAN /\ created \in BOOLEAN
PostAuthority == action \in Actions \ {"profile"} => role \in {"creator","holder","holderModeOff"}
EditingAuthority == action = "profile" => ~stale /\ role \in {"creator","holder","delegate"}
SecretProvenance == secret => created /\ role \in {"creator","holder","holderModeOff"}
=============================================================================
