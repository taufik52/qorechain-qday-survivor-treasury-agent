/**
 * Fund the MockSwapRouter with fest fUSD so the vault's DCA swaps can settle.
 *
 * Flow:
 *   1. Read the deployer's ERC-20 fUSD balance (EVM).
 *   2. If it holds >= 500 fUSD, approve the router and fund it. Done.
 *   3. Otherwise check the bank-coin fUSD balance (REST). The faucet pays
 *      bank coins; EVM contracts need the ERC-20 form, so convert with
 *      MsgConvertCoin (/cosmos.evm.erc20.v1.MsgConvertCoin) — a Cosmos-lane
 *      message, hybrid-signed with the ML-DSA-87 key. The SDK registry does
 *      not ship this type, so it is registered here from its protobuf shape
 *      (coin=1, receiver=2, sender=3). A 1-fUSD probe conversion runs first,
 *      exactly as the docs advise ("confirm with a small amount first").
 *   4. If conversion is impossible from here, print the exact fallback
 *      (qorechaind CLI / dashboard) and exit non-zero.
 *
 * Prerequisites: deployer funded with test QOR (faucet) + PQC key registered
 * (`npm run window register`). The ERC-20 approve + fund calls are EVM
 * transactions, so a window is opened first (`npm run window open`).
 */
import { execFile } from "node:child_process";
import { readFile } from "node:fs/promises";
import { promisify } from "node:util";
import { createPublicClient, createWalletClient, http, type Address, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { StargateClient } from "@cosmjs/stargate";
import { Registry } from "@cosmjs/proto-signing";
import protobuf from "protobufjs";
import {
  EthNativeSigner,
  deriveUnifiedAccount,
  fetchPqcStatus,
  isRegisteredPqcKey,
  getNetwork,
} from "@qorechain/sdk";
import { CHAIN_ID, EVM_RPC, FUSD, REST } from "../agent/config.js";
import { ERC20_ABI } from "../agent/config.js";

const execFileAsync = promisify(execFile);

const FUSD_DENOM = `erc20:${FUSD}`;
const FUND_AMOUNT = 500_000_000n; // 500 fUSD (6 decimals)
const PROBE_AMOUNT = 1_000_000n; // 1 fUSD probe conversion

const qoreTestnet = {
  id: CHAIN_ID,
  name: "QoreChain Diana Testnet",
  nativeCurrency: { name: "QOR", symbol: "QOR", decimals: 18 },
  rpcUrls: { default: { http: [EVM_RPC] } },
} as const;

const ROUTER_ABI = [
  {
    type: "function",
    name: "fund",
    stateMutability: "nonpayable",
    inputs: [{ name: "amount", type: "uint256" }],
    outputs: [],
  },
  {
    type: "function",
    name: "tokenOut",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "address" }],
  },
] as const;

async function loadDeployment(): Promise<{ router: Address; vault: Address; deployer: Address }> {
  const raw = await readFile(new URL("../deployments/testnet.json", import.meta.url), "utf8");
  const d = JSON.parse(raw) as { router: string; vault: string; deployer: string };
  return { router: d.router as Address, vault: d.vault as Address, deployer: d.deployer as Address };
}

async function bankBalance(qor1: string, denom: string): Promise<bigint> {
  const res = await fetch(`${REST}/cosmos/bank/v1beta1/balances/${qor1}`);
  if (!res.ok) throw new Error(`bank balances query failed: HTTP ${res.status}`);
  const body = (await res.json()) as { balances: { denom: string; amount: string }[] };
  const row = body.balances.find((b) => b.denom === denom);
  return row ? BigInt(row.amount) : 0n;
}

