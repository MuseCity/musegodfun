----------------------------- MODULE ClientTrade -----------------------------
EXTENDS Naturals

\* Actual MUSEGOD panel uses lifi=false. Assumes tradeEnabled, matching
\* account/network, sufficient funds and successful pre-send guards.
Phases == {"input","fetch","fresh","expired","manual","approve","sign",
           "pending","success","unknown","failed"}
VARIABLES side, phase, budget, high, ack, allowance, visible
vars == <<side,phase,budget,high,ack,allowance,visible>>
Init ==
    /\ side \in {"buy","sell"} /\ phase = "input" /\ budget = 0
    /\ high = FALSE /\ ack = FALSE /\ allowance \in BOOLEAN /\ visible = TRUE

\* New valid input key (or a changed wallet after outstanding UI work).
Change ==
    /\ side' \in {"buy","sell"} /\ phase' = "input" /\ budget' = 0
    /\ high' = FALSE /\ ack' = FALSE /\ allowance' \in BOOLEAN /\ UNCHANGED visible
ToggleVisibility ==
    /\ visible' = ~visible
    /\ phase' = IF phase = "fetch" THEN "input" ELSE phase
    /\ UNCHANGED <<side,budget,high,ack,allowance>>
Auto ==
    /\ visible /\ phase \in {"input","expired"}
    /\ phase' = IF phase = "expired" /\ budget = 3 THEN "manual" ELSE "fetch"
    /\ budget' = IF phase = "expired" /\ budget < 3 THEN budget + 1 ELSE budget
    /\ ack' = FALSE /\ UNCHANGED <<side,high,allowance,visible>>
Manual ==
    /\ visible /\ phase \in {"manual","success","unknown"}
    /\ budget' = IF phase = "manual" THEN budget ELSE 0
    /\ phase' = "fetch" /\ ack' = FALSE /\ UNCHANGED <<side,high,allowance,visible>>
Respond ==
    /\ phase = "fetch" /\ phase' \in {"fresh","manual"} /\ high' \in BOOLEAN
    /\ UNCHANGED <<side,ack,budget,allowance,visible>>
Acknowledge ==
    /\ phase = "fresh" /\ high /\ ack' = ~ack
    /\ UNCHANGED <<side,phase,budget,high,allowance,visible>>
Expire ==
    /\ phase = "fresh" /\ phase' = "expired"
    /\ UNCHANGED <<side,budget,high,ack,allowance,visible>>
Confirm ==
    /\ phase = "fresh" /\ (~high \/ ack)
    /\ phase' = IF side = "sell" /\ ~allowance THEN "approve" ELSE "sign"
    /\ UNCHANGED <<side,budget,high,ack,allowance,visible>>
Approved ==
    /\ phase = "approve" /\ phase' = "sign" /\ allowance' = TRUE
    /\ UNCHANGED <<side,budget,high,ack,visible>>
Settle ==
    /\ phase \in {"approve","sign","pending"}
    /\ phase' \in CASE phase = "pending" -> {"success","unknown"}
                    [] phase = "sign" -> {"pending","failed"}
                    [] OTHER -> {"failed"}
    /\ UNCHANGED <<side,budget,high,ack,allowance,visible>>
Retry ==
    /\ phase = "failed" /\ phase' \in {"fresh","expired"}
    /\ UNCHANGED <<side,budget,high,ack,allowance,visible>>

Next == Change \/ ToggleVisibility \/ Auto \/ Manual \/ Respond \/ Acknowledge
        \/ Expire \/ Confirm \/ Approved \/ Settle \/ Retry

TypeOK ==
    /\ side \in {"buy","sell"} /\ phase \in Phases /\ high \in BOOLEAN
    /\ ack \in BOOLEAN /\ allowance \in BOOLEAN /\ visible \in BOOLEAN
Budget == budget \in 0..3
Acknowledged == phase \in {"approve","sign","pending","success","unknown"} /\ high => ack
SaleApproval == side = "sell" /\ phase \in {"sign","pending","success","unknown"} => allowance
NeverAutoRepeat == phase \in {"success","unknown"} => ~ENABLED Auto
=============================================================================
