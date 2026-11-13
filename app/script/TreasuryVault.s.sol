// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import {Script, console} from "forge-std/Script.sol";
import {TreasuryVault} from "../src/TreasuryVault.sol";
import {MockSwapRouter} from "../src/MockSwapRouter.sol";

/// @notice Deploy the Q-Day Survivor Treasury Agent contracts on QoreChain
///         testnet (qorechain-diana, chain id 9800).
///
///         Prerequisites (see README.md):
///           1. The deployer holds test QOR (faucet claim by Cipoz).
///           2. Its ML-DSA-87 key is registered (`npm run window register`).
///           3. An EVM authorisation window is open (`npm run window open`).
///
///         Usage:
///           forge script script/TreasuryVault.s.sol --rpc-url qorechain_testnet --broadcast
///
///         Env: PRIVATE_KEY (deployer), VAULT_FUND_QOR (default 20).
contract TreasuryVaultScript is Script {
    /// @notice Fest fUSD ERC-20 on the testnet EVM (docs: dashboard/faucet).
    address internal constant FUSD = 0x97143B771D34ddb9130b807b135Ae675A5a963CA;

    /// @notice Demo router rate: 0.1 fUSD per QOR (mirrors native-AMM pool 2).
    uint256 internal constant RATE_FUSD_PER_QOR_E6 = 100_000;

    function run() external {
        uint256 deployerPk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPk);
        uint256 fundQor = vm.envOr("VAULT_FUND_QOR", uint256(20 ether));

        TreasuryVault.Rules memory rules = TreasuryVault.Rules({
            maxPerTx: 5 ether, // 5 QOR per DCA step
            maxPerDay: 10 ether, // 10 QOR per rolling 24h
            minInterval: 1 hours, // at most one DCA step per hour
            maxSlippageBps: 100 // 1% vs router quote
        });

        vm.startBroadcast(deployerPk);

        MockSwapRouter router = new MockSwapRouter(FUSD, RATE_FUSD_PER_QOR_E6);
        TreasuryVault vault = new TreasuryVault(deployer, deployer, address(router), FUSD, rules);
        if (fundQor > 0) {
            vault.deposit{value: fundQor}();
        }

        vm.stopBroadcast();

        console.log("Deployer :", deployer);
        console.log("Router    :", address(router));
        console.log("Vault     :", address(vault));
        console.log("Vault QOR :", fundQor);
        console.log("fUSD      :", FUSD);

        string memory json = string.concat(
            "{\n",
            '  "network": "qorechain-diana",\n',
            '  "chainId": 9800,\n',
            '  "deployer": "',
            vm.toString(deployer),
            '",\n',
            '  "router": "',
            vm.toString(address(router)),
            '",\n',
            '  "vault": "',
            vm.toString(address(vault)),
            '",\n',
            '  "fUSD": "',
            vm.toString(FUSD),
            '",\n',
            '  "vaultFundQorWei": "',
            vm.toString(fundQor),
            '"\n',
            "}\n"
        );
        vm.writeFile("deployments/testnet.json", json);
        console.log("Wrote deployments/testnet.json");
    }
}
