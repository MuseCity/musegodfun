------------------------- MODULE PreviewLease -------------------------
EXTENDS Naturals
\* server/app.ts /launch/prepare. One remaining slot, A is finishing while B waits.
VARIABLES owner, stage, renewal, lost, accepted, failedRenewal
v == <<owner, stage, renewal, lost, accepted, failedRenewal>>
Init == /\ owner = "none" /\ stage = "idle" /\ renewal = FALSE
        /\ lost = FALSE /\ accepted = FALSE /\ failedRenewal = FALSE
Start == /\ stage = "idle" /\ owner = "none"
         /\ stage' = "sdk" /\ owner' = "A" /\ UNCHANGED <<renewal,lost,accepted,failedRenewal>>
Renew == /\ stage = "sdk" /\ ~renewal /\ ~lost /\ renewal' = TRUE
         /\ UNCHANGED <<owner, stage, lost, accepted, failedRenewal>>
CompleteRenewal(ok) ==
  /\ renewal /\ renewal' = FALSE /\ (ok => owner # "B")
  /\ owner' = IF ok THEN "A" ELSE owner
  /\ lost' = (lost \/ ~ok) /\ failedRenewal' = (failedRenewal \/ ~ok)
  /\ UNCHANGED <<stage, accepted>>
Expire == /\ owner = "A" /\ owner' = "none"
          /\ UNCHANGED <<stage,renewal,lost,accepted,failedRenewal>>
Compete == /\ owner = "none" /\ owner' = "B"
           /\ UNCHANGED <<stage,renewal,lost,accepted,failedRenewal>>
OtherDone == /\ owner = "B" /\ owner' = "none"
             /\ UNCHANGED <<stage,renewal,lost,accepted,failedRenewal>>
SdkReturns(ok) ==
  /\ stage = "sdk" /\ stage' = IF ok THEN "ready" ELSE "error"
  /\ UNCHANGED <<owner,renewal,lost,failedRenewal,accepted>>
Release ==
  /\ stage \in {"ready","error"} /\ ~renewal
  /\ owner' = IF owner = "A" THEN "none" ELSE owner
  /\ stage' = "responded" /\ accepted' = (stage = "ready" /\ ~lost)
  /\ UNCHANGED <<renewal,lost,failedRenewal>>
Next == Start \/ Renew \/ Expire \/ Compete \/ OtherDone \/ Release
        \/ \E ok \in BOOLEAN : CompleteRenewal(ok) \/ SdkReturns(ok)
Spec == Init /\ [][Next]_v
Released == stage = "responded" => (~renewal /\ owner # "A")
RenewalObserved == failedRenewal = lost
NoSuccessAfterFailedRenewal == (stage = "responded" /\ failedRenewal) => ~accepted
=============================================================================
