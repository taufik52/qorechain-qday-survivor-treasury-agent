// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import {EIP712} from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @notice Minimal swap interface (Uniswap-V2 style) used by the vault.
///         Any router that honours it can be plugged in — the demo ships a
///         MockSwapRouter, the production target is the QoreSwap AMM router.
interface ISwapRouter {
    function getAmountOut(uint256 amountIn) external view returns (uint256 amountOut);
    function swapExactNativeForTokens(uint256 minOut, uint256 deadline)
        external
        payable
        returns (uint256 amountOut);
}

/// @title Q-Day Survivor Treasury Vault
/// @notice A DCA / treasury vault for the QoreChain "Build Before Q Day"
///         hackathon, track Post-Quantum AI Agents.
///
///         The vault is the on-chain half of the "Q-Day Survivor Treasury
///         Agent". An off-chain agent (TypeScript, `agent/`) executes a DCA
///         plan — buy fest fUSD with native QOR on a schedule — but the
///         agent key alone can NEVER steal funds:
///
///         1. The agent may only call `executeDca`, and only with a
///            EIP-712 intent signed by the OWNER (authenticated messaging).
///            The signature covers amount, minimum output, deadline and a
///            one-time nonce, so intents cannot be replayed or tampered with.
///         2. Every execution is bounded by on-chain spending rules:
///            a per-transaction cap, a per-day cap, a minimum interval
///            between executions, and a slippage cap against the router
///            quote. Even a leaked agent key can only trigger DCA swaps
///            inside those bounds.
///         3. Swap output (fUSD) is always delivered to the VAULT, never to
///            the caller. The agent has no withdrawal power at all.
///         4. The chain-level bound sits above all of this: on QoreChain an
///            EVM transaction is only admitted inside a hybrid-signed
///            (secp256k1 + ML-DSA-87) EVM authorisation window. A leaked
///            classical key cannot open a new window, and the owner can close
///            the live window at any time — after which the leaked key cannot
///            transact at all. See `scripts/drill.ts` for the live demo.
///
///         The owner keeps full control: pause, change rules/router/agent,
///         revoke the agent, and emergency-withdraw.
contract TreasuryVault is EIP712, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice On-chain spending rules enforced on every DCA execution.
    struct Rules {
        uint256 maxPerTx; // max native QOR (wei) per execution
        uint256 maxPerDay; // max native QOR (wei) per rolling 24h window
        uint256 minInterval; // min seconds between executions
        uint256 maxSlippageBps; // max slippage vs router quote, in bps
    }

    /// @notice A DCA execution authorised by the owner (EIP-712 signed).
    struct DcaIntent {
        uint256 amountIn; // native QOR (wei) to swap
        uint256 minOut; // min tokenOut the owner accepts
        uint256 deadline; // unix timestamp; intent expires after this
        uint256 nonce; // one-time nonce (replay protection)
    }

    bytes32 private constant DCA_INTENT_TYPEHASH =
        keccak256("DcaIntent(uint256 amountIn,uint256 minOut,uint256 deadline,uint256 nonce)");

    address public owner;
    address public agent;
    ISwapRouter public router;
    IERC20 public tokenOut;

    Rules public rules;
    bool public paused;

    uint256 public lastDcaAt;
    uint256 public dayStart;
    uint256 public spentToday;
    mapping(uint256 => bool) public usedNonces;

    event DcaExecuted(address indexed agent, uint256 amountIn, uint256 amountOut, uint256 nonce);
    event Deposited(address indexed from, uint256 amount);
    event RulesUpdated(uint256 maxPerTx, uint256 maxPerDay, uint256 minInterval, uint256 maxSlippageBps);
    event AgentUpdated(address indexed oldAgent, address indexed newAgent);
    event RouterUpdated(address indexed oldRouter, address indexed newRouter);
    event TokenOutUpdated(address indexed oldToken, address indexed newToken);
    event Paused(address indexed by);
    event Unpaused(address indexed by);
    event EmergencyWithdraw(address indexed token, address indexed to, uint256 amount);
    event OwnershipTransferred(address indexed oldOwner, address indexed newOwner);

    error NotOwner();
    error NotAgent();
    error PausedVault();
    error AgentRevoked();
    error IntentExpired();
    error NonceUsed();
    error BadSignature();
    error ExceedsMaxPerTx();
    error ExceedsMaxPerDay();
    error TooSoon();
    error SlippageTooHigh();
    error InsufficientBalance();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    constructor(address _owner, address _agent, address _router, address _tokenOut, Rules memory _rules)
        EIP712("QDaySurvivorTreasury", "1")
    {
        require(_owner != address(0), "owner zero");
        require(_router != address(0), "router zero");
        require(_tokenOut != address(0), "token zero");
        owner = _owner;
        agent = _agent;
        router = ISwapRouter(_router);
        tokenOut = IERC20(_tokenOut);
        rules = _rules;
        dayStart = block.timestamp;
    }

    receive() external payable {
        emit Deposited(msg.sender, msg.value);
    }

    /// @notice Fund the vault with native QOR.
    function deposit() external payable {
        emit Deposited(msg.sender, msg.value);
    }

    /// @notice EIP-712 digest of a DCA intent (used by the agent to sign and
    ///         by tests to verify). Exposed so off-chain code never has to
    ///         re-implement the domain separator.
    function hashIntent(DcaIntent calldata intent) public view returns (bytes32) {
        return _hashTypedDataV4(
            keccak256(
                abi.encode(
                    DCA_INTENT_TYPEHASH, intent.amountIn, intent.minOut, intent.deadline, intent.nonce
                )
            )
        );
    }

    /// @notice Execute one DCA step: swap `intent.amountIn` QOR for tokenOut
    ///         through the router. Only the agent may call it, only with a
    ///         fresh owner-signed intent, and only inside the spending rules.
    ///         Swap output is delivered to this vault, never to the caller.
    function executeDca(DcaIntent calldata intent, bytes calldata ownerSignature)
        external
        nonReentrant
        returns (uint256 amountOut)
    {
        if (paused) revert PausedVault();
        if (msg.sender != agent || agent == address(0)) revert NotAgent();
        if (block.timestamp > intent.deadline) revert IntentExpired();
        if (usedNonces[intent.nonce]) revert NonceUsed();
        if (ECDSA.recover(hashIntent(intent), ownerSignature) != owner) revert BadSignature();
        if (intent.amountIn == 0 || intent.amountIn > rules.maxPerTx) revert ExceedsMaxPerTx();
        if (block.timestamp < lastDcaAt + rules.minInterval) revert TooSoon();
        if (address(this).balance < intent.amountIn) revert InsufficientBalance();

        // Rolling 24h spending window.
        if (block.timestamp >= dayStart + 1 days) {
            dayStart = block.timestamp;
            spentToday = 0;
        }
        if (spentToday + intent.amountIn > rules.maxPerDay) revert ExceedsMaxPerDay();

        // Slippage guard: the owner's minOut must sit within maxSlippageBps
        // of the live router quote, so a stale or manipulated intent cannot
        // fill at a terrible price.
        uint256 quote = router.getAmountOut(intent.amountIn);
        uint256 minAllowed = (quote * (10_000 - rules.maxSlippageBps)) / 10_000;
        if (intent.minOut < minAllowed) revert SlippageTooHigh();
        if (intent.minOut > quote) revert SlippageTooHigh();

        usedNonces[intent.nonce] = true;
        spentToday += intent.amountIn;
        lastDcaAt = block.timestamp;

        amountOut = router.swapExactNativeForTokens{value: intent.amountIn}(
            intent.minOut, intent.deadline
        );

        emit DcaExecuted(msg.sender, intent.amountIn, amountOut, intent.nonce);
    }

    // ---- Owner controls -------------------------------------------------

    function setRules(Rules calldata _rules) external onlyOwner {
        rules = _rules;
        emit RulesUpdated(_rules.maxPerTx, _rules.maxPerDay, _rules.minInterval, _rules.maxSlippageBps);
    }

    function setAgent(address _agent) external onlyOwner {
        emit AgentUpdated(agent, _agent);
        agent = _agent;
    }

    /// @notice Revoke the agent immediately. After this, no DCA execution is
    ///         possible until a new agent is set — the Q-Day kill switch.
    function revokeAgent() external onlyOwner {
        emit AgentUpdated(agent, address(0));
        agent = address(0);
    }

    function setRouter(address _router) external onlyOwner {
        require(_router != address(0), "router zero");
        emit RouterUpdated(address(router), _router);
        router = ISwapRouter(_router);
    }

    function setTokenOut(address _tokenOut) external onlyOwner {
        require(_tokenOut != address(0), "token zero");
        emit TokenOutUpdated(address(tokenOut), _tokenOut);
        tokenOut = IERC20(_tokenOut);
    }

    function pause() external onlyOwner {
        paused = true;
        emit Paused(msg.sender);
    }

    function unpause() external onlyOwner {
        paused = false;
        emit Unpaused(msg.sender);
    }

    /// @notice Owner-only escape hatch. `token == address(0)` withdraws
    ///         native QOR; otherwise the ERC-20 at `token`.
    function emergencyWithdraw(address token, address to, uint256 amount) external onlyOwner nonReentrant {
        require(to != address(0), "to zero");
        if (token == address(0)) {
            require(address(this).balance >= amount, "insufficient QOR");
            (bool ok,) = to.call{value: amount}("");
            require(ok, "QOR transfer failed");
        } else {
            IERC20(token).safeTransfer(to, amount);
        }
        emit EmergencyWithdraw(token, to, amount);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "owner zero");
        emit OwnershipTransferred(owner, newOwner);
        owner = newOwner;
    }

    /// @notice Remaining daily budget (QOR wei) in the current 24h window.
    function remainingDailyBudget() external view returns (uint256) {
        if (block.timestamp >= dayStart + 1 days) return rules.maxPerDay;
        return rules.maxPerDay - spentToday;
    }
}
