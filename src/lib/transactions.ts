import { encodeFunctionData, isAddress, type Address, type Hash } from "viem";
import type { BuybackBatch, BuybackStepKind } from "./buyback";
import { deploymentChain, ROBINHOOD_BUNDLER, sameAddress, type RuntimeConfig } from "./config";
import { MUSEGOD } from "./musegod";
import { assertFirstBuyPaymentQuote, type FirstBuyPaymentQuote } from "./first-buy-payment";
import { bundlerAbi } from "./first-buy-lock";
export type Transaction = {
  hash: Hash;
  chainId: number;
  deploymentChainId?: 8453 | 4663;
  account: Address;
  action: "launch" | "approval" | "swap" | "claim" | "recovered" | "buyback" | "engine" | "fee" | "treasury";
  status: "pending" | "success" | "failed" | "cancelled" | "replaced";
  at: number;
  replacement?: Hash;
  planId?: Hash;
  intentId?: string;
  tokenAddress?: Address;
  registered?: boolean;
  batchId?: string;
  buybackKind?: "approval" | "deposit" | "burn";
  nonce?: number;
  musegodRecovery?: {
    to: Address;
    dataHash: Hash;
    value: string;
    fromBlock: string;
    checkedBlock?: string;
  };
  firstBuyPayment?: FirstBuyPaymentQuote;
  firstBuyClaim?: { token: Address; bundler: Address; data: `0x${string}` };
};
function unresolved(row: Transaction) {
  return row.status === "pending" || !row.registered && (row.action === "launch" && ["success", "cancelled", "replaced"].includes(row.status) ||
    !!(row.firstBuyPayment || row.firstBuyClaim || row.action === "buyback") && ["success", "cancelled", "replaced"].includes(row.status));
}
export function validMusegodRecovery(row: Pick<Transaction, "action" | "chainId" | "deploymentChainId" | "musegodRecovery">) {
  const metadata = row.musegodRecovery;
  if (!metadata || (row.chainId !== 4663 && !(row.chainId === 31337 && row.deploymentChainId === 4663)) ||
    !["approval", "swap"].includes(row.action) ||
    typeof metadata.to !== "string" || metadata.to.toLowerCase() !==
      (row.action === "approval" ? MUSEGOD.token : MUSEGOD.router).toLowerCase() ||
    typeof metadata.dataHash !== "string" || !/^0x[0-9a-f]{64}$/i.test(metadata.dataHash) ||
    typeof metadata.value !== "string" || !/^(?:0|[1-9]\d{0,77})$/.test(metadata.value) ||
    typeof metadata.fromBlock !== "string" || !/^\d{1,20}$/.test(metadata.fromBlock) ||
    (metadata.checkedBlock !== undefined && (typeof metadata.checkedBlock !== "string" || !/^\d{1,20}$/.test(metadata.checkedBlock) ||
      BigInt(metadata.checkedBlock) < BigInt(metadata.fromBlock)))) return false;
  return BigInt(metadata.value) < 2n ** 256n;
}
// Each broadcast has its own key. A second tab can never replace the whole
// recovery history with its own stale snapshot.
const transactionPrefix = "musegod.transactions.v2.";
const settledLimit = 200;
function transactionKey({ chainId, deploymentChainId, hash }: Pick<Transaction, "chainId" | "deploymentChainId" | "hash">) {
  const network = chainId === 31337 ? `31337.${deploymentChainId ?? 8453}` : chainId;
  return `${transactionPrefix}${network}.${hash.toLowerCase()}`;
}
function readTransaction(key: string): Transaction | undefined {
  try {
    const row: Transaction = JSON.parse(localStorage.getItem(key) || "null");
    if (!row || typeof row.hash !== "string" || !/^0x[0-9a-f]{64}$/i.test(row.hash) ||
      ![8453, 31337, 4663].includes(row.chainId) ||
      (row.deploymentChainId !== undefined && (![8453, 4663].includes(row.deploymentChainId) ||
        (row.chainId !== 31337 && row.deploymentChainId !== row.chainId))) ||
      typeof row.account !== "string" || !/^0x[0-9a-f]{40}$/i.test(row.account) ||
      !["pending", "success", "failed", "cancelled", "replaced"].includes(row.status) ||
      !["launch", "approval", "swap", "claim", "recovered", "buyback", "engine", "fee", "treasury"].includes(row.action) ||
      !Number.isFinite(row.at) || key !== transactionKey(row)) return;
    if (row.action === "buyback" && (typeof row.batchId !== "string" || !/^[a-zA-Z0-9-]{1,80}$/.test(row.batchId) ||
      !["approval", "deposit", "burn"].includes(row.buybackKind ?? "") ||
      row.chainId !== (row.buybackKind === "burn" ? 4663 : 8453))) return;
    if (row.firstBuyPayment !== undefined) {
      try {
        assertFirstBuyPaymentQuote(row.firstBuyPayment, Date.now(), true);
        const chain = row.chainId === 31337 ? row.deploymentChainId ?? 8453 : row.chainId;
        if (row.action !== "swap" || row.firstBuyPayment.chainId !== chain || !sameAddress(row.firstBuyPayment.account, row.account))
          throw new Error("Invalid payment transaction context");
      } catch { delete row.firstBuyPayment; }
    }
    if (row.firstBuyClaim !== undefined) {
      const claim = row.firstBuyClaim;
      if (row.action !== "claim" || !claim || typeof claim.token !== "string" || !isAddress(claim.token, { strict: false }) ||
        typeof claim.bundler !== "string" || !sameAddress(claim.bundler, ROBINHOOD_BUNDLER) ||
        claim.data !== encodeFunctionData({ abi: bundlerAbi, functionName: "claim", args: [claim.token] }))
        delete row.firstBuyClaim;
    }
    if (row.musegodRecovery !== undefined) {
      if (!validMusegodRecovery(row)) delete row.musegodRecovery;
      else if (!Number.isSafeInteger(row.nonce) || row.nonce! < 0) delete row.nonce;
    }
    return row;
  } catch {
    // Corruption in one row must not hide the others.
    return;
  }
}
function chronological(a: Transaction, b: Transaction) {
  return a.at - b.at || transactionKey(a).localeCompare(transactionKey(b));
}
function readHistory() {
  const keys = new Set<string>();
  for (let i = 0; i < localStorage.length; i++) {
    const key = localStorage.key(i);
    if (key?.startsWith(transactionPrefix)) keys.add(key);
  }
  const recovery: Transaction[] = [], settled: Transaction[] = [];
  for (const key of keys) {
    const row = readTransaction(key);
    if (row) (unresolved(row) ? recovery : settled).push(row);
  }
  return { recovery, settled: settled.sort(chronological) };
}
export function transactions(): Transaction[] {
  try {
    const { recovery, settled } = readHistory();
    return [...settled.slice(-settledLimit), ...recovery].sort(chronological);
  } catch {
    return [];
  }
}
export function transactionMatchesConfig(
  transaction: Pick<Transaction, "chainId" | "deploymentChainId">,
  config: Pick<RuntimeConfig, "chainId" | "mode" | "deploymentChainId">,
) {
  return transaction.chainId === config.chainId &&
    (config.mode !== "fork" || (transaction.deploymentChainId ?? 8453) === deploymentChain(config));
}
export function isUnresolvedFirstBuyClaim(row: Transaction, token: Address, account: Address,
  config: Pick<RuntimeConfig, "chainId" | "mode" | "deploymentChainId">) {
  return !!row.firstBuyClaim && sameAddress(row.firstBuyClaim.token, token) && sameAddress(row.account, account) &&
    transactionMatchesConfig(row, config) &&
    (row.status === "pending" || (!row.registered && (row.status === "cancelled" || row.status === "replaced")));
}
export function assertTransactionStorage() {
  const probe = "musegod.transactions.probe";
  localStorage.setItem(probe, "1");
  localStorage.removeItem(probe);
}
export function saveTransaction(tx: Transaction) {
  localStorage.setItem(transactionKey(tx), JSON.stringify(tx));
  if (!unresolved(tx) && localStorage.length > settledLimit) {
    // Prune only settled keys. Recheck each candidate because another tab
    // may have re-opened it for recovery since the scan.
    for (const row of readHistory().settled.slice(0, -settledLimit)) {
      const key = transactionKey(row);
      const current = readTransaction(key);
      if (current && current.at === row.at && !unresolved(current)) localStorage.removeItem(key);
    }
  }
  window.dispatchEvent(new Event("musegod:transactions"));
}
export function updateTransaction(
  hash: Hash,
  chainId: number,
  patch: Partial<Transaction>,
  deploymentChainId?: 8453 | 4663,
) {
  const tx = readTransaction(transactionKey({ hash, chainId, deploymentChainId }));
  if (tx) saveTransaction({ ...tx, ...patch });
}
export function applyBuybackRecovery(batch: BuybackBatch, kind: BuybackStepKind, submittedHash: Hash) {
  const proof = batch.cancellations?.find((p) => p.kind === kind && p.verifiedCanonical === true &&
    p.hash.toLowerCase() === submittedHash.toLowerCase() && Number.isSafeInteger(p.nonce) && p.nonce >= 0);
  if (!proof) return false;
  const chainId = kind === "burn" ? 4663 : 8453;
  for (const row of transactions().filter((t) => t.action === "buyback" && t.batchId === batch.id &&
    t.buybackKind === kind && t.chainId === chainId && t.nonce === proof.nonce &&
    t.account.toLowerCase() === batch.quote.treasury.toLowerCase())) {
    updateTransaction(row.hash, chainId, {
      status: proof.status === "reverted" ? "failed" : "cancelled",
      replacement: row.hash.toLowerCase() === proof.hash.toLowerCase() ? undefined : proof.hash,
      registered: true,
    });
  }
  return true;
}
