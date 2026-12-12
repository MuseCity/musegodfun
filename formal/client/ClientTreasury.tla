----------------------------- MODULE ClientTreasury -----------------------------
EXTENDS Naturals

\* NftTreasuryCard when signing is available. One current view, nonempty
\* selected assets and pending fees. Role and lock are UI observations.
Stages == {"absent","deployed","active"}
Calls == {"create","initialize","deposit","withdraw","lock","deployVault","sweep"}
VARIABLES role, treasury, lock, vault, call
vars == <<role,treasury,lock,vault,call>>
Init ==
    /\ role \in {"holder","other","holderless"}
    /\ treasury \in Stages /\ vault \in BOOLEAN
    /\ lock = "unknown" /\ call = "idle"

Read ==
    /\ call = "idle"
    /\ role' \in {"holder","other","holderless"}
    /\ lock' \in IF treasury = "active" THEN {"unknown","locked","open"} ELSE {"unknown"}
    /\ UNCHANGED <<treasury,vault,call>>

Start ==
    /\ call = "idle"
    /\ \/ call' = IF vault THEN "sweep" ELSE "deployVault"
       \/ /\ role # "holderless"
          /\ \/ call' = "deposit"
             \/ (treasury = "absent" /\ call' = "create")
             \/ (treasury = "deployed" /\ call' = "initialize")
             \/ (treasury = "active" /\ role = "holder" /\ lock = "open"
                 /\ call' \in {"withdraw", "lock"})
    /\ UNCHANGED <<role,treasury,lock,vault>>

Confirmed ==
    /\ call # "idle"
    /\ treasury' = CASE call = "create" -> "deployed"
                     [] call = "initialize" -> "active"
                     [] OTHER -> treasury
    /\ vault' = (vault \/ call = "deployVault")
    /\ call' \in CASE call = "create" -> {"initialize"}
                   [] call = "deployVault" -> {"sweep"}
                   [] call = "sweep" -> {"idle","sweep"}
                   [] OTHER -> {"idle"}
    /\ lock' = "unknown" /\ UNCHANGED role

\* Even if the next step fails, already confirmed steps are retained.
Abort ==
    /\ call # "idle" /\ call' = "idle" /\ UNCHANGED <<role,treasury,lock,vault>>
Next == Read \/ Start \/ Confirmed \/ Abort

TypeOK ==
    /\ call \in Calls \cup {"idle"} /\ role \in {"holder","other","holderless"}
    /\ treasury \in Stages /\ vault \in BOOLEAN /\ lock \in {"unknown","locked","open"}
OwnerOnly == call \in {"withdraw","lock"} => role = "holder" /\ lock = "open" /\ treasury = "active"
ActivationOrder ==
    /\ (call = "initialize" => treasury = "deployed")
    /\ (call = "create" => treasury = "absent")
    /\ (lock # "unknown" => treasury = "active")
SweepOrder == call = "sweep" => vault
=============================================================================