function convertCoinRegistry(): Registry {
  const root = protobuf.Root.fromJSON({
    nested: {
      cosmos: {
        nested: {
          evm: {
            nested: {
              erc20: {
                nested: {
                  v1: {
                    nested: {
                      MsgConvertCoin: {
                        fields: {
                          coin: { type: "Coin", id: 1 },
                          receiver: { type: "string", id: 2 },
                          sender: { type: "string", id: 3 },
                        },
                      },
                      Coin: {
                        fields: {
                          denom: { type: "string", id: 1 },
                          amount: { type: "string", id: 2 },
                        },
                      },
                    },
                  },
                },
              },
            },
          },
        },
      },
    },
  });
  const type = root.lookupType("cosmos.evm.erc20.v1.MsgConvertCoin");
  const generated = {
    // Registry.encode() calls encode(value).finish() itself, so this must
    // return the Writer — NOT the finished Uint8Array (that was the bug:
    // `.finish()` here made Registry call `.finish()` on a Uint8Array).
    encode: (msg: unknown, writer: protobuf.Writer = protobuf.Writer.create()) =>
      type.encode(msg as Record<string, unknown>, writer),
    decode: (input: Uint8Array, length?: number) => type.decode(input, length),
    fromPartial: (obj: Record<string, unknown>) => type.fromObject(obj),
  };
  // The custom registry only needs this one message: the convert tx carries
  // nothing else. EthNativeSigner encodes messages through it.
  return new Registry([["/cosmos.evm.erc20.v1.MsgConvertCoin", generated as never]]);
}

async function convertCoin(amount: bigint): Promise<string> {
  const mnemonic = (process.env.QORE_MNEMONIC ?? "").trim();
  if (!mnemonic) throw new Error("QORE_MNEMONIC is required for the Cosmos-lane conversion.");
  const acc = await deriveUnifiedAccount(mnemonic, 0);
  const net = getNetwork("testnet");
  const pqc = await fetchPqcStatus({ rest: net.endpoints.rest, address: acc.cosmos });
  if (!pqc.registered || !isRegisteredPqcKey(pqc, acc.pqc.publicKey)) {
    throw new Error("PQC key not registered for this account — run: npm run window register");
  }
  const registry = convertCoinRegistry();
  const signer = new EthNativeSigner(acc, { signMode: "hybrid", rest: net.endpoints.rest, registry });
  const transport = await StargateClient.connect(net.endpoints.rpc);
  try {
    const res = await fetch(`${net.endpoints.rest}/cosmos/auth/v1beta1/accounts/${acc.cosmos}`);
    if (!res.ok) throw new Error(`account query failed: HTTP ${res.status}`);
    const body = (await res.json()) as { account?: { base_account?: Record<string, string> } & Record<string, string> };
    // REST returns BaseAccount fields directly on `account` (no base_account
    // wrapper); window.ts reads the same shape. The old code only looked
    // under base_account, so sequence came back 0 and the broadcast failed
    // with "account sequence mismatch".
    const base = body.account?.base_account ?? body.account ?? {};
    const tx = await signer.signAndBroadcast(transport, {
      chainId: net.chainId,
      accountNumber: BigInt(base.account_number ?? "0"),
      sequence: BigInt(base.sequence ?? "0"),
      fee: { amount: [{ denom: "uqor", amount: "60000" }], gas: "600000" },
      messages: [
        {
          typeUrl: "/cosmos.evm.erc20.v1.MsgConvertCoin",
          value: {
            coin: { denom: FUSD_DENOM, amount: amount.toString() },
            receiver: acc.evm,
            sender: acc.cosmos,
          },
        },
      ],
    });
    return tx.transactionHash;
  } finally {
    transport.disconnect();
  }
}

