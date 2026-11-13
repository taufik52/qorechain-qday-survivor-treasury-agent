/**
 * Q-Day Survivor Treasury Agent — off-chain DCA executor.
 *
 * One run = at most one DCA step. It is cron-friendly: run it every hour and
 * it only acts when the vault's rules say a step is due (minInterval passed,
 * daily budget left, vault not paused). `--loop` repeats the check.
 *
 * What the agent does, in order:
 *   1. Read the vault (rules, last execution, daily spend, pause state).
 *   2. Skip quietly when no step is due — no transaction, no noise.
 *   3. Quote the router and build an owner-signed EIP-712 DCA intent
 *      (amount, minOut, deadline, one-time nonce). DEMO MODE: the intent is
 *      signed locally with OWNER_PRIVATE_KEY (testnet throwaway key only).
 *      PRODUCTION: the owner signs in QoreX and drops the signed intent at
 *      `agent/intent.json`; the agent then only submits it (see README).
 *   4. Make sure a scoped EVM authorisation window is open (allowedTargets
 *      = the vault only). The window is opened with the post-quantum key, so
 *      a leaked classical agent key cannot open one — and cannot transact
 *      outside the vault even inside an open window.
 *   5. Submit `executeDca` as the agent key and log the receipt.
 *
 * The agent key can never steal funds: the vault enforces the owner's
 * spending rules on-chain, delivers swap output to the vault (never to the
 * caller), and the owner can pause / revoke the agent / close the window.
 */
import { execFile } from "node:child_process";
import { readFile, writeFile, mkdir } from "node:fs/promises";
import { promisify } from "node:util";
import {
  createPublicClient,
  createWalletClient,
  http,
  parseEther,
  formatEther,
  type Address,
  type Hex,
} from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { fetchEvmWindow } from "@qorechain/sdk";
import {
  AGENT_SLIPPAGE_BPS,
  CHAIN_ID,
  DCA_AMOUNT_QOR,
  DCA_INTENT_TYPES,
  EIP712_DOMAIN,
  ERC20_ABI,
  EVM_RPC,
  INTENT_TTL_SECONDS,
  REST,
  ROUTER_ABI,
  VAULT_ABI,
} from "./config.js";

const execFileAsync = promisify(execFile);

const qoreTestnet = {
  id: CHAIN_ID,
  name: "QoreChain Diana Testnet",
  nativeCurrency: { name: "QOR", symbol: "QOR", decimals: 18 },
  rpcUrls: { default: { http: [EVM_RPC] } },
} as const;

type Intent = { amountIn: bigint; minOut: bigint; deadline: bigint; nonce: bigint };

async function loadVaultAddress(): Promise<Address> {
  const fromEnv = (process.env.VAULT_ADDRESS ?? "").trim();
  if (/^0x[0-9a-fA-F]{40}$/.test(fromEnv)) return fromEnv as Address;
  const raw = await readFile(new URL("../deployments/testnet.json", import.meta.url), "utf8");
  const { vault } = JSON.parse(raw) as { vault: string };
  if (!/^0x[0-9a-fA-F]{40}$/.test(vault)) throw new Error("No vault address: set VAULT_ADDRESS or deploy first.");
  return vault as Address;
}

async function loadNonce(): Promise<bigint> {
  try {
    const raw = await readFile(new URL("./state.json", import.meta.url), "utf8");
    const { nonce } = JSON.parse(raw) as { nonce: string };
    return BigInt(nonce) + 1n;
  } catch {
    // First run: time-based nonce (unique per millisecond, plus a random tail).
    return BigInt(Date.now()) * 1000n + BigInt(Math.floor(Math.random() * 1000));
  }
}

async function saveNonce(nonce: bigint): Promise<void> {
  await writeFile(
    new URL("./state.json", import.meta.url),
    JSON.stringify({ nonce: nonce.toString(), updatedAt: new Date().toISOString() }, null, 2),
  );
}

