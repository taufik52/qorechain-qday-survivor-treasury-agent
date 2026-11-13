import { generateMnemonic, deriveUnifiedAccount } from "@qorechain/sdk";
import { writeFileSync, chmodSync } from "node:fs";

const mnemonic = generateMnemonic();
const acct = await deriveUnifiedAccount(mnemonic, 0);
console.log("EVM address :", acct.evm);
console.log("Native (qor):", acct.native);
console.log("SVM address :", acct.svm);
console.log("PQC pubkey  :", acct.pqc.publicKey.slice(0, 40) + "...");
const env = `# Q-Day Survivor Treasury Agent — THROWAWAY TESTNET-ONLY deployer key.
# Generated locally 2026-11-14. Testnet qorechain-diana ONLY, no real value.
# NEVER fund this with mainnet assets. NEVER reuse for mainnet.
# Cipoz: to fund it, sign in at https://dashboard.qorechain.io/faucet and paste the qor1 address above.
QORE_MNEMONIC=${mnemonic}
PRIVATE_KEY=${acct.privateKey}
QORE_NETWORK=testnet
QORE_WINDOW_BLOCKS=1200
QORE_WINDOW_TXS=10
`;
writeFileSync(".env", env);
chmodSync(".env", 0o600);
console.log(".env written (0600).");
