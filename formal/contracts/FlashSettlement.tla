--------------------------- MODULE FlashSettlement ---------------------------
EXTENDS Naturals

\* Ledger is persistent. tx holds only in-flight deltas from pre-call balances.
\* The vault deposits WETH before flash. Direct executor calls draw on the
\* swapper's own balance instead. There is one unit there initially.
VARIABLES source, approval, forwarded, vault, swapper, spent, burned,
          directBurn, paid, issued, phase, tx
ledger == <<source, approval, forwarded, vault, swapper, spent, burned, directBurn, paid, issued>>
vars == <<ledger, phase, tx>>
Empty == [viaVault |-> FALSE, amount |-> 0, minimum |-> 0,
          active |-> FALSE, callbacks |-> 0, owed |-> 0, output |-> 0,
          weth |-> 0, muse |-> 0, toRouter |-> 0, toSwapper |-> 0]

Init ==
    /\ source = 2 /\ approval = 0 /\ forwarded = 0 /\ vault = 0 /\ swapper = 1
    /\ spent = 0 /\ burned = 0 /\ directBurn = 0 /\ paid = 0 /\ issued = 0
    /\ phase = "idle" /\ tx = Empty

\* 3 represents an over-cap allowance, 4 infinite. Normal ERC20 transferFrom
\* consumes the exact finite approval. The source can revoke or renew it.
Approve ==
    /\ phase = "idle" /\ approval' \in 0..4
    /\ UNCHANGED <<source, forwarded, vault, swapper, spent, burned, directBurn, paid, issued, phase, tx>>
Forward(d) ==
    /\ phase = "idle" /\ d <= source /\ d <= approval /\ approval <= 2
    /\ source' = source - d /\ approval' = approval - d /\ forwarded' = forwarded + d
    /\ vault' = vault + d
    /\ UNCHANGED <<swapper, spent, burned, directBurn, paid, issued, phase, tx>>

\* Eligibility also requires an unexpired request. Vault reservations and
\* price checks are projected onto RollingBudget and QuoteChecks.
Execute(d, viaVault, minimum) ==
    /\ phase = "idle" /\ d <= (IF viaVault THEN vault ELSE swapper)
    /\ phase' = "flash"
    /\ tx' = [Empty EXCEPT !.amount = d, !.viaVault = viaVault,
                           !.minimum = minimum, !.active = TRUE]
    /\ UNCHANGED ledger
Callback(due) ==
    /\ phase = "flash" /\ tx.active /\ tx.callbacks = 0 /\ due > 0
    /\ phase' = "router"
    /\ tx' = [tx EXCEPT !.callbacks = @ + 1, !.owed = due,
                        !.weth = tx.amount, !.toRouter = tx.amount]
    /\ UNCHANGED ledger
Swap(out) ==
    /\ phase = "router" /\ tx.toRouter = tx.amount
    /\ out >= tx.owed + tx.minimum /\ phase' = "repay"
    /\ tx' = [tx EXCEPT !.weth = @ - tx.amount, !.toRouter = 0,
                        !.muse = out, !.output = out, !.toSwapper = tx.owed]
    /\ UNCHANGED ledger
Settle ==
    /\ phase = "repay" /\ tx.callbacks = 1 /\ tx.toSwapper = tx.owed
    /\ phase' = "settled"
    /\ tx' = [tx EXCEPT !.active = FALSE, !.muse = @ - tx.owed, !.toSwapper = 0]
    /\ UNCHANGED ledger
Commit ==
    /\ phase = "settled" /\ tx.muse >= tx.minimum
    /\ tx.weth = 0 /\ tx.toSwapper = 0 /\ tx.toRouter = 0
    /\ tx.muse = tx.output - tx.owed
    /\ IF tx.viaVault
       THEN /\ spent' = spent + tx.amount /\ burned' = burned + tx.owed
            /\ vault' = vault - tx.amount /\ UNCHANGED <<directBurn, swapper>>
       ELSE /\ swapper' = swapper - tx.amount /\ directBurn' = directBurn + tx.owed
            /\ UNCHANGED <<spent, burned, vault>>
    /\ paid' = paid + tx.muse /\ issued' = issued + tx.output
    /\ phase' = "idle" /\ tx' = Empty
    /\ UNCHANGED <<source, approval, forwarded>>
Revert ==
    /\ phase # "idle" /\ phase' = "idle" /\ tx' = Empty
    /\ UNCHANGED ledger

Next ==
    \/ Approve \/ (\E d \in 1..2 : Forward(d))
    \/ (\E d \in 1..2, via \in BOOLEAN, m \in 0..1 : Execute(d,via,m))
    \/ (\E due \in 1..2 : Callback(due)) \/ (\E out \in 1..3 : Swap(out))
    \/ Settle \/ Commit \/ Revert
Spec == Init /\ [][Next]_vars

Conservation ==
    /\ source + forwarded = 2 /\ vault + spent = forwarded /\ swapper \in 0..1
    /\ issued = burned + directBurn + paid
    /\ (spent = 0 <=> burned = 0) /\ (swapper = 1 <=> directBurn = 0)
Protocol ==
    /\ tx.callbacks \in 0..1
    /\ (phase = "idle" => tx = Empty)
    /\ (tx.active <=> phase \in {"flash","router","repay"})
    /\ (phase \in {"router","repay","settled"} <=> tx.callbacks = 1)
    /\ (phase = "settled" =>
            /\ tx.owed > 0 /\ tx.muse + tx.owed = tx.output /\ tx.muse >= tx.minimum
            /\ tx.toRouter + tx.toSwapper + tx.weth = 0)
SettlementRules ==
    [][ /\ (forwarded' > forwarded => approval <= 2 /\ approval + forwarded = approval' + forwarded')
        /\ (issued' > issued =>
             /\ phase = "settled" /\ paid' = paid + tx.muse
             /\ (tx.viaVault <=> spent' > spent))
        /\ (phase # "idle" /\ phase # "settled" => UNCHANGED ledger) ]_vars
=============================================================================
