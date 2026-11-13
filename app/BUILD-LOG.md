# BUILD-LOG — Q-Day Survivor Treasury Agent

Build: 14 Nov 2026, 00:42–01:20 WIB. Builder: Muse (agent) under Cipoz's
order "Gas bangun keduanya" (14 Nov 00:42 WIB). Track: Post-Quantum AI
Agents, QoreChain Build Before Q Day (deadline 2 Dec 2026).

## What was verified live (not assumed)

- **Scaffold:** `create-qorechain-dapp@0.14.0`, template `foundry`,
  network testnet, npm. Installed 89 packages + `@openzeppelin/contracts`
  5.4.0 + `protobufjs` 7.5.4.
- **Chain live:** EVM RPC `https://evm-testnet.qore.host` answers
  (block 0x98fe6e = 10,026,606 at check time); REST
  `https://api-testnet.qore.host` answers (height 10,026,607).
- **Native AMM pools (live API):** 5 active — pool 2 is fUSD/uqor
  (reserves ~597.88 fUSD vs ~6,021 QOR ⇒ ~1 fUSD ≈ 10 QOR). The demo
  router rate (0.1 fUSD per QOR) mirrors this pool.
- **Fest tokens:** fUSD `0x97143B771D34ddb9130b807b135Ae675A5a963CA` (6 dec),
  fETH `0x02292293c13880a26242690eb70a0e42B8E91c28` (18),
  fBTC `0x4604e7E45b2ecdbfbDc157103f5B2b62cb16451A` (8).
- **Faucet:** `dashboard.qorechain.io/faucet` — 100 QOR + 1000 fUSD +
  0.5 fETH + 0.02 fBTC per claim, 24h cooldown per account AND per address.
  **Sign-in is required; the agent cannot claim it.** This is the one
  blocker for deployment.
- **First-tx rule (v3.2.8):** a fresh account's first transaction MUST be
  PQC-key registration (`MsgRegisterPQCKeyV2`, classical signature). Any
  other first tx is refused.
- **EVM window:** EVM txs need a registered ML-DSA-87 key + an open
  `MsgOpenEVMWindow` (blocks 1–17,280; max-txs 1–1,000; max-value in uqor).
  SDK 0.14.0 `openEvmWindowMsg` DOES support `allowedTargets` (max 16) —
  the agent opens vault-scoped windows with it.
- **MsgConvertCoin:** type `/cosmos.evm.erc20.v1.MsgConvertCoin`, fields
  coin (`erc20:<EIP-55>` denom) / receiver (0x) / sender (qor1); ~432k gas,
  limit 600k, fee 60k uqor; Cosmos-lane, hybrid-signed. The SDK registry
  does NOT ship this type (verified: `reg.encode` throws "Unregistered
  type url") — `scripts/fund-router.ts` registers it from its protobuf
  shape and probes with 1 fUSD first, per the docs' advice.
- **Deployer (throwaway, testnet-only, generated locally):**
  EVM `0x80793c35fA5338dc5c398e47Fc45B76B4098083b`,
  qor1 `qor1spuncd062vudchpe3erlc3dhddqfszpml5nxrp`.
  Balance verified on-chain: **0 QOR, no PQC key registered, no window.**

## What was built

- `src/TreasuryVault.sol` — EIP-712 owner-signed DCA intents (amount,
  minOut, deadline, nonce), spending rules (5 QOR/tx, 10 QOR/day, 1h
  interval, 1% slippage), output always to the vault, owner kill switches
  (pause / revokeAgent / setRules / emergencyWithdraw).
- `src/MockSwapRouter.sol` — demo fixed-rate router (0.1 fUSD/QOR);
  the vault talks to any Uniswap-V2-style router, so the production
  QoreSwap router plugs in via one `setRouter` call.
- `test/TreasuryVault.t.sol` — **21 tests, 21 passed, 0 failed**
  (happy path, output-to-vault, fuzz quote math, non-agent, bad sig,
  replay, expiry, tamper, per-tx/day caps, cap reset, interval, slippage,
  pause, leaked-key drill, revoke, owner controls, daily budget).
- `agent/index.ts` — DCA executor: reads vault, skips when not due,
  builds + signs the intent (demo: throwaway owner key; production:
  `INTENT_FILE` with a QoreX-signed intent), opens a vault-scoped window,
  submits `executeDca`, logs the receipt.
- `scripts/window.ts` — extended with `open-scoped` (allowedTargets =
  vault) and `close` (Q-Day kill switch). `tsc --noEmit` clean.
- `scripts/fund-router.ts` — ERC-20 fUSD check → bank fUSD check →
  probe conversion (1 fUSD) → full conversion → approve → fund router
  with 500 fUSD.
- `scripts/drill.ts` — Q-Day Drill: 3 attacks (withdraw / forged intent /
  tx with closed window) + recovery (re-open + real DCA step). Writes
  `drill/DRILL-REPORT.md`.
- `script/TreasuryVault.s.sol` + `deploy.sh` — one-command deploy.
- `AI_USAGE.md` — agent-built workflow doc (Best AI-Native $500).

## Verification results

| Check | Result |
| --- | --- |
| `forge build` | OK (only linter advisories in test code) |
| `forge test` | **21 passed, 0 failed** |
| `npx tsc --noEmit` | clean |
| `npm run window -- status` | live read OK (account, PQC not registered, no window) |
| `forge script` dry-run (testnet RPC) | simulation complete; `deployments/testnet.json` written (dry-run addresses — NOT final; the real broadcast writes the real ones after the deployer nonce advances) |

## NOT done (blocked on the human)

1. **Faucet claim** — needs Cipoz's dashboard sign-in (see README).
2. **Real broadcast** — `deploy.sh` is ready; needs funded deployer.
3. **fUSD conversion + router funding** — `npm run fund-router`, after (1).
4. **First live DCA step + live drill** — after (2) and (3).
5. **Registration on build.qorechain.io** — needs Cipoz's account.
6. **Submission** — before 2 Dec 2026, only with Cipoz's approval.
7. **Q-Day Drill (official)** — joined from the fest page; the drill
   script here is the rehearsal. (No separate drill signup URL was found
   on the fest homepage — check the fest page / Discord when registering.)

## Decisions and caveats (honest)

- The swap venue is a **demo** MockSwapRouter, not the production QoreSwap
  AMM contract: the AMM's EVM router address is not published in the docs,
  and the native AMM module is not callable from EVM contracts. The vault's
  router interface is generic, so swapping the venue is a one-line change.
- Demo mode signs owner intents with the throwaway owner key in `.env`.
  Production mode uses `INTENT_FILE` (owner signs in QoreX). Never put a
  real owner key in `.env`.
- The deployer key is a throwaway testnet key. It holds no value and must
  never be reused for mainnet.
- No account was created on build.qorechain.io; nothing was submitted.
- Judging rubric is not published; payout method is not stated on the
  fest site (per Phase 1 verification).
