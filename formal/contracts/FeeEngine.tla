------------------------------ MODULE FeeEngine ------------------------------
EXTENDS Naturals

\* Project one pool currency onto its own ledger. WETH from conversion goes
\* straight to the settlement vault without increasing the pending WETH.
Assets == {"WETH","MUSE","priced","unpriced"}
Metered == {"WETH","priced"}
VARIABLES asset, quoteOK, cash, pushed, seized, pending, claimed, synced,
          stale, opening, quota, used, burned, automation, converted, wethOut, forwarded
book == <<cash, pending, claimed, synced>>
window == <<stale, opening, quota, used>>
outputs == <<burned, automation, converted, wethOut, forwarded>>
vars == <<asset, quoteOK, pushed, seized, book, window, outputs>>

Init ==
    /\ asset \in Assets /\ quoteOK = TRUE
    /\ pushed = 0 /\ seized = 0 /\ cash = 0 /\ pending = 0 /\ claimed = 0 /\ synced = 0
    /\ stale = TRUE /\ opening = 0 /\ quota = 0 /\ used = 0
    /\ burned = 0 /\ automation = 0 /\ converted = 0 /\ wethOut = 0 /\ forwarded = 0

Environment ==
    /\ UNCHANGED <<asset, pending, claimed, synced, opening, quota, used, outputs>>
    /\ \/ /\ stale' = TRUE /\ UNCHANGED <<cash, pushed, seized, quoteOK>>
       \/ /\ asset \in Metered /\ quoteOK' = ~quoteOK
          /\ UNCHANGED <<cash, pushed, seized, stale>>
       \/ /\ pushed = 0 /\ pushed' \in {1,10} /\ cash' = cash + pushed'
          /\ UNCHANGED <<seized, stale, quoteOK>>
       \/ /\ seized = 0 /\ cash > 0 /\ cash' = cash - 1 /\ seized' = 1
          /\ UNCHANGED <<pushed, stale, quoteOK>>

\* _syncWindow runs before credit; elapsed boundaries saturate to one bit.
Meter(d) ==
    LET reset == stale \/ (quota = 0 /\ used = 0 /\ pending = 0) IN
    /\ stale' = FALSE /\ opening' = IF reset THEN pending ELSE opening
    /\ quota' = IF reset THEN pending \div 10 ELSE quota
    /\ used' = IF reset THEN d ELSE used + d

Credit(d, manager) ==
    /\ d > 0 /\ Meter(0)
    /\ IF manager
       THEN /\ claimed + d <= 20 /\ claimed' = claimed + d
            /\ cash' = cash + d /\ UNCHANGED synced
       ELSE /\ cash = pending + d /\ synced' = synced + d
            /\ UNCHANGED <<claimed, cash>>
    /\ pending' = pending + d
    /\ UNCHANGED <<asset, quoteOK, pushed, seized, outputs>>

\* Successful transfers have passed exact-delta checks. For conversion,
\* quoteOK summarizes feed, burn quote, deadline and route eligibility.
Spend(d, out) ==
    /\ cash >= pending /\ d <= pending /\ pending' = pending - d /\ cash' = cash - d
    /\ IF asset \in Metered
       THEN quoteOK /\ Meter(d) /\ used' <= quota'
       ELSE UNCHANGED window
    /\ burned' = burned + (IF asset = "MUSE" THEN d ELSE 0)
    /\ automation' = automation + (IF asset = "unpriced" THEN d ELSE 0)
    /\ converted' = converted + (IF asset = "priced" THEN d ELSE 0)
    /\ wethOut' = wethOut + out
    /\ forwarded' = forwarded + out + (IF asset = "WETH" THEN d ELSE 0)
    /\ UNCHANGED <<asset, quoteOK, pushed, seized, claimed, synced>>

\* forwardClaimedWeth may refresh its window without forwarding anything.
Refresh ==
    /\ asset = "WETH" /\ pending \in 1..9 /\ stale /\ Meter(0)
    /\ UNCHANGED <<asset, quoteOK, pushed, seized, book, outputs>>

Next == Environment \/ Refresh
        \/ (\E d \in {9,10,11,20} : Credit(d,TRUE))
        \/ (cash > pending /\ Credit(cash - pending,FALSE))
        \/ (\E d \in 1..(IF asset \in Metered THEN 3 ELSE pending),
               out \in (IF asset = "priced" THEN 1..2 ELSE {0}) : Spend(d,out))
Spec == Init /\ [][Next]_vars

Accounting ==
    /\ {cash, pending, claimed, synced, used, quota} \subseteq 0..30
    /\ claimed + synced + wethOut = pending + burned + automation + converted + forwarded
    /\ cash + seized + synced = pending + pushed
    /\ (asset # "MUSE" => burned = 0) /\ (asset # "unpriced" => automation = 0)
    /\ (asset # "priced" => converted = 0 /\ wethOut = 0)
    /\ (asset # "WETH" => forwarded = wethOut)
    /\ (converted > 0 <=> wethOut > 0)

WindowLimit ==
    /\ quota = opening \div 10 /\ used <= quota
    /\ (asset \in Metered /\ ~stale => opening <= pending + used)

TransferRules ==
    [][ /\ (pending' < pending =>
               /\ cash >= pending /\ cash' >= pending'
               /\ (asset \in Metered =>
                   /\ quoteOK
                   /\ used' = (IF stale THEN 0 ELSE used) + (pending - pending')
                   /\ (stale => opening' = pending)))
        /\ (~stale => quota' = quota)
        /\ (pending' > pending /\ stale => opening' = pending) ]_vars
=============================================================================
