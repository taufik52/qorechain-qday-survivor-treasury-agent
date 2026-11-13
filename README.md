# Q-Day Survivor Treasury Agent — QoreChain Build Before Q Day

Track: **Post-Quantum AI Agents** (solo, 1st $1,500). Also targeting
**Q-Day Survivor** ($200) and **Best AI-Native Build** ($500).
Deadline: **2 Dec 2026**. Phase 1 verification (eligible, open):
[research_notes/qorechain-build-before-q-day-phase1-verification.md](sandbox://workspace/research_notes/qorechain-build-before-q-day-phase1-verification.md)

Everything lives in `app/` (scaffolded with `create-qorechain-dapp`
0.14.0, foundry template). Read `app/README.md` for the full picture and
`app/BUILD-LOG.md` for verification evidence.

## Status — 14 Nov 2026 ~01:20 WIB

- Contracts + 21 Foundry tests (21/21 pass) + TS agent + drill + docs: **DONE**
- Testnet deploy: **READY, NOT broadcast** — blocked on the faucet claim
- Deployer (throwaway testnet-only): EVM `0x80793c35fA5338dc5c398e47Fc45B76B4098083b`,
  qor1 `qor1spuncd062vudchpe3erlc3dhddqfszpml5nxrp` — balance **0 QOR**

## Cipoz: satu langkah yang cuma lu bisa

Klaim faucet di https://dashboard.qorechain.io/faucet (sign-in dulu),
paste alamat `qor1spuncd062vudchpe3erlc3dhddqfszpml5nxrp`, klik
**Request Tokens** (100 QOR + 1000 fUSD + 0.5 fETH + 0.02 fBTC).
Lalu jalankan `cd app && ./deploy.sh` (atau suruh gua jalanin) — itu
register kunci ML-DSA-87, buka EVM window, deploy 2 kontrak, fund router,
jalanin 1 langkah DCA, dan jalanin Q-Day Drill. Setelah itu: daftar di
https://build.qorechain.io, ikut Workshop 2 hari ini 19:00 WIB, submit
sebelum 2 Des 2026.
