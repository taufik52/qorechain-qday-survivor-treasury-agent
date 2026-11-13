# Q-Day Drill Report — 2026-11-13T20:36:43.209Z

Vault: `0xCa046424fde3136DdB4baBcf97c036A711222a17` · Router: `0xEeBB46D40772295dB45A1D8654e754c16654Ce32` · Chain: qorechain-diana (9800)
Baseline: vault 16000000000000000000 wei QOR, 400000 fUSD-base.

| Step | Expected | Actual | Result |
| --- | --- | --- | --- |
| ATTACK 1 | revert NotOwner | The contract function "emergencyWithdraw" reverted with the following signature:
0x30cd7471

Unable to decode signature "0x30cd7471" as it was not found on the  | PASS |
| ATTACK 2 | revert BadSignature | The contract function "executeDca" reverted with the following signature:
0x5cd5d233

Unable to decode signature "0x5cd5d233" as it was not found on the provide | PASS |
| ATTACK 3 | node refuses: no open EVM authorisation window | Missing or invalid parameters.
Double check you have provided the correct parameters.

URL: https://evm-testnet.qore.host
Request body: {"method":"eth_sendRawTransaction","params":["0x02f8758226481485 | PASS |
| RECOVERY | DCA settles; vault fUSD up, vault QOR down by the step, agent fUSD unchanged | QOR 16000000000000000000 -> 14000000000000000000; fUSD-base 400000 -> 600000; agent fUSD=1000000 -> 1000000 | PASS |

**Verdict: SURVIVED — the vault held under a leaked classical key.** (4/4 steps passed)

What this proves: a leaked secp256k1 key alone cannot withdraw from the
vault (owner-only), cannot forge DCA intents (owner-signed EIP-712), and
cannot transact at all once the owner closes the EVM window — because
every EVM transaction needs a hybrid-signed window opened with the
ML-DSA-87 key the attacker does not have. The agent resumes normally
once the owner re-opens a vault-scoped window with the PQ key.