async function ensureWindow(vault: Address): Promise<void> {
  // Mirror scripts/window.ts account derivation: mnemonic first (the PQC
  // key comes from the same mnemonic), else PRIVATE_KEY + recovery code.
  const { deriveUnifiedAccount, unifiedAccountFromSeed } = await import("@qorechain/sdk");
  const mnemonic = (process.env.QORE_MNEMONIC ?? "").trim();
  const acc = mnemonic
    ? await deriveUnifiedAccount(mnemonic, 0)
    : unifiedAccountFromSeed(
        Uint8Array.from(Buffer.from(((process.env.PRIVATE_KEY ?? "").trim()).slice(2), "hex")),
        { recoveryCode: (process.env.QORE_PQC_RECOVERY_CODE ?? "").trim() || undefined },
      );
  const w = await fetchEvmWindow({ rest: REST, address: acc.cosmos });
  if (w.found && w.live && BigInt(w.remainingTxs) >= 1n && BigInt(w.remainingBlocks) > 10n) {
    console.log(`window: live, ${w.remainingTxs} txs / ${w.remainingBlocks} blocks left`);
    return;
  }
  console.log("window: missing or exhausted — opening a vault-scoped window (PQ-signed)...");
  const { stdout } = await execFileAsync("npm", ["run", "window", "--silent", "--", "open-scoped"], {
    env: { ...process.env, VAULT_ADDRESS: vault },
  });
  console.log(stdout.trim());
}

