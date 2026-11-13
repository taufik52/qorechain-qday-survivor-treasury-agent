// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {TreasuryVault} from "../src/TreasuryVault.sol";
import {MockSwapRouter} from "../src/MockSwapRouter.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Stand-in for the fest fUSD token (6 decimals) in unit tests.
///         On testnet the real fUSD contract is
///         0x97143B771D34ddb9130b807b135Ae675A5a963CA.
contract TestFUSD is ERC20 {
    constructor() ERC20("FestUSD", "fUSD") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract TreasuryVaultTest is Test {
    TreasuryVault internal vault;
    MockSwapRouter internal router;
    TestFUSD internal fusd;

    uint256 internal ownerPk = 0xA11CE;
    uint256 internal agentPk = 0xA6E17;
    uint256 internal attackerPk = 0xA77ACC;
    address internal owner;
    address internal agent;
    address internal attacker;

    TreasuryVault.Rules internal rules;

    function setUp() public {
        vm.warp(1_700_000_000); // sane start time; minInterval needs t > 3600
        owner = vm.addr(ownerPk);
        agent = vm.addr(agentPk);
        attacker = vm.addr(attackerPk);

        fusd = new TestFUSD();
        router = new MockSwapRouter(address(fusd), 100_000); // 0.1 fUSD per QOR
        fusd.mint(address(router), 1_000_000 * 1e6); // 1M fUSD liquidity

        rules = TreasuryVault.Rules({
            maxPerTx: 5 ether,
            maxPerDay: 10 ether,
            minInterval: 1 hours,
            maxSlippageBps: 100 // 1%
        });

        vault = new TreasuryVault(owner, agent, address(router), address(fusd), rules);
        vm.deal(address(vault), 100 ether);
        vm.deal(owner, 10 ether);
        vm.deal(agent, 10 ether);
        vm.deal(attacker, 10 ether);
    }

    // ---- helpers ---------------------------------------------------------

    function _intent(uint256 amountIn, uint256 minOut, uint256 deadline, uint256 nonce)
        internal
        pure
        returns (TreasuryVault.DcaIntent memory)
    {
        return TreasuryVault.DcaIntent({
            amountIn: amountIn, minOut: minOut, deadline: deadline, nonce: nonce
        });
    }

    function _sign(TreasuryVault.DcaIntent memory intent, uint256 pk) internal view returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, vault.hashIntent(intent));
        return abi.encodePacked(r, s, v);
    }

    function _quote(uint256 amountIn) internal view returns (uint256) {
        return router.getAmountOut(amountIn);
    }

    // ---- happy path ------------------------------------------------------

    function test_ExecuteDca_HappyPath() public {
        uint256 amountIn = 5 ether;
        uint256 quote = _quote(amountIn);
        TreasuryVault.DcaIntent memory intent = _intent(amountIn, quote, block.timestamp + 1 hours, 1);

        bytes memory sig = _sign(intent, ownerPk);
        vm.prank(agent);
        uint256 out = vault.executeDca(intent, sig);

        assertEq(out, quote);
        assertEq(fusd.balanceOf(address(vault)), quote);
        assertEq(vault.spentToday(), amountIn);
        assertEq(vault.lastDcaAt(), block.timestamp);
        assertTrue(vault.usedNonces(1));
    }

    function test_ExecuteDca_OutputGoesToVaultNotCaller() public {
        uint256 amountIn = 2 ether;
        uint256 quote = _quote(amountIn);
        TreasuryVault.DcaIntent memory intent = _intent(amountIn, quote, block.timestamp + 1 hours, 1);

        bytes memory sig = _sign(intent, ownerPk);
        vm.prank(agent);
        vault.executeDca(intent, sig);

        assertEq(fusd.balanceOf(agent), 0, "agent must receive nothing");
        assertEq(fusd.balanceOf(address(vault)), quote);
    }

    function testFuzz_ExecuteDca_QuoteMath(uint256 amountIn) public view {
        amountIn = bound(amountIn, 1, 1_000 ether);
        // 0.1 fUSD per QOR: out = amountIn * 100_000 / 1e18
        assertEq(router.getAmountOut(amountIn), (amountIn * 100_000) / 1 ether);
    }

    // ---- authenticated messaging -----------------------------------------

    function test_ExecuteDca_RevertsForNonAgent() public {
        TreasuryVault.DcaIntent memory intent = _intent(1 ether, _quote(1 ether), block.timestamp + 1 hours, 1);
        bytes memory sig = _sign(intent, ownerPk);
        vm.prank(attacker);
        vm.expectRevert(TreasuryVault.NotAgent.selector);
        vault.executeDca(intent, sig);
    }

    function test_ExecuteDca_RevertsForBadOwnerSignature() public {
        TreasuryVault.DcaIntent memory intent = _intent(1 ether, _quote(1 ether), block.timestamp + 1 hours, 1);
        bytes memory sig = _sign(intent, attackerPk);
        vm.prank(agent);
        vm.expectRevert(TreasuryVault.BadSignature.selector);
        vault.executeDca(intent, sig);
    }

    function test_ExecuteDca_RevertsOnReplayedNonce() public {
        TreasuryVault.DcaIntent memory intent = _intent(1 ether, _quote(1 ether), block.timestamp + 1 days, 1);
        bytes memory sig = _sign(intent, ownerPk);
        vm.prank(agent);
        vault.executeDca(intent, sig);
        vm.warp(vm.getBlockTimestamp() + 2 hours);
        vm.prank(agent);
        vm.expectRevert(TreasuryVault.NonceUsed.selector);
        vault.executeDca(intent, sig);
    }

    function test_ExecuteDca_RevertsOnExpiredIntent() public {
        TreasuryVault.DcaIntent memory intent = _intent(1 ether, _quote(1 ether), block.timestamp + 1 hours, 1);
        vm.warp(vm.getBlockTimestamp() + 2 hours);
        bytes memory sig = _sign(intent, ownerPk);
        vm.prank(agent);
        vm.expectRevert(TreasuryVault.IntentExpired.selector);
        vault.executeDca(intent, sig);
    }

    function test_ExecuteDca_RevertsOnTamperedAmount() public {
        // Owner signed 1 QOR; agent tries to execute 5 QOR with the same sig.
        TreasuryVault.DcaIntent memory signed = _intent(1 ether, _quote(1 ether), block.timestamp + 1 hours, 1);
        bytes memory sig = _sign(signed, ownerPk);
        TreasuryVault.DcaIntent memory tampered =
            _intent(5 ether, _quote(5 ether), block.timestamp + 1 hours, 1);
        vm.prank(agent);
        vm.expectRevert(TreasuryVault.BadSignature.selector);
        vault.executeDca(tampered, sig);
    }

    // ---- spending rules ---------------------------------------------------

    function test_ExecuteDca_RevertsAboveMaxPerTx() public {
        uint256 amountIn = 6 ether; // rules cap 5
        TreasuryVault.DcaIntent memory intent = _intent(amountIn, _quote(amountIn), block.timestamp + 1 hours, 1);
        bytes memory sig = _sign(intent, ownerPk);
        vm.prank(agent);
        vm.expectRevert(TreasuryVault.ExceedsMaxPerTx.selector);
        vault.executeDca(intent, sig);
    }

    function test_ExecuteDca_RevertsAboveMaxPerDay() public {
        // Two 5-QOR executions = 10 QOR (the daily cap); the third 1 QOR fails.
        for (uint256 i = 0; i < 2; i++) {
            TreasuryVault.DcaIntent memory intent =
                _intent(5 ether, _quote(5 ether), vm.getBlockTimestamp() + 1 hours, i + 1);
            bytes memory sig = _sign(intent, ownerPk);
            vm.prank(agent);
            vault.executeDca(intent, sig);
            vm.warp(vm.getBlockTimestamp() + 2 hours);
        }
        TreasuryVault.DcaIntent memory over =
            _intent(1 ether, _quote(1 ether), block.timestamp + 1 hours, 3);
        bytes memory sig = _sign(over, ownerPk);
        vm.prank(agent);
        vm.expectRevert(TreasuryVault.ExceedsMaxPerDay.selector);
        vault.executeDca(over, sig);
    }

    function test_ExecuteDca_DailyCapResetsAfter24h() public {
        for (uint256 i = 0; i < 2; i++) {
            TreasuryVault.DcaIntent memory intent =
                _intent(5 ether, _quote(5 ether), vm.getBlockTimestamp() + 1 hours, i + 1);
            bytes memory sig = _sign(intent, ownerPk);
            vm.prank(agent);
            vault.executeDca(intent, sig);
            vm.warp(vm.getBlockTimestamp() + 2 hours);
        }
        vm.warp(vm.getBlockTimestamp() + 1 days);
        TreasuryVault.DcaIntent memory next =
            _intent(5 ether, _quote(5 ether), block.timestamp + 1 hours, 3);
        bytes memory sig = _sign(next, ownerPk);
        vm.prank(agent);
        vault.executeDca(next, sig);
        assertEq(vault.spentToday(), 5 ether);
    }

    function test_ExecuteDca_RevertsBeforeMinInterval() public {
        TreasuryVault.DcaIntent memory first = _intent(1 ether, _quote(1 ether), block.timestamp + 1 hours, 1);
        bytes memory sig = _sign(first, ownerPk);
        vm.prank(agent);
        vault.executeDca(first, sig);
        TreasuryVault.DcaIntent memory second = _intent(1 ether, _quote(1 ether), block.timestamp + 1 hours, 2);
        bytes memory sig2 = _sign(second, ownerPk);
        vm.prank(agent);
        vm.expectRevert(TreasuryVault.TooSoon.selector);
        vault.executeDca(second, sig2);
    }

    function test_ExecuteDca_RevertsOnSlippage() public {
        uint256 amountIn = 1 ether;
        uint256 quote = _quote(amountIn);
        // Owner demands 2% below quote; rule allows only 1%.
        uint256 badMinOut = (quote * 9_800) / 10_000;
        TreasuryVault.DcaIntent memory intent = _intent(amountIn, badMinOut, block.timestamp + 1 hours, 1);
        bytes memory sig = _sign(intent, ownerPk);
        vm.prank(agent);
        vm.expectRevert(TreasuryVault.SlippageTooHigh.selector);
        vault.executeDca(intent, sig);
    }

    function test_ExecuteDca_RevertsWhenPaused() public {
        vm.prank(owner);
        vault.pause();
        TreasuryVault.DcaIntent memory intent = _intent(1 ether, _quote(1 ether), block.timestamp + 1 hours, 1);
        bytes memory sig = _sign(intent, ownerPk);
        vm.prank(agent);
        vm.expectRevert(TreasuryVault.PausedVault.selector);
        vault.executeDca(intent, sig);
    }

    // ---- Q-Day drill: leaked agent key ------------------------------------

    function test_Drill_LeakedAgentKeyCannotDrain() public {
        // The attacker holds the agent's classical key. The most they can do
        // is trigger DCA swaps — within caps, with output locked in the vault.
        uint256 amountIn = 5 ether; // the per-tx max
        TreasuryVault.DcaIntent memory intent =
            _intent(amountIn, _quote(amountIn), block.timestamp + 1 hours, 1);
        bytes memory sig = _sign(intent, ownerPk); // attacker reuses a legit intent

        vm.prank(attacker);
        // Attacker is not the agent address, so even this fails.
        vm.expectRevert(TreasuryVault.NotAgent.selector);
        vault.executeDca(intent, sig);

        // Even AS the agent (key fully leaked), the vault caps the damage:
        // output goes to the vault, never to the attacker.
        vm.prank(agent);
        vault.executeDca(intent, sig);
        assertEq(fusd.balanceOf(attacker), 0);
        assertEq(fusd.balanceOf(agent), 0);
        assertEq(fusd.balanceOf(address(vault)), _quote(amountIn));
        assertEq(address(vault).balance, 95 ether); // only 5 QOR left the vault, as a swap
    }

    function test_Drill_RevokeAgentStopsEverything() public {
        vm.prank(owner);
        vault.revokeAgent();
        TreasuryVault.DcaIntent memory intent = _intent(1 ether, _quote(1 ether), block.timestamp + 1 hours, 1);
        bytes memory sig = _sign(intent, ownerPk);
        vm.prank(agent);
        vm.expectRevert(TreasuryVault.NotAgent.selector);
        vault.executeDca(intent, sig);
    }

    function test_Drill_OwnerCanStillWithdrawAfterRevoke() public {
        vm.prank(owner);
        vault.revokeAgent();
        uint256 before = owner.balance;
        vm.prank(owner);
        vault.emergencyWithdraw(address(0), owner, 10 ether);
        assertEq(owner.balance, before + 10 ether);
    }

    // ---- owner controls ----------------------------------------------------

    function test_SetRules_TakesEffectImmediately() public {
        TreasuryVault.Rules memory tight = TreasuryVault.Rules({
            maxPerTx: 1 ether, maxPerDay: 1 ether, minInterval: 1 days, maxSlippageBps: 50
        });
        vm.prank(owner);
        vault.setRules(tight);
        TreasuryVault.DcaIntent memory intent = _intent(2 ether, _quote(2 ether), block.timestamp + 1 hours, 1);
        bytes memory sig = _sign(intent, ownerPk);
        vm.prank(agent);
        vm.expectRevert(TreasuryVault.ExceedsMaxPerTx.selector);
        vault.executeDca(intent, sig);
    }

    function test_EmergencyWithdraw_OnlyOwner() public {
        vm.prank(attacker);
        vm.expectRevert(TreasuryVault.NotOwner.selector);
        vault.emergencyWithdraw(address(0), attacker, 1 ether);
    }

    function test_SetAgent_OnlyOwner() public {
        vm.prank(attacker);
        vm.expectRevert(TreasuryVault.NotOwner.selector);
        vault.setAgent(attacker);
    }

    function test_RemainingDailyBudget() public {
        assertEq(vault.remainingDailyBudget(), 10 ether);
        TreasuryVault.DcaIntent memory intent = _intent(4 ether, _quote(4 ether), block.timestamp + 1 hours, 1);
        bytes memory sig = _sign(intent, ownerPk);
        vm.prank(agent);
        vault.executeDca(intent, sig);
        assertEq(vault.remainingDailyBudget(), 6 ether);
    }
}
