------------------------------- MODULE FirstBuy ------------------------------
EXTENDS Naturals
Routes == {"wrap","nativeSwap","tokenSwap"}
Answers == {"missing","oneBlock","mismatch","reverted","badEvents","mined"}
\* Input 3. A swap accepts at least 2. Wrap must return exactly 3.
VARIABLES route, approval, expired, receipt, event, net, verdict, output, recovery
quote == <<route,approval,expired>>
proof == <<receipt,event,net,verdict,output,recovery>>
vars == <<quote,proof>>

Clear ==
    /\ receipt = "none" /\ event = 0 /\ net = 0
    /\ verdict = "unchecked" /\ output = 0 /\ recovery = 0
Init == route = "-" /\ approval = FALSE /\ expired = FALSE /\ Clear

\* Read-only indicative prices grant no receipt proof. A valid quote is
\* issued only after network and frozen route checks (see README).
Quote(p) ==
    /\ route' = p /\ approval' = (p = "tokenSwap") /\ expired' = FALSE
    /\ receipt' = "none" /\ event' = 0 /\ net' = 0
    /\ verdict' = "unchecked" /\ output' = 0 /\ recovery' = 0

Expire ==
    /\ route \in Routes /\ ~expired
    /\ expired' = TRUE /\ UNCHANGED <<route,approval,proof>>

Verify(r,x,y) ==
    LET logsOK == IF route = "wrap" THEN x = 3 ELSE x = y /\ y >= 2
        status == CASE r \in {"missing","oneBlock"} -> "pending"
                    [] r = "reverted" -> "reverted"
                    [] r = "mined" /\ logsOK -> "success"
                    [] OTHER -> "unknown"
    IN  /\ route \in Routes
        /\ receipt' = r /\ event' = x /\ net' = y /\ verdict' = status
        /\ output' = IF status = "success" THEN x ELSE 0
        /\ recovery' = 0
        /\ UNCHANGED quote

\* /launch/prepare paymentRecovery re-verifies; eligibility is scoped
\* to the observed receipt, creator, pair and exact draft amount.
Recover(amount,identity) ==
    /\ verdict = "success" /\ identity /\ amount = output
    /\ recovery' = amount
    /\ UNCHANGED <<quote,receipt,event,net,verdict,output>>

Next ==
    \/ \E p \in Routes : Quote(p)
    \/ Expire
    \/ \E r \in Answers, x,y \in 1..3 : Verify(r,x,y)
    \/ \E a \in 1..3, id \in BOOLEAN : Recover(a,id)

TypeOK ==
    /\ route \in Routes \cup {"-"} /\ {expired,approval} \subseteq BOOLEAN
    /\ receipt \in Answers \cup {"none"} /\ {event,net,output,recovery} \subseteq 0..3
    /\ verdict \in {"unchecked","pending","unknown","success","reverted"}
BoundOutput ==
    /\ approval = (route = "tokenSwap")
    /\ (output > 0 <=> verdict = "success")
    /\ output > 0 => (receipt = "mined" /\ output = event /\
        (IF route = "wrap" THEN output = 3 ELSE output = net /\ output >= 2))
    /\ recovery > 0 => (output = recovery /\ receipt = "mined")
PendingIsNotFailure ==
    receipt \in {"missing","oneBlock"} => (verdict = "pending" /\ output = 0)
=============================================================================
