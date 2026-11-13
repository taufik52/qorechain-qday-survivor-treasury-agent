// Q-Day Survivor Treasury Agent — configuration + minimal ABIs.
//
// The agent executes the owner's DCA plan on the QoreChain testnet EVM
// (chain id 9800). It never holds the owner's key in production: the owner
// signs each DCA intent (EIP-712) and hands the signature to the agent.
// DEMO MODE (this repo, testnet throwaway keys only): the owner key lives in
// .env as OWNER_PRIVATE_KEY and the agent signs intents locally, so the full
// loop can run unattended. Never do this with real funds.

export const EVM_RPC = "https://evm-testnet.qore.host";
export const REST = "https://api-testnet.qore.host";
export const CHAIN_ID = 9800;

// Fest fUSD ERC-20 on the testnet EVM (docs: dashboard/faucet).
export const FUSD = "0x97143B771D34ddb9130b807b135Ae675A5a963CA" as const;

// DCA plan: buy fUSD with this much QOR per step (<= vault maxPerTx).
export const DCA_AMOUNT_QOR = process.env.DCA_AMOUNT_QOR ?? "2";
// The agent accepts at most this much slippage vs the live router quote
// (must stay inside the vault's maxSlippageBps rule, 100 bps = 1%).
export const AGENT_SLIPPAGE_BPS = 50n;
// Intent validity after signing.
export const INTENT_TTL_SECONDS = 600n;

export const VAULT_ABI = [
  {
    type: "function",
    name: "executeDca",
    stateMutability: "nonpayable",
    inputs: [
      {
        name: "intent",
        type: "tuple",
        components: [
          { name: "amountIn", type: "uint256" },
          { name: "minOut", type: "uint256" },
          { name: "deadline", type: "uint256" },
          { name: "nonce", type: "uint256" },
        ],
      },
      { name: "ownerSignature", type: "bytes" },
    ],
    outputs: [{ name: "amountOut", type: "uint256" }],
  },
  { type: "function", name: "owner", stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
  { type: "function", name: "agent", stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
  { type: "function", name: "router", stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
  { type: "function", name: "tokenOut", stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
  { type: "function", name: "paused", stateMutability: "view", inputs: [], outputs: [{ type: "bool" }] },
  { type: "function", name: "lastDcaAt", stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "spentToday", stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  {
    type: "function",
    name: "remainingDailyBudget",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "rules",
    stateMutability: "view",
    inputs: [],
    outputs: [
      { name: "maxPerTx", type: "uint256" },
      { name: "maxPerDay", type: "uint256" },
      { name: "minInterval", type: "uint256" },
      { name: "maxSlippageBps", type: "uint256" },
    ],
  },
  {
    type: "function",
    name: "usedNonces",
    stateMutability: "view",
    inputs: [{ name: "", type: "uint256" }],
    outputs: [{ type: "bool" }],
  },
] as const;

export const ROUTER_ABI = [
  {
    type: "function",
    name: "getAmountOut",
    stateMutability: "view",
    inputs: [{ name: "amountIn", type: "uint256" }],
    outputs: [{ name: "amountOut", type: "uint256" }],
  },
] as const;

export const ERC20_ABI = [
  {
    type: "function",
    name: "balanceOf",
    stateMutability: "view",
    inputs: [{ name: "account", type: "address" }],
    outputs: [{ type: "uint256" }],
  },
  {
    type: "function",
    name: "decimals",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "uint8" }],
  },
] as const;

export const EIP712_DOMAIN = {
  name: "QDaySurvivorTreasury",
  version: "1",
} as const;

export const DCA_INTENT_TYPES = {
  DcaIntent: [
    { name: "amountIn", type: "uint256" },
    { name: "minOut", type: "uint256" },
    { name: "deadline", type: "uint256" },
    { name: "nonce", type: "uint256" },
  ],
} as const;
