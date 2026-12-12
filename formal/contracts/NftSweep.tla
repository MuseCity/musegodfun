----------------------------- MODULE NftSweep -------------------------------
EXTENDS Naturals

\* One NFT key, one pool. Balance-based receipts can precede CREATE2.
Tokens == {"ETH","ERC20"}
Treasuries == {"missing","proxy","initialized","existing"}
Zero == [t \in Tokens |-> 0]
VARIABLES deployed, owner, treasury, phase, receipts, cash, sent
vars == <<deployed, owner, treasury, phase, receipts, cash, sent>>

Init ==
    /\ deployed = FALSE /\ owner \in {1,2} /\ treasury = "missing" /\ phase = "idle"
    /\ receipts = Zero /\ cash = Zero /\ sent = Zero

Deploy ==
    /\ phase = "idle" /\ deployed' = TRUE
    /\ UNCHANGED <<owner, treasury, phase, receipts, cash, sent>>
Outside ==
    /\ phase = "idle"
    /\ \/ /\ owner' = 3 - owner /\ UNCHANGED treasury
       \/ /\ treasury \in {"missing","proxy"} /\ treasury' \in {"proxy","existing"}
          /\ UNCHANGED owner
    /\ UNCHANGED <<phase, deployed, receipts, cash, sent>>

\* Both sources are attempted even if the first failed or returned no fees.
\* Zero models the projected effect of a skipped pool or failed call.
Receive(next, eth, erc) ==
    LET d == [t \in Tokens |-> IF t = "ETH" THEN eth ELSE erc] IN
    /\ \A t \in Tokens : receipts[t] + d[t] <= 2
    /\ phase' = next
    /\ cash' = [t \in Tokens |-> cash[t] + d[t]]
    /\ receipts' = [t \in Tokens |-> receipts[t] + d[t]]
    /\ UNCHANGED <<deployed, owner, treasury, sent>>

BeginSweep ==
    /\ phase = "idle" /\ deployed /\ phase' = "initializer"
    /\ UNCHANGED <<deployed, owner, treasury, receipts, cash, sent>>
Activate ==
    /\ \/ /\ phase = "create" /\ phase' = "initialize"
          /\ treasury' \in (IF treasury = "missing" THEN {"missing","proxy"} ELSE {treasury})
       \/ /\ phase = "initialize" /\ phase' = "ETH"
          /\ treasury' \in (IF treasury = "proxy" THEN {"proxy","initialized"} ELSE {treasury})
    /\ UNCHANGED <<deployed, owner, receipts, cash, sent>>

\* Per-token self-call; skipping a token or a failed transfer keeps its balance.
Forward(t, next) ==
    /\ phase = t /\ phase' = next
    /\ \/ UNCHANGED <<cash, sent>>
       \/ /\ treasury # "missing"
          /\ sent' = [sent EXCEPT ![t] = @ + cash[t]]
          /\ cash' = [cash EXCEPT ![t] = 0]
    /\ UNCHANGED <<deployed, owner, treasury, receipts>>

Next ==
    \/ Deploy \/ Outside \/ BeginSweep \/ Activate
    \/ (\E x,y \in 0..1 :
          \/ (phase = "idle" /\ Receive("idle",x,y))
          \/ (phase = "initializer" /\ Receive("rehype",x,y))
          \/ (phase = "rehype" /\ Receive("create",x,y)))
    \/ Forward("ETH","ERC20") \/ Forward("ERC20","idle")
Spec == Init /\ [][Next]_vars

TreasuryAccounting ==
    /\ treasury \in Treasuries /\ (phase # "idle" => deployed)
    /\ \A t \in Tokens :
          /\ receipts[t] \in 0..2 /\ cash[t] + sent[t] = receipts[t]
          /\ (sent[t] # 0 => deployed /\ treasury # "missing")
SweepRules ==
    [][ /\ (deployed => deployed')
        /\ (treasury \in {"initialized","existing"} => treasury' = treasury)
        /\ (owner # owner' => UNCHANGED <<treasury, cash, sent>>)
        /\ \A t \in Tokens : sent'[t] # sent[t] =>
             (phase = t /\ treasury # "missing" /\ cash'[t] = 0) ]_vars
=============================================================================
