----------------------------- MODULE ClientDraft -----------------------------
EXTENDS Naturals

\* One editor with arbitrary concurrent stored updates. Split decision
\* from write: actual localStorage offers no compare-and-set.
Drafts == {"blank", "textA", "textB", "pendingNFT", "muse", "otherNFT"}
Blank == {"blank", "pendingNFT"}
Nft == {"pendingNFT", "muse", "otherNFT"}
VARIABLES form, basis, stored, step, nftCheck, fee, saving
vars == <<form,basis,stored,step,nftCheck,fee,saving>>
Ready == form \notin Nft \/ (nftCheck /\ (form = "muse" \/ fee))
Entry(d) == IF d \in Nft THEN "nft" ELSE "identity"
Init ==
    /\ form = "blank" /\ basis = "blank" /\ stored = "blank"
    /\ step = "identity" /\ nftCheck = FALSE /\ fee = FALSE /\ saving = FALSE

Decision ==
    IF stored = basis THEN IF form = basis THEN "unchanged" ELSE "write"
    ELSE IF form # basis /\ (form \notin Blank \/ stored \in Blank) THEN "write"
    ELSE IF step = "review" \/ form = "pendingNFT"
            \/ (form \in {"muse","otherNFT"} /\ stored = "pendingNFT")
         THEN "hold" ELSE "adopt"

OtherTab == stored' \in Drafts /\ UNCHANGED <<form,basis,step,nftCheck,fee,saving>>
StartSave ==
    /\ ~saving /\ Decision = "write" /\ saving' = TRUE
    /\ UNCHANGED <<form,basis,stored,step,nftCheck,fee>>
Write ==
    /\ saving /\ stored' = form /\ basis' = form /\ saving' = FALSE
    /\ UNCHANGED <<form,step,nftCheck,fee>>
Adopt ==
    /\ ~saving /\ Decision = "adopt"
    /\ form' = stored /\ basis' = stored /\ step' = Entry(stored)
    /\ nftCheck' = FALSE /\ fee' = FALSE /\ UNCHANGED <<stored,saving>>

Edit ==
    /\ ~saving /\ form' \in Drafts /\ step' = Entry(form')
    /\ nftCheck' = FALSE /\ fee' = FALSE /\ UNCHANGED <<basis,stored,saving>>

CheckNft ==
    /\ ~saving /\ step = "nft" /\ form \in {"muse","otherNFT"}
    /\ nftCheck' \in BOOLEAN /\ fee' \in BOOLEAN
    /\ UNCHANGED <<form,basis,stored,step,saving>>

Move ==
    /\ ~saving
    /\ step' \in CASE step = "nft" -> IF Ready THEN {"identity"} ELSE {"nft"}
                   [] step = "identity" -> {"economics",Entry(form)}
                   [] step = "economics" -> IF Ready /\ form # "blank" THEN {"review","identity",Entry(form)}
                                            ELSE {"identity",Entry(form)}
                   [] OTHER -> {"economics"}
    /\ UNCHANGED <<form,basis,stored,nftCheck,fee,saving>>

Next == OtherTab \/ StartSave \/ Write \/ Adopt \/ Edit \/ CheckNft \/ Move
TypeOK ==
    /\ form \in Drafts /\ basis \in Drafts /\ stored \in Drafts
    /\ step \in {"identity","nft","economics","review"}
    /\ nftCheck \in BOOLEAN /\ fee \in BOOLEAN /\ saving \in BOOLEAN
ReviewGate == step = "review" => Ready /\ form # "blank"
AdoptionSafety == step = "review" => Decision # "adopt"
BlankProtection == (stored # basis /\ stored \notin Blank /\ form \in Blank) => Decision # "write"
=============================================================================
