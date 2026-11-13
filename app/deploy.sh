#!/usr/bin/env bash
# Q-Day Survivor Treasury Agent — one-command testnet deploy.
#
# Prerequisites (Cipoz, once):
#   1. Sign in at https://dashboard.qorechain.io/faucet and claim test tokens
#      for the deployer address (printed by `npm run window -- status`):
#      100 QOR + 1000 fUSD + 0.5 fETH + 0.02 fBTC per 24h.
#   2. Nothing else. This script does the rest (register PQC key, open the
#      EVM window, deploy, fund the router, run one DCA step, run the drill).
#
# What it does, in order:
#   1. npm run window register   — registers the ML-DSA-87 key (once; the
#      helper skips if already registered). This MUST be the account's first
#      transaction (chain rule since v3.2.8).
#   2. npm run window open       — opens a 1200-block / 10-tx EVM window.
#   3. forge script ... --broadcast — deploys MockSwapRouter + TreasuryVault,
#      funds the vault with 20 QOR, writes deployments/testnet.json.
#   4. npm run fund-router       — converts faucet fUSD (bank -> ERC-20) and
#      funds the router with 500 fUSD.
#   5. npm run agent             — runs one DCA step through the vault.
#   6. npm run drill             — runs the Q-Day Drill and writes the report.
#
# If any step fails, fix that step and re-run: register/open/deploy are
# idempotent where it matters (the deploy itself is NOT idempotent — a second
# broadcast deploys fresh contracts; deployments/testnet.json is overwritten).
set -euo pipefail
cd "$(dirname "$0")"

export PATH="$HOME/.foundry/bin:$PATH"
set -a; source .env; set +a

echo "== 1. PQC key registration =="
npm run window --silent -- register

echo "== 2. EVM authorisation window =="
npm run window --silent -- open

echo "== 3. Deploy contracts =="
forge script script/TreasuryVault.s.sol --rpc-url qorechain_testnet --broadcast

echo "== 4. Fund the swap router with fUSD =="
npm run fund-router

echo "== 5. First DCA step =="
npm run agent

echo "== 6. Q-Day Drill =="
npm run drill

echo
echo "DONE. Addresses: $(cat deployments/testnet.json)"
echo "Next: register the project at https://build.qorechain.io and submit before 2 Dec 2026."