async function main(): Promise<void> {
  const { router, deployer } = await loadDeployment();
  const key = (process.env.PRIVATE_KEY ?? "").trim();
  if (!/^0x[0-9a-fA-F]{64}$/.test(key)) throw new Error("Set PRIVATE_KEY in .env");
  const account = privateKeyToAccount(key as Hex);
  if (account.address.toLowerCase() !== deployer.toLowerCase()) {
    throw new Error(`PRIVATE_KEY (${account.address}) is not the deployer (${deployer}).`);
  }
  const publicClient = createPublicClient({ chain: qoreTestnet, transport: http() });
  const wallet = createWalletClient({ account, chain: qoreTestnet, transport: http() });

  const erc20Bal = (await publicClient.readContract({
    address: FUSD,
    abi: ERC20_ABI,
    functionName: "balanceOf",
    args: [deployer],
  })) as bigint;
  console.log(`ERC-20 fUSD balance: ${erc20Bal} base units (${Number(erc20Bal) / 1e6} fUSD)`);

  if (erc20Bal < FUND_AMOUNT) {
    const mnemonic = (process.env.QORE_MNEMONIC ?? "").trim();
    const acc = mnemonic ? await deriveUnifiedAccount(mnemonic, 0) : null;
    const bankBal = acc ? await bankBalance(acc.cosmos, FUSD_DENOM) : 0n;
    console.log(`bank-coin fUSD balance: ${bankBal} base units (${Number(bankBal) / 1e6} fUSD)`);
    if (bankBal <= 0n) {
      console.error(
        "No fUSD anywhere. Claim the faucet first:\n" +
          "  1. Sign in at https://dashboard.qorechain.io/faucet\n" +
          `  2. Paste the deployer address ${acc?.cosmos ?? deployer}\n` +
          "  3. Request Tokens (100 QOR + 1000 fUSD + 0.5 fETH + 0.02 fBTC)\n" +
          "  4. Re-run: npm run fund-router",
      );
      process.exit(1);
    }
    console.log(`converting probe ${PROBE_AMOUNT} base units (1 fUSD) bank -> ERC-20...`);
    const probeTx = await convertCoin(PROBE_AMOUNT);
    console.log(`probe tx: ${probeTx}`);
    const afterProbe = (await publicClient.readContract({
      address: FUSD,
      abi: ERC20_ABI,
      functionName: "balanceOf",
      args: [deployer],
    })) as bigint;
    if (afterProbe < PROBE_AMOUNT) throw new Error("Probe conversion did not land — aborting before the big one.");
    console.log(`probe landed: ERC-20 fUSD now ${afterProbe} base units. Converting the rest...`);
    const rest = bankBal - PROBE_AMOUNT >= FUND_AMOUNT ? FUND_AMOUNT : bankBal - PROBE_AMOUNT;
    if (rest > 0n) {
      const tx = await convertCoin(rest);
      console.log(`convert tx: ${tx}`);
    }
  }

  const finalBal = (await publicClient.readContract({
    address: FUSD,
    abi: ERC20_ABI,
    functionName: "balanceOf",
    args: [deployer],
  })) as bigint;
  if (finalBal < FUND_AMOUNT) throw new Error(`Only ${finalBal} fUSD (ERC-20) — need ${FUND_AMOUNT}.`);
  console.log(`opening an EVM window for approve + fund...`);
  await execFileAsync("npm", ["run", "window", "--silent", "--", "open"], { env: process.env });
  const approveTx = await wallet.writeContract({
    address: FUSD,
    abi: [
      {
        type: "function",
        name: "approve",
        stateMutability: "nonpayable",
        inputs: [
          { name: "spender", type: "address" },
          { name: "amount", type: "uint256" },
        ],
        outputs: [{ type: "bool" }],
      },
    ] as const,
    functionName: "approve",
    args: [router, FUND_AMOUNT],
  });
  console.log(`approve tx: ${approveTx}`);
  await publicClient.waitForTransactionReceipt({ hash: approveTx });
  const fundTx = await wallet.writeContract({
    address: router,
    abi: ROUTER_ABI,
    functionName: "fund",
    args: [FUND_AMOUNT],
  });
  console.log(`fund tx: ${fundTx}`);
  const receipt = await publicClient.waitForTransactionReceipt({ hash: fundTx });
  console.log(`router funded with ${FUND_AMOUNT} fUSD-base (500 fUSD). status=${receipt.status}`);
}

main().catch((err: unknown) => {
  console.error(err instanceof Error ? err.message : err);
  process.exit(1);
});
