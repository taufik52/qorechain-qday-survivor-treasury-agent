// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title MockSwapRouter (DEMO ONLY)
/// @notice A minimal fixed-rate swap router used ONLY to demonstrate the
///         TreasuryVault's DCA execution on the QoreChain testnet.
///
///         It swaps native QOR for the fest token fUSD at a fixed rate that
///         mirrors the live native-AMM pool 2 (fUSD/uqor, ~1 fUSD ≈ 10 QOR
///         at the time of writing). The vault talks to routers through the
///         generic `ISwapRouter` interface (Uniswap-V2 style:
///         `getAmountOut` + `swapExactNativeForTokens`), so the production
///         router — the QoreSwap AMM contract — plugs in with a one-line
///         `setRouter` call and no vault changes.
///
///         The router is funded with fUSD claimed from the testnet faucet
///         (see `scripts/fund-router.ts`). It holds no real value and is
///         never used on mainnet.
contract MockSwapRouter {
    using SafeERC20 for IERC20;

    IERC20 public immutable tokenOut;
    address public owner;

    /// @notice fUSD base units (6 decimals) paid per 1 QOR.
    ///         100_000 = 0.1 fUSD per QOR (pool-2 rate, ~10 QOR per fUSD).
    uint256 public rateFUsdPerQorE6;

    event Swapped(address indexed caller, uint256 amountIn, uint256 amountOut);
    event Funded(address indexed from, uint256 amount);
    event RateUpdated(uint256 oldRate, uint256 newRate);
    event NativeSwept(address indexed to, uint256 amount);

    error NotOwner();
    error Expired();
    error Slippage();
    error InsufficientLiquidity();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    constructor(address _tokenOut, uint256 _rateFUsdPerQorE6) {
        require(_tokenOut != address(0), "token zero");
        tokenOut = IERC20(_tokenOut);
        rateFUsdPerQorE6 = _rateFUsdPerQorE6;
        owner = msg.sender;
    }

    /// @notice Quote: fUSD base units out for `amountIn` wei of QOR.
    function getAmountOut(uint256 amountIn) public view returns (uint256) {
        return (amountIn * rateFUsdPerQorE6) / 1 ether;
    }

    /// @notice Swap native QOR for fUSD. Output goes to the caller (the
    ///         vault), never anywhere else.
    function swapExactNativeForTokens(uint256 minOut, uint256 deadline)
        external
        payable
        returns (uint256 amountOut)
    {
        if (block.timestamp > deadline) revert Expired();
        amountOut = getAmountOut(msg.value);
        if (amountOut < minOut) revert Slippage();
        if (tokenOut.balanceOf(address(this)) < amountOut) revert InsufficientLiquidity();
        tokenOut.safeTransfer(msg.sender, amountOut);
        emit Swapped(msg.sender, msg.value, amountOut);
    }

    /// @notice Fund the router with fUSD (caller must approve first).
    function fund(uint256 amount) external {
        tokenOut.safeTransferFrom(msg.sender, address(this), amount);
        emit Funded(msg.sender, amount);
    }

    /// @notice Keep the demo rate near the live pool-2 rate.
    function setRate(uint256 _rateFUsdPerQorE6) external onlyOwner {
        emit RateUpdated(rateFUsdPerQorE6, _rateFUsdPerQorE6);
        rateFUsdPerQorE6 = _rateFUsdPerQorE6;
    }

    /// @notice Recover accumulated QOR (demo cleanup only).
    function sweepNative(address to) external onlyOwner {
        uint256 bal = address(this).balance;
        require(bal > 0, "nothing");
        (bool ok,) = to.call{value: bal}("");
        require(ok, "sweep failed");
        emit NativeSwept(to, bal);
    }

    receive() external payable {}
}
