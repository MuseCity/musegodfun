----------------------------- MODULE ClientSession -----------------------------
EXTENDS Naturals

\* Deployment, not RPC chainId. A fork and a mainnet instance of one
\* deployment are separate runs; the wallet may also be on another chain.
Deployments == {4663, 8453}
Pages == {"explore", "create", "rewards", "buyback", "token", "musegod", "nft", "404"}
Wallets == Deployments \cup {0, 1} \* absent / other chain
VARIABLES page, chain, load, dataChain, obsolete, connect, wallet, account
vars == <<page, chain, load, dataChain, obsolete, connect, wallet, account>>
session == <<connect, wallet, account>>
view == <<page, chain, load, dataChain, obsolete>>

Init ==
    /\ page = "explore" /\ chain = 4663 /\ load = "reading"
    /\ dataChain = 0 /\ obsolete = FALSE
    /\ connect = "off" /\ account = FALSE /\ wallet = 0

\* A popstate with no chain keeps the selection, except buyback (4663).
\* Bare token paths normalize to Robinhood. Routes below are canonical.
Navigate(p, d) ==
    /\ (p = "musegod" => d = 4663)
    /\ page' = p /\ chain' = d
    /\ load' = "reading" /\ dataChain' = IF d = chain THEN dataChain ELSE 0
    /\ obsolete' = (obsolete \/ load = "reading") /\ UNCHANGED session

SwitchNetwork ==
    \E d \in Deployments \ {chain} :
        Navigate(IF page \in {"token", "musegod", "nft"} THEN "create" ELSE page, d)

ReadConfig ==
    /\ load = "reading" /\ load' \in {"ready", "retry", "error"}
    /\ dataChain' = IF load' = "ready" THEN chain ELSE dataChain
    /\ UNCHANGED <<page, chain, obsolete, session>>

DiscardOld == obsolete /\ obsolete' = FALSE /\ UNCHANGED <<page, chain, load, dataChain, session>>

SelectProvider ==
    /\ connect # "asking" /\ connect' = "asking"
    /\ wallet' = 0 /\ account' = FALSE /\ UNCHANGED view

\* accountsChanged/chainChanged supersede select; the complementary
\* lookup may complete later. Only a current epoch can return a pair.
Resolve ==
    /\ connect \in {"asking", "provider"}
    /\ connect' = "provider" /\ account' \in BOOLEAN /\ wallet' \in Wallets
    /\ UNCHANGED view

Disconnect ==
    /\ connect' = "off" /\ wallet' = 0 /\ account' = FALSE /\ UNCHANGED view

Next == (\E p \in Pages, d \in Deployments : Navigate(p,d))
        \/ SwitchNetwork \/ ReadConfig \/ DiscardOld
        \/ SelectProvider \/ Resolve \/ Disconnect

TypeOK ==
    /\ page \in Pages /\ chain \in Deployments /\ dataChain \in Deployments \cup {0}
    /\ load \in {"reading", "ready", "error", "retry"} /\ obsolete \in BOOLEAN
    /\ connect \in {"off", "asking", "provider"} /\ wallet \in Wallets /\ account \in BOOLEAN
ScopedResult == dataChain \in {0, chain} /\ (load = "ready" => dataChain = chain)
RouteChain == page = "musegod" => chain = 4663
WalletCoherence == (wallet # 0 \/ account) => connect = "provider"
=============================================================================
