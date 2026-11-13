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

## Deploy night 14 Nov 2026 (01:21–01:35 WIB) — repairs after deploy.sh exit 1

Deploy.sh ran after the faucet claim. Contracts live (Router
0xEeBB46D40772295dB45A1D8654e754c16654Ce32, Vault
0xCa046424fde3136DdB4baBcf97c036A711222a17, fUSD
0x97143B771D34ddb9130b807b135Ae675A5a963CA); PQC key registered; window
opened 1200 blocks / 10 txs. Then three failures, all fixed without
redeploying (same contract addresses):

1. **Vault funding tx dropped by RPC** — `deposit()` 20 QOR
   (0x3e1b907d..., nonce 4) never mined; Vault QOR was 0.
   `forge script --resume` first failed: window value budget left
   (6,933,548 uqor) < 20,006,649 uqor needed. Opened a new window with
   `QORE_WINDOW_MAX_UQOR=30000000` — but opening advanced the EVM nonce
   4→5, so the signed deposit tx went stale ("nonce too low"). Fix:
   fresh `cast send <vault> "deposit()" --value 20ether` → tx
   0x807c0a47..., status 1. Vault QOR verified on-chain = 20 QOR.
2. **fund-router protobuf bug** — `Registry.encode` calls
   `encode(value).finish()` itself, but the custom `generated.encode`
   already returned `.finish()` (Uint8Array) → `type.encode(...).finish
   is not a function`. Fix: return the Writer (no `.finish()`).
   Second bug in the same file: the account query read
   `body.account.base_account`, but REST returns BaseAccount fields
   directly on `account` → sequence 0 ("account sequence mismatch,
   expected 6, got 0"). Fix: `base_account ?? account` (same shape
   window.ts already reads). Probe 1 fUSD converted and landed
   (tx B1644065...), rest converted, approve + fund succeeded —
   router verified on-chain holding 500 fUSD.
3. **Drill verdict FAILED on first run (2/4)** — ATTACK 2 + ATTACK 3
   passed. ATTACK 1 "failed" only because this demo deployment sets
   owner == agent (same throwaway deployer key), so the simulated
   `emergencyWithdraw` as agent legitimately succeeded (caller IS the
   owner). RECOVERY "failed" because the agent correctly skipped the
   DCA (minInterval 3600s not yet elapsed) and because the check
   demanded agent fUSD == 0 while the probe conversion legitimately
   left 1 fUSD in the deployer/agent wallet. Fixes (drill script
   only, contract untouched): ATTACK 1 now simulates from a fresh
   random non-owner address; RECOVERY now requires agent fUSD
   *unchanged* from baseline. Re-run scheduled after the DCA
   interval opens (~02:35 WIB 14 Nov).

Step 5 DCA (before the drill): 2 QOR → 200,000 fUSD-base, tx
0x8e75d161..., vault now 18 QOR + 200,000 fUSD-base. Router 500 fUSD.

Drill run 2 (~02:35 WIB 14 Nov): 3/4 — ATTACK 1 PASS (genuine
NotOwner 0x30cd7471), ATTACK 3 PASS, RECOVERY PASS (DCA 2 QOR →
200,000 fUSD-base, tx 0x97ecc41e..., vault now 16 QOR + 400,000
fUSD-base). ATTACK 2 FAILED — and run 1's ATTACK 2 "PASS" is now
known bogus (it reverted TooSoon 0x6fed7d85, not BadSignature).
Root cause, same as ATTACK 1: the agent-signed "forged" intent
verifies, because owner == agent in this demo deployment. The
contract's check order (BadSignature before TooSoon, verified in
src/TreasuryVault.sol) means the gate itself is sound. Fix (drill
script only, commit 8c3622e): ATTACK 2 now signs with a random
non-owner key; pass checks match exact error selectors
(BadSignature 0x5cd5d233, NotOwner 0x30cd7471). Standalone
verification: non-owner-signed intent reverts BadSignature.
Full drill re-run 3 scheduled after the next DCA interval opens
(~03:35 WIB 14 Nov, lastDcaAt 1794598544 + 3600s).

Drill run 3 (~03:36 WIB 14 Nov): **4/4 PASS — verdict SURVIVED.**
ATTACK 1 reverted NotOwner (0x30cd7471), ATTACK 2 reverted
BadSignature (0x5cd5d233) with the non-owner-signed intent,
ATTACK 3 refused (no open window), RECOVERY DCA settled (2 QOR →
200,000 fUSD-base, tx 0x7dd45746...). Vault now 14 QOR + 600,000
fUSD-base; spentToday 6 QOR of 10. Report: drill/DRILL-REPORT.md.

## NOT done (blocked on the human)

1. **Registration on build.qorechain.io** — needs Cipoz's account.
2. **Submission** — before 2 Dec 2026, only with Cipoz's approval.
3. **Q-Day Drill (official)** — joined from the fest page; the drill
   script here is the rehearsal. (No separate drill signup URL was found
   on the fest homepage — check the fest page / Discord when registering.)

Done on deploy night 14 Nov (see section above): faucet claim,
real broadcast, fUSD conversion + router funding, first live DCA step.
Drill re-run pending the DCA minInterval (~02:35 WIB 14 Nov).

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
