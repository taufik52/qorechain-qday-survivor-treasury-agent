# Q-Day Survivor Treasury Agent

An autonomous DCA / treasury agent for the QoreChain **Build Before Q Day**
hackathon, track **Post-Quantum AI Agents** (solo, 1st $1,500). It also
targets the **Q-Day Survivor** special award ($200, via the drill) and
**Best AI-Native Build** ($500, via `AI_USAGE.md`).

**Status (14 Nov 2026 ~01:20 WIB): contracts + tests + agent + drill built
and verified locally. Testnet deployment is READY but NOT yet broadcast —
it waits on one human step: the faucet claim (see below).**

## The idea in one paragraph

A treasury agent that dollar-cost-averages QOR into fest fUSD on a
schedule — but the agent key alone can never steal funds. Every DCA step
needs an EIP-712 intent signed by the owner, every step is bounded by
on-chain spending rules (max 5 QOR/tx, 10 QOR/day, min 1h interval, 1%
slippage), swap output always lands in the vault (never with the caller),
and above it all sits QoreChain's post-quantum gate: an EVM transaction is
only admitted inside a hybrid-signed (secp256k1 + ML-DSA-87) authorisation
window. A leaked classical key cannot open a window, and the owner can
close the live window at any time. The Q-Day Drill (`scripts/drill.ts`)
proves all of this live on testnet.

## Layout

```
app/
  src/TreasuryVault.sol    the vault: EIP-712 intents + spending rules
  src/MockSwapRouter.sol   demo router (fixed rate mirroring AMM pool 2)
  test/TreasuryVault.t.sol 21 Foundry tests (incl. fuzz + drill scenarios)
  script/TreasuryVault.s.sol  deploy script (writes deployments/testnet.json)
  agent/index.ts           off-chain DCA executor (one step per run)
  agent/config.ts          plan + minimal ABIs
  scripts/window.ts        PQC register / open / open-scoped / close / status
  scripts/fund-router.ts   convert faucet fUSD + fund the router
  scripts/drill.ts         Q-Day Drill (leaked-key attack + recovery)
  scripts/keygen.mjs       generated the throwaway testnet deployer key
  deploy.sh                one-command deploy (register→deploy→fund→DCA→drill)
  AI_USAGE.md              AI-built workflow doc (Best AI-Native award)
  BUILD-LOG.md             build log with verification evidence
  deployments/testnet.json written by the real broadcast (not yet)
  drill/DRILL-REPORT.md    written by the drill (not yet)
```

| Network | EVM chain id | RPC |
| --- | --- | --- |
| Testnet (`qorechain-diana`) | 9800 | `https://evm-testnet.qore.host` |
| Mainnet (`qorechain-vladi`) | 9801 | `https://evm.qore.host` |

## Prerequisites

- Foundry (`forge` 1.9.0, in `~/.foundry/bin`), Node.js 20+ and npm.
- A funded testnet account. The repo ships a throwaway testnet-only
  deployer key in `app/.env` (generated locally, no value, never reuse for
  mainnet). It currently holds **0 QOR**.

## Cipoz: the one step only you can do

**Claim the faucet** (sign-in required — the agent cannot do this):

1. Sign in at https://dashboard.qorechain.io/faucet
2. Paste the deployer address: `qor1spuncd062vudchpe3erlc3dhddqfszpml5nxrp`
   (EVM twin: `0x80793c35fA5338dc5c398e47Fc45B76B4098083b`)
3. Click **Request Tokens** → 100 QOR + 1000 fUSD + 0.5 fETH + 0.02 fBTC
   (once per 24h per account and per address).

Then run the deploy (or tell the agent to run it):

```sh
cd app && chmod +x deploy.sh && ./deploy.sh
```

That registers the ML-DSA-87 key (the account's first tx, per chain rule),
opens the EVM window, deploys both contracts, converts + funds the router
with 500 fUSD, runs one DCA step, and runs the Q-Day Drill.

## After the deploy

- Register the project at https://build.qorechain.io (account needed) and
  link this repo.
- Run the agent hourly (one DCA step per run, only when due):
  `npm run agent` — or `npm run agent -- --loop` for a long-running loop.
- Join the Q-Day Drill officially (the drill script is the rehearsal; the
  real drill is joined from the fest page — see BUILD-LOG.md).
- Attend Workshop 2 (Sat 14 Nov 12:00 UTC / 19:00 WIB, "Post-quantum dApps
  and AI agents") and Workshop 4 (Fri 27 Nov, submission clinic).
- **Submit before 2 Dec 2026.** Do not submit without Cipoz's approval.

## Build and test (no network needed for tests)

```sh
npm install
npm run forge-std   # forge install foundry-rs/forge-std --no-git
forge build
forge test          # 21 passed, 0 failed
npx tsc --noEmit    # clean
```

## Before you deploy: open an EVM window

QoreChain admits an EVM transaction only when the sender has a registered
**ML-DSA-87** key and a live **EVM authorisation window**. Both are set up
on the native lane with messages signed with the post-quantum key:

```sh
npm run window -- status        # account, PQC key, window
npm run window -- register      # once per account: registers its ML-DSA-87 key
npm run window -- open          # opens a window: 1200 blocks, 10 transactions
npm run window -- open-scoped   # same, but narrowed to the vault contract only
npm run window -- close         # close the live window now (Q-Day kill switch)
```

With `QORE_MNEMONIC` set (as in `.env`), the helper derives the account
and its ML-DSA-87 key from the mnemonic. Opening a window is a native-lane
transaction and advances the account's nonce — open it first, then deploy.

## Deploy

```sh
./deploy.sh
# or step by step:
npm run window -- register
npm run window -- open
forge script script/TreasuryVault.s.sol --rpc-url qorechain_testnet --broadcast
npm run fund-router
npm run agent
npm run drill
```

Fees: `eth_gasPrice` answers ~112.5 gwei on testnet. Contract
verification: Sourcify does not list chain ids 9800/9801 yet.

## Security model (the short version)

1. **Owner-signed intents (EIP-712).** The agent submits, the owner
   authorises. Intents carry amount, minOut, deadline, nonce; they cannot
   be replayed or tampered with.
2. **On-chain spending rules.** Per-tx cap, per-day cap, min interval,
   slippage cap — enforced by the vault, not by the agent's goodwill.
3. **No withdrawal power.** Swap output goes to the vault. The agent cannot
   move funds to itself or anyone else.
4. **Post-quantum window.** EVM txs need a hybrid-signed window. A leaked
   classical key cannot open one; closing the window revokes the key's
   ability to transact entirely.
5. **Owner kill switches.** `pause()`, `revokeAgent()`, `closeEvmWindowMsg`,
   `emergencyWithdraw()`.

See `drill/DRILL-REPORT.md` (after running the drill) for the live proof.
