----------------------------- MODULE ClientApi -----------------------------
EXTENDS Naturals

\* src/lib/api.ts and src/components/TurnstileGate.tsx, one path.
Modes == {"once", "retryable", "noRetry", "automaticQuote"}
VARIABLES mode, phase, attempts, token, kept, challenged
vars == <<mode, phase, attempts, token, kept, challenged>>

Init ==
    /\ mode = "once" /\ phase = "idle" /\ attempts = 0
    /\ token = "none" /\ kept = FALSE /\ challenged = FALSE

Call(m) ==
    /\ phase = "idle" /\ mode' = m /\ phase' = "fetch"
    /\ token' = IF m = "once" /\ kept THEN "cached" ELSE "none"
    /\ kept' = (m # "once" /\ kept)
    /\ attempts' = 1 /\ challenged' = FALSE

\* Retryable route, 429 or 503, delay <= 3s. Long waits and
\* NFT_LIST_UNAVAILABLE follow Return, as do non-retryable failures.
CapacityRetry ==
    /\ phase = "fetch" /\ mode = "retryable" /\ attempts < 3
    /\ attempts' = attempts + 1
    /\ UNCHANGED <<mode, phase, token, kept, challenged>>

Prompt ==
    /\ phase = "fetch" /\ mode # "automaticQuote"
    /\ (token = "none" \/ mode = "once")
    /\ phase' = "prompt"
    /\ UNCHANGED <<mode, attempts, token, kept, challenged>>

Solve ==
    /\ phase = "prompt" /\ challenged' = TRUE
    /\ IF mode = "once"
       THEN /\ phase' = "idle" /\ kept' = TRUE /\ UNCHANGED <<attempts, token>>
       ELSE /\ phase' = "fetch" /\ token' = "live"
            /\ attempts' = attempts + 1 /\ UNCHANGED kept
    /\ UNCHANGED mode

WidgetRetry ==
    /\ phase \in {"prompt", "widgetError"}
    /\ phase' \in {"prompt", "widgetError"}
    /\ UNCHANGED <<mode, attempts, token, kept, challenged>>

Return ==
    /\ phase # "idle" /\ phase' = "idle"
    /\ UNCHANGED <<mode, attempts, token, kept, challenged>>

Expire == kept /\ kept' = FALSE /\ UNCHANGED <<mode, phase, attempts, token, challenged>>
Next == (\E m \in Modes : Call(m)) \/ CapacityRetry \/ Prompt \/ Solve
        \/ WidgetRetry \/ Return \/ Expire

TypeOK ==
    /\ mode \in Modes /\ phase \in {"idle", "fetch", "prompt", "widgetError"}
    /\ attempts \in 0..4 /\ token \in {"none", "cached", "live"}
    /\ kept \in BOOLEAN /\ challenged \in BOOLEAN
OneShot == mode \in {"once", "automaticQuote"} => attempts <= 1
RetryBudget == attempts <= (IF mode = "retryable" THEN 3 ELSE 1)
                           + (IF challenged THEN 1 ELSE 0)
TokenOrigin ==
    /\ (token = "cached" => mode = "once")
    /\ (token = "live" => challenged /\ mode \in {"retryable", "noRetry"})
    /\ (mode = "automaticQuote" => ~challenged)
=============================================================================
