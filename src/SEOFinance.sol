// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "./SEOEscrow.sol";
import "./Constants.sol";

/**
 * @title SEOFinance
 * @notice Payment custody contract handling all ETH and ERC20 token operations for the Provable SEO escrow platform
 * @dev Dedicated financial contract implementing separation of concerns from business logic in SEOEscrow.
 *      Manages per-job balance tracking, platform fee collection, and secure fund transfers.
 *      Only callable by the authorized SEOEscrow contract to ensure controlled access to funds.
 * @custom:security ReentrancyGuard protection, onlyEscrow access control, SafeERC20 for token operations
 * @custom:architecture Isolated custody layer - business logic in SEOEscrow, fund custody here
 * @custom:fees Automatically deducts 2.5% platform fee on all deposits, collected separately
 * @custom:tokens Supports both native ETH (address(0)) and whitelisted ERC20 tokens
 */
contract SEOFinance is Constants, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice Reference to the SEOEscrow contract authorized to call custody functions
    SEOEscrow public escrow;
    
    /// @notice Contract owner with administrative privileges
    address public owner;

    /// @notice Accumulated platform fees in ETH awaiting collection
    uint256 public feeAmountETH;
    
    /// @notice Accumulated platform fees per ERC20 token awaiting collection
    /// @dev token address => accumulated fee amount mapping
    mapping(address => uint256) public feeAmountERC20;

    /// @notice Address authorized to collect accumulated platform fees
    address public feeCollector;

    /// @notice Per-job token balances held in escrow
    /// @dev jobId => token address => balance mapping (address(0) represents ETH)
    mapping(uint256 => mapping(address => uint256)) private _balances;

    /// @notice Emitted when the escrow contract address is set or updated
    /// @param escrow Address of the authorized escrow contract
    event EscrowSet(address indexed escrow);
    
    /// @notice Emitted when ERC20 tokens are deposited for a job
    /// @param jobId The job receiving the deposit
    /// @param token Address of the deposited token
    /// @param amount Net amount deposited (after platform fees)
    event ERC20Deposited(uint256 indexed jobId, address indexed token, uint256 amount);
    
    /// @notice Emitted when ETH is deposited for a job
    /// @param jobId The job receiving the deposit
    /// @param amount Net amount deposited (after platform fees)
    event ETHDeposited(uint256 indexed jobId, uint256 amount);
    
    /// @notice Emitted when ERC20 tokens are released from escrow
    /// @param jobId The job releasing funds
    /// @param token Address of the released token
    /// @param to Recipient address
    /// @param amount Amount released
    event ERC20Released(uint256 indexed jobId, address indexed token, address indexed to, uint256 amount);
    
    /// @notice Emitted when ETH is released from escrow
    /// @param jobId The job releasing funds
    /// @param to Recipient address
    /// @param amount Amount released
    event ETHReleased(uint256 indexed jobId, address indexed to, uint256 amount);
    
    /// @notice Emitted when ERC20 tokens are refunded from escrow
    /// @param jobId The job being refunded
    /// @param token Address of the refunded token
    /// @param to Refund recipient address
    /// @param amount Amount refunded
    event ERC20Refunded(uint256 indexed jobId, address indexed token, address indexed to, uint256 amount);
    
    /// @notice Emitted when ETH is refunded from escrow
    /// @param jobId The job being refunded
    /// @param to Refund recipient address
    /// @param amount Amount refunded
    event ETHRefunded(uint256 indexed jobId, address indexed to, uint256 amount);

    /**
     * @notice Restricts function access to the authorized escrow contract only
     * @dev Critical for fund security - only SEOEscrow can manage custody operations
     */
    modifier onlyEscrow() {
        require(msg.sender == address(escrow), "SEOFinance: caller is not escrow");
        _;
    }

    /**
     * @notice Restricts function access to the contract owner only
     * @dev Used for administrative functions like setting escrow and fee collector
     */
    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    /**
     * @notice Initializes the SEOFinance contract with fee collector
     * @dev Owner is set to deployer, escrow must be set separately via setEscrow()
     * @param _feeCollector Address authorized to collect platform fees
     */
    constructor(address _feeCollector) {
        owner = msg.sender;
        feeCollector = _feeCollector;
    }

    /**
     * @notice Sets or updates the authorized escrow contract address
     * @dev Required during deployment due to circular dependency with SEOEscrow
     * @param _escrow Address of the deployed SEOEscrow contract
     * @custom:integration Essential for establishing cross-contract communication
     */
    function setEscrow(SEOEscrow _escrow) external onlyOwner {
        require(address(_escrow) != address(0), "SEOFinance: zero escrow");
        escrow = _escrow;
        emit EscrowSet(address(_escrow));
    }

    /**
     * @notice Deposits ERC20 tokens for a specific job, deducting platform fees
     * @dev Called by SEOEscrow when client funds a job with ERC20 tokens
     * @param jobId The job ID to credit with the deposit
     * @param token Address of the ERC20 token being deposited
     * @param amount Gross amount being deposited (before fee deduction)
     * @custom:fees Deducts 2.5% platform fee, credits net amount to job
     * @custom:access Only callable by authorized SEOEscrow contract
     */
    function depositERC20(uint256 jobId, address token, uint256 amount) external nonReentrant onlyEscrow {
        require(amount > 0, "SEOFinance: zero amount");
        require(token != address(0), "SEOFinance: token must be ERC20");

        uint256 fee = (amount * PLATFORM_FEE_BPS) / BPS_DENOMINATOR;
        uint256 netAmount = amount - fee;

        _balances[jobId][token] += netAmount;
        feeAmountERC20[token] += fee;
        emit ERC20Deposited(jobId, token, netAmount);
    }

    /**
     * @notice Deposits ETH for a specific job, deducting platform fees
     * @dev Called by SEOEscrow when client funds a job with native ETH
     * @param jobId The job ID to credit with the deposit
     * @custom:fees Deducts 2.5% platform fee, credits net amount to job
     * @custom:payment msg.value contains the gross ETH amount
     * @custom:access Only callable by authorized SEOEscrow contract
     */
    function depositETH(uint256 jobId) external payable nonReentrant onlyEscrow {
        require(msg.value > 0, "SEOFinance: zero ETH");

        uint256 fee = (msg.value * PLATFORM_FEE_BPS) / BPS_DENOMINATOR;
        uint256 netAmount = msg.value - fee;

        _balances[jobId][address(0)] += netAmount;
        feeAmountETH += fee;
        emit ETHDeposited(jobId, netAmount);
    }

    /**
     * @notice Releases ERC20 tokens from escrow to specified recipient
     * @dev Called by SEOEscrow for job completion, dispute resolution, or cancellation
     * @param jobId The job ID releasing funds
     * @param token Address of the ERC20 token to release
     * @param to Recipient address (freelancer, client, or split parties)
     * @param amount Amount to release from the job's escrowed balance
     * @custom:access Only callable by authorized SEOEscrow contract
     * @custom:validation Checks sufficient balance and non-zero recipient
     */
    function releaseERC20(uint256 jobId, address token, address to, uint256 amount) external nonReentrant onlyEscrow {
        require(amount > 0, "SEOFinance: zero amount");
        require(token != address(0), "SEOFinance: token must be ERC20");
        require(_balances[jobId][token] >= amount, "SEOFinance: insufficient balance");
        require(to != address(0), "SEOFinance: zero recipient");

        _balances[jobId][token] -= amount;
        IERC20(token).safeTransfer(to, amount);

        emit ERC20Released(jobId, token, to, amount);
    }

    /**
     * @notice Releases ETH from escrow to specified recipient
     * @dev Called by SEOEscrow for job completion, dispute resolution, or cancellation
     * @param jobId The job ID releasing funds
     * @param to Payable recipient address (freelancer, client, or split parties)
     * @param amount Amount of ETH to release from the job's escrowed balance
     * @custom:access Only callable by authorized SEOEscrow contract
     * @custom:validation Checks sufficient balance and non-zero recipient
     */
    function releaseETH(uint256 jobId, address payable to, uint256 amount) external nonReentrant onlyEscrow {
        require(amount > 0, "SEOFinance: zero amount");
        require(_balances[jobId][address(0)] >= amount, "SEOFinance: insufficient ETH balance");
        require(to != payable(address(0)), "SEOFinance: zero recipient");

        _balances[jobId][address(0)] -= amount;
        (bool ok,) = to.call{value: amount}("");
        require(ok, "SEOFinance: ETH transfer failed");

        emit ETHReleased(jobId, to, amount);
    }

    /**
     * @notice Returns the escrowed balance for a specific job and token
     * @dev Public view function for transparency and external integrations
     * @param jobId The job ID to query
     * @param token Token address to check (address(0) for ETH)
     * @return The amount currently held in escrow for this job and token
     */
    function balanceOf(uint256 jobId, address token) external view returns (uint256) {
        return _balances[jobId][token];
    }

    /**
     * @notice Emergency function to sweep all ERC20 tokens from contract
     * @dev Owner emergency function for contract recovery or migration
     * @param token Address of the ERC20 token to sweep
     * @param to Destination address for swept tokens
     * @custom:emergency Should only be used in emergency situations
     * @custom:security Owner-only function with full token sweep capability
     */
    function sweepERC20(address token, address to) external onlyOwner {
        require(token != address(0), "SEOFinance: token zero");
        uint256 total = IERC20(token).balanceOf(address(this));

        IERC20(token).safeTransfer(to, total);
    }

    /**
     * @notice Emergency function to sweep all ETH from contract
     * @dev Owner emergency function for contract recovery or migration
     * @param to Destination address for swept ETH
     * @custom:emergency Should only be used in emergency situations
     * @custom:security Owner-only function with full ETH sweep capability
     */
    function sweepETH(address payable to) external onlyOwner {
        uint256 balance = address(this).balance;
        (bool ok,) = to.call{value: balance}("");
        require(ok, "SEOFinance: sweep ETH failed");
    }

    /**
     * @notice Allows fee collector to claim accumulated platform fees
     * @dev Fee collector can claim fees for any token (including ETH as address(0))
     * @param token Address of token to claim fees for (address(0) for ETH)
     * @custom:access Only callable by designated fee collector
     * @custom:fees Transfers all accumulated fees and resets counter to zero
     */
    function claimFees(address token) external {
        require(feeCollector != address(0), "SEOFinance: feeCollector not set");
        require(msg.sender == feeCollector, "SEOFinance: not feeCollector");

        if (token == address(0)) {
            uint256 ethFees = feeAmountETH;
            feeAmountETH = 0;
            (bool ok,) = payable(feeCollector).call{value: ethFees}("");
            require(ok, "SEOFinance: ETH fee transfer failed");
        } else {
            uint256 erc20Fees = feeAmountERC20[token];
            feeAmountERC20[token] = 0;
            IERC20(token).safeTransfer(feeCollector, erc20Fees);
        }
    }

    /**
     * @notice Updates the address authorized to collect platform fees
     * @dev Owner administrative function for fee collection management
     * @param _feeCollector New fee collector address
     * @custom:admin Owner-only administrative function
     */
    function setFeeCollector(address _feeCollector) external onlyOwner {
        require(_feeCollector != address(0), "Zero address");
        feeCollector = _feeCollector;
    }

    /**
     * @notice Fallback function to receive ETH deposits
     * @dev Enables direct ETH transfers to the contract
     */
    receive() external payable {}
}
