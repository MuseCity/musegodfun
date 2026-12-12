------------------------- MODULE SwapCursor -------------------------
EXTENDS Naturals
Kinds == {"v3","v4"}
\* One height, two hashes, one possible log per kind. rank = generation/sequence in lexicographic order.
VARIABLES rank, hash, row, block, final, floor, verifying
v == <<rank,hash,row,block,final,floor,verifying>>
Empty == [k \in Kinds |-> 0]
Init == /\ rank = Empty /\ hash = Empty /\ row = Empty /\ block = 0
        /\ final = FALSE /\ floor = FALSE /\ verifying = 0
Apply(k,h,r,hasLog) ==
  /\ ~floor /\ (~final \/ h = block)
  /\ (r > rank[k] \/ (r = rank[k] /\ h = hash[k]))
  /\ rank' = [rank EXCEPT ![k] = r] /\ hash' = [hash EXCEPT ![k] = h]
  /\ row' = [row EXCEPT ![k] = IF hasLog THEN h ELSE IF h # hash[k] THEN 0 ELSE @]
  /\ block' = h /\ UNCHANGED <<final,floor,verifying>>
ReadHash ==
  /\ verifying = 0 /\ ~final /\ row # Empty /\ ~floor
  /\ verifying' = block /\ UNCHANGED <<rank,hash,row,block,final,floor>>
Verify(canonical) ==
  LET current == verifying = block /\ ~floor
  IN /\ verifying # 0 /\ verifying' = 0
     /\ final' = current
     /\ block' = IF current THEN canonical ELSE block
     /\ row' = [k \in Kinds |-> IF current /\ row[k] # canonical THEN 0 ELSE row[k]]
     /\ UNCHANGED <<hash,rank,floor>>
PruneRow(k) ==
  /\ row[k] # 0 /\ row' = [row EXCEPT ![k] = 0]
  /\ UNCHANGED <<rank,hash,block,final,floor,verifying>>
PruneBlock ==
  /\ ~floor /\ block # 0 /\ block' = 0 /\ UNCHANGED row /\ hash' = Empty /\ rank' = Empty
  /\ final' = FALSE /\ floor' = TRUE /\ UNCHANGED verifying
Next == ReadHash \/ PruneBlock \/ (\E k \in Kinds : PruneRow(k)) \/ (floor /\ verifying = 0 /\ UNCHANGED v)
        \/ (\E k \in Kinds, h \in 1..2, r \in 1..4, hasLog \in BOOLEAN : Apply(k,h,r,hasLog))
        \/ (\E h \in 1..2 : Verify(h))
Spec == Init /\ [][Next]_v
NoResurrection == [][floor => (\A k \in Kinds : row'[k] \in {0,row[k]})]_v
KindIsolation == ~floor => \A k \in Kinds : row[k] # 0 => (rank[k] > 0 /\ hash[k] = row[k])
Finality == final => (\A k \in Kinds : row[k] \in {0,block})
NoReplayBelowFloor == floor => block = 0 /\ rank = Empty /\ ~final
=============================================================================