async function step(): Promise<"executed" | "skipped"> {
  const vaultAddress = await loadVaultAddress();
  const agentKey = (process.env.PRIVATE_KEY ?? "").trim();
  if (!/^0x[0-9a-fA-F]{64}$/.test(agentKey)) throw new Error("Set PRIVATE_KEY (agent key) in .env");
  const agent = privateKeyToAccount(agentKey as Hex);

  const publicClient = createPublicClient({ chain: qoreTestnet, transport: http() });
  const wallet = createWalletClient({ account: agent, chain: qoreTestnet, transport: http() });

  const [owner, agentOnChain, router, tokenOut, paused, lastDcaAt, spentToday, remaining, rules] =
    await Promise.all([
      publicClient.readContract({ address: vaultAddress, abi: VAULT_ABI, functionName: "owner" }),
      publicClient.readContract({ address: vaultAddress, abi: VAULT_ABI, functionName: "agent" }),
      publicClient.readContract({ address: vaultAddress, abi: VAULT_ABI, functionName: "router" }),
      publicClient.readContract({ address: vaultAddress, abi: VAULT_ABI, functionName: "tokenOut" }),
      publicClient.readContract({ address: vaultAddress, abi: VAULT_ABI, functionName: "paused" }),
      publicClient.readContract({ address: vaultAddress, abi: VAULT_ABI, functionName: "lastDcaAt" }),
      publicClient.readContract({ address: vaultAddress, abi: VAULT_ABI, functionName: "spentToday" }),
      publicClient.readContract({ address: vaultAddress, abi: VAULT_ABI, functionName: "remainingDailyBudget" }),
      publicClient.readContract({ address: vaultAddress, abi: VAULT_ABI, functionName: "rules" }),
    ]);

  console.log(`vault: ${vaultAddress} owner=${owner} agent=${agentOnChain} paused=${paused}`);
  console.log(
    `rules: maxPerTx=${formatEther(rules[0])} QOR maxPerDay=${formatEther(rules[1])} QOR ` +
      `minInterval=${rules[2]}s maxSlippage=${rules[3]}bps`,
  );
  console.log(`spentToday=${formatEther(spentToday)} QOR remaining=${formatEther(remaining)} QOR`);

  if (paused) {
    console.log("skip: vault paused by owner.");
    return "skipped";
  }
  if (agentOnChain.toLowerCase() !== agent.address.toLowerCase()) {
    console.log(`skip: this key (${agent.address}) is not the vault agent.`);
    return "skipped";
  }
  const now = BigInt(Math.floor(Date.now() / 1000));
  if (now < lastDcaAt + rules[2]) {
    console.log(`skip: minInterval not reached (last DCA ${lastDcaAt}, next after ${lastDcaAt + rules[2]}).`);
    return "skipped";
  }
  const planned = parseEther(DCA_AMOUNT_QOR);
  const amountIn = planned < rules[0] ? planned : rules[0];
  const amount = amountIn < remaining ? amountIn : remaining;
  if (amount <= 0n) {
    console.log("skip: daily budget exhausted.");
    return "skipped";
  }
  const vaultQor = await publicClient.getBalance({ address: vaultAddress });
  if (vaultQor < amount) {
    console.log(`skip: vault holds ${formatEther(vaultQor)} QOR, needs ${formatEther(amount)}.`);
    return "skipped";
  }

  const quote = (await publicClient.readContract({
    address: router,
    abi: ROUTER_ABI,
    functionName: "getAmountOut",
    args: [amount],
  })) as bigint;
  const minOut = (quote * (10_000n - AGENT_SLIPPAGE_BPS)) / 10_000n;
  const nonce = await loadNonce();
  const intent: Intent = { amountIn: amount, minOut, deadline: now + INTENT_TTL_SECONDS, nonce };
  console.log(
    `intent: ${formatEther(amount)} QOR -> min ${minOut} fUSD-base (quote ${quote}), ` +
      `deadline +${INTENT_TTL_SECONDS}s, nonce ${nonce}`,
  );

  // --- Owner signature (authenticated messaging) -------------------------
  let signature: Hex;
  const intentFile = process.env.INTENT_FILE ?? "";
  if (intentFile) {
    const { signature: s } = JSON.parse(await readFile(intentFile, "utf8")) as { signature: Hex };
    signature = s;
    console.log(`signature: loaded owner-signed intent from ${intentFile}`);
  } else {
    // DEMO MODE ONLY: sign with the throwaway owner key from .env. When the
    // vault owner IS the agent key (demo deployment), the agent key signs.
    const ownerKey =
      (process.env.OWNER_PRIVATE_KEY ?? "").trim() ||
      ((owner as string).toLowerCase() === agent.address.toLowerCase() ? agentKey : "");
    if (!/^0x[0-9a-fA-F]{64}$/.test(ownerKey)) {
      throw new Error(
        "No owner signature: set OWNER_PRIVATE_KEY (demo only, testnet throwaway) or INTENT_FILE with a signed intent.",
      );
    }
    const ownerAccount = privateKeyToAccount(ownerKey as Hex);
    if (ownerAccount.address.toLowerCase() !== (owner as string).toLowerCase()) {
      throw new Error(`OWNER_PRIVATE_KEY (${ownerAccount.address}) is not the vault owner (${owner}).`);
    }
    signature = await ownerAccount.signTypedData({
      domain: { ...EIP712_DOMAIN, chainId: CHAIN_ID, verifyingContract: vaultAddress },
      types: DCA_INTENT_TYPES,
      primaryType: "DcaIntent",
      message: intent,
    });
    console.log("signature: owner-signed intent (demo mode, OWNER_PRIVATE_KEY).");
  }

  await ensureWindow(vaultAddress);

  const hash = await wallet.writeContract({
    address: vaultAddress,
    abi: VAULT_ABI,
    functionName: "executeDca",
    args: [intent, signature],
  });
  console.log(`submitted: ${hash}`);
  const receipt = await publicClient.waitForTransactionReceipt({ hash });
  console.log(`confirmed: block ${receipt.blockNumber} status=${receipt.status}`);
  if (receipt.status !== "success") throw new Error(`executeDca reverted in ${hash}`);
  await saveNonce(nonce);

  const [qorAfter, fusdAfter] = await Promise.all([
    publicClient.getBalance({ address: vaultAddress }),
    publicClient.readContract({ address: tokenOut, abi: ERC20_ABI, functionName: "balanceOf", args: [vaultAddress] }),
  ]);
  console.log(`vault now: ${formatEther(qorAfter)} QOR, ${fusdAfter} fUSD-base`);
  await mkdir(new URL("./runs", import.meta.url), { recursive: true }).catch(() => undefined);
  await writeFile(
    new URL(`./runs/${Date.now()}.json`, import.meta.url),
    JSON.stringify(
      { tx: hash, block: receipt.blockNumber.toString(), amountIn: amount.toString(), minOut: minOut.toString(), nonce: nonce.toString(), at: new Date().toISOString() },
      null,
      2,
    ),
  );
  return "executed";
}

async function main(): Promise<void> {
  const loop = process.argv.includes("--loop");
  const intervalMin = Number(process.env.AGENT_INTERVAL_MIN ?? "60");
  for (;;) {
    try {
      const res = await step();
      console.log(`step: ${res}`);
    } catch (err) {
      console.error("step failed:", err instanceof Error ? err.message : err);
    }
    if (!loop) return;
    console.log(`sleeping ${intervalMin}m...`);
    await new Promise((r) => setTimeout(r, intervalMin * 60_000));
  }
}

main().catch((err: unknown) => {
  console.error(err instanceof Error ? err.message : err);
  process.exit(1);
});
