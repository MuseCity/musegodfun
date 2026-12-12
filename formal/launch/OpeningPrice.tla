---------------------------- MODULE OpeningPrice -----------------------------
EXTENDS Naturals

\* 15 s ticks; all probes have 4 ticks. A Base reference within 1 tick
\* of expiry is renewed. The two asset legs must retain their own clocks.
VARIABLES chain, phase, weth, buy, sell, fallback, warning
vars == <<chain,phase,weth,buy,sell,fallback,warning>>
Base == chain = 8453
Phases == {"idle","reference","buy","sell","renew","check","advice","ready","failed"}
Dec(t) == IF t = 0 THEN 0 ELSE t - 1
Fresh == buy > 0 /\ sell > 0 /\ (~Base \/ weth > 0)
Init ==
    /\ chain \in {8453,4663} /\ phase = "idle" /\ weth = 0
    /\ buy = 0 /\ sell = 0 /\ fallback = FALSE /\ warning = FALSE

Start ==
    /\ phase \in {"idle","ready","failed"}
    /\ phase' = IF Base THEN "reference" ELSE "buy"
    /\ buy' = 0 /\ sell' = 0 /\ fallback' = FALSE /\ warning' = FALSE
    /\ UNCHANGED <<chain,weth>>

Reference ==
    /\ phase \in {"reference","renew"}
    /\ weth' = IF weth <= 1 THEN 4 ELSE weth
    /\ phase' = IF phase = "reference" THEN "buy" ELSE "check"
    /\ UNCHANGED <<chain,buy,sell,fallback,warning>>

Buy ==
    /\ phase = "buy" /\ buy' = 4 /\ phase' = "sell"
    /\ UNCHANGED <<chain,weth,sell,fallback,warning>>

Sell ==
    /\ phase = "sell" /\ sell' = 4
    /\ phase' = IF Base THEN "renew" ELSE "check"
    /\ UNCHANGED <<chain,weth,buy,fallback,warning>>

NoRoute ==
    /\ phase \in {"buy","sell"}
    /\ phase' = IF Base /\ ~fallback THEN "buy" ELSE "failed"
    /\ fallback' = Base /\ buy' = 0 /\ sell' = 0
    /\ UNCHANGED <<chain,weth,warning>>

\* Invalid identity, budget refusal, malformed quote, timeout, numeric
\* rejection and changed block are terminal for this request.
Abort ==
    /\ phase \in {"reference","buy","sell","renew","check"}
    /\ phase' = "failed"
    /\ UNCHANGED <<chain,weth,buy,sell,fallback,warning>>

Validate ==
    /\ phase = "check" /\ Fresh /\ phase' = "advice"
    /\ UNCHANGED <<chain,weth,buy,sell,fallback,warning>>

Advisory(w) ==
    /\ phase = "advice"
    /\ warning' = w /\ phase' = IF Fresh THEN "ready" ELSE "failed"
    /\ UNCHANGED <<chain,weth,buy,sell,fallback>>

Tick ==
    /\ weth' = Dec(weth) /\ buy' = Dec(buy) /\ sell' = Dec(sell)
    /\ phase' = IF phase = "ready" /\ (buy <= 1 \/ sell <= 1 \/ (Base /\ weth <= 1))
                THEN "failed" ELSE phase
    /\ UNCHANGED <<chain,fallback,warning>>

Next == Start \/ Reference \/ Buy \/ Sell \/ NoRoute \/ Abort \/ Validate
        \/ Tick \/ (\E w \in BOOLEAN : Advisory(w))
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ chain \in {8453,4663} /\ phase \in Phases
    /\ {weth,buy,sell} \subseteq 0..4 /\ {fallback,warning} \subseteq BOOLEAN
ReadyForPrepare == phase = "ready" => Fresh
ProbeOrder ==
    /\ fallback => Base
    /\ sell > 0 => buy <= sell
    /\ ~Base => weth = 0
NeverRenewPair ==
    [][ /\ buy' > buy => phase = "buy"
        /\ sell' > sell => phase = "sell"
        /\ (~fallback /\ fallback') => (phase \in {"buy","sell"} /\ phase' = "buy") ]_vars
=============================================================================
