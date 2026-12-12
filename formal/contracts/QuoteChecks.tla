----------------------------- MODULE QuoteChecks -----------------------------
EXTENDS Naturals

\* Read-only oracle inputs sampled at the boundary of a call. No quote is
\* cached in the contracts. age = 2 is exactly maxAge in this abstraction.
VARIABLES asset, age, health, market, low, high, amount, quote, userMin
vars == <<asset, age, health, market, low, high, amount, quote, userMin>>
Init ==
    /\ asset \in {"WETH","priced","unsupported"} /\ age = 1
    /\ health \in {"ok","paused","invalidRound","invalidEth"}
    /\ market \in {"noLiquidity","invalidObservations","zeroLiquidityDelta","ok"}
    /\ low \in {0,99,100} /\ high \in low..(low+3)
    /\ amount \in {0,1} /\ quote \in {0,1,2,99,100,101} /\ userMin \in {0,100}
\* Changing age alone can invalidate an earlier quote.
Next == /\ age' \in {1, IF age < 3 THEN age + 1 ELSE 3}
        /\ UNCHANGED <<asset, health, market, low, high, amount, quote, userMin>>
Spec == Init /\ [][Next]_vars

AssetOK == amount > 0 /\ (asset = "WETH" \/
           (asset = "priced" /\ age <= 2 /\ health = "ok" /\ quote > 0))
BurnOK == amount > 0 /\ market = "ok" /\ quote >= 2
PriceOK == market \in {"ok","zeroLiquidityDelta"} /\ low > 0 /\
           high - low <= (low * 200) \div 10000

\* The input quote in each predicate is independent. No equality is assumed
\* between WETH and MUSE units.
Floor == quote - (quote \div 100)
Minimum == IF userMin > Floor THEN userMin ELSE Floor
Bounds ==
    /\ (AssetOK /\ asset # "WETH" =>
        /\ health = "ok" /\ age <= 2 /\ asset # "unsupported"
        /\ Minimum >= userMin /\ Minimum * 100 >= 99 * quote /\ Minimum > 0
        /\ (Minimum > userMin => (Minimum - 1) * 100 < 99 * quote))
    /\ (asset = "WETH" => (AssetOK <=> amount > 0))
    /\ (BurnOK => (quote * 985000) \div 1000000 > 0)
    /\ (market = "ok" /\ amount > 0 => (BurnOK <=> quote * 985000 >= 1000000))
    /\ (PriceOK <=> (market \in {"ok","zeroLiquidityDelta"} /\ low > 0 /\ high * 100 <= low * 102))
=============================================================================
