# Q-Day Survivor Treasury Agent — Submission Package

## Project

- **Title:** Q-Day Survivor Treasury Agent
- **Track:** Post-Quantum AI Agents (solo)
- **Also targeting:** Q-Day Survivor award + Best AI-Native Build
- **Repository:** https://github.com/taufik52/qorechain-qday-survivor-treasury-agent
- **Commit submitted:** `a8704cf` — "Drill run 3: 4/4 PASS — SURVIVED"
- **Hackathon:** QoreChain Build Before Q Day — submit before **2 Dec 2026, 23:59 UTC** (3 Dec 2026, 06:59 WIB) at https://build.qorechain.io

## One-line description

An AI treasury agent that DCA-buys fUSD with QOR on the QoreChain testnet
and keeps working even after its classical private key is leaked — because
every EVM transaction needs a hybrid-signed window opened with an
ML-DSA-87 post-quantum key the attacker does not have.

## How it works

- `src/TreasuryVault.sol` — vault holding QOR; DCA intents are EIP-712
  owner-signed (amount, minOut, deadline, nonce) with spending rules
  (5 QOR/tx, 10 QOR/day, 1h interval, 1% slippage). Output always goes
  back to the vault. Owner kill switches: pause / revokeAgent / setRules /
  emergencyWithdraw.
- `src/MockSwapRouter.sol` — demo fixed-rate router (0.1 fUSD/QOR); the
  vault talks to any Uniswap-V2-style router, so the production QoreSwap
  router plugs in via one `setRouter` call.
- `agent/index.ts` — DCA executor: reads the vault, skips when not due,
  builds + signs the intent, opens a vault-scoped EVM window, submits
  `executeDca`, logs the receipt.
- `scripts/drill.ts` — Q-Day Drill: 3 attacks + recovery, writes
  `drill/DRILL-REPORT.md`.
- Tests: `test/TreasuryVault.t.sol` — **21 tests, 21 passed, 0 failed**
  (happy path, output-to-vault, fuzz quote math, non-agent, bad sig,
  replay, expiry, tamper, per-tx/day caps, cap reset, interval, slippage,
  pause, leaked-key drill, revoke, owner controls, daily budget).

## Live testnet deployment (QoreChain Diana, chain ID 9800)

Deployed 14 Nov 2026, verified on-chain. No further transactions have
been sent since the drill.

| Contract | Address |
| --- | --- |
| Router (MockSwapRouter) | `0xEeBB46D40772295dB45A1D8654e754c16654Ce32` |
| Vault (TreasuryVault) | `0xCa046424fde3136DdB4baBcf97c036A711222a17` |
| fUSD (fest token) | `0x97143B771D34ddb9130b807b135Ae675A5a963CA` |

Deployer (throwaway, testnet-only): EVM
`0x80793c35fA5338dc5c398e47Fc45B76B4098083b`,
qor1 `qor1spuncd062vudchpe3erlc3dhddqfszpml5nxrp`.

State after drill run 3: vault **14 QOR + 600,000 fUSD-base**;
3 DCA steps settled (6 QOR → 600,000 fUSD-base); `spentToday` 6/10 QOR.

Note: a live re-check of the contracts from this VM on 28 Nov 2026 was
not possible — the public testnet RPC endpoint answered HTTP 403 through
the VM's egress proxy. The addresses and state above are the ones
verified on-chain during deploy night (see `app/BUILD-LOG.md`).

## Q-Day Drill result — SURVIVED, 4/4 PASS (run 3, 14 Nov 2026)

Full report: `app/drill/DRILL-REPORT.md`.

| Step | Expected | Result |
| --- | --- | --- |
| ATTACK 1 — withdraw with leaked classical key | revert NotOwner | PASS |
| ATTACK 2 — forged DCA intent with non-owner key | revert BadSignature | PASS |
| ATTACK 3 — transact with the EVM window closed | node refuses | PASS |
| RECOVERY — re-open window with PQ key, real DCA settles | QOR 16 → 14, fUSD-base 400,000 → 600,000 | PASS |

What this proves: a leaked secp256k1 key alone cannot withdraw from the
vault (owner-only), cannot forge DCA intents (owner-signed EIP-712), and
cannot transact at all once the owner closes the EVM window — because
every EVM transaction needs a hybrid-signed window opened with the
ML-DSA-87 key the attacker does not have.

## Evidence in this repo

- `app/BUILD-LOG.md` — full build + deploy-night log with verification
- `app/drill/DRILL-REPORT.md` — drill run 3 report (4/4 SURVIVED)
- `app/deployments/testnet.json` — deployed addresses
- `app/drill/report-*.json` — machine-readable drill reports
- `app/AI_USAGE.md` — agent-built workflow doc

## What Cipoz still has to do himself

1. **Register** at https://build.qorechain.io (create account / sign in).
2. **Submit** this project before **2 Dec 2026, 23:59 UTC** using the
   repo URL above (https://github.com/taufik52/qorechain-qday-survivor-treasury-agent)
   and the contract addresses + drill result in this file.
3. Nothing else is needed from the code side — the repo is public, the
   commit is pushed, and no secrets are in it (the deployer `.env` is
   git-ignored; only `.env.example` with placeholders is committed).
