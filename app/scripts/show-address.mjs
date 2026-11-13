import { deriveUnifiedAccount } from "@qorechain/sdk";
const a = await deriveUnifiedAccount(process.env.QORE_MNEMONIC, 0);
console.log("EVM  :", a.evm);
console.log("qor1 :", a.cosmos);
console.log("SVM  :", a.svm);
