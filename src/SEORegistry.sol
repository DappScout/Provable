// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title SEORegistry
 * @notice Token whitelist registry for the Provable SEO escrow platform
 * @dev Manages approved ERC20 tokens that can be used for job payments in the escrow system.
 *      Provides centralized control over payment token security and prevents use of malicious tokens.
 *      Integrates with SEOEscrow for real-time token validation during job creation.
 * @custom:security Owner-controlled whitelist prevents malicious token usage
 * @custom:integration Called by SEOEscrow.createAJob() to validate payment tokens
 * @custom:metadata Stores token symbols and decimals for UI/display purposes
 * @custom:flexibility Allows disabling tokens without removing metadata
 */
contract SEORegistry {
    /// @notice Mapping of token addresses to their whitelist status
    /// @dev true = token is allowed for job payments, false = not allowed
    mapping(address => bool) public allowedTokens;

    /**
     * @notice Token metadata structure for storing display and validation information
     * @dev Contains essential token information for UI display and validation
     */
    struct TokenInfo {
        string symbol;      // Token symbol for display purposes
        uint8 decimals;     // Token decimals for amount calculations
        bool active;        // Whether token is currently active (can be disabled independently)
    }

    /// @notice Mapping of token addresses to their detailed information
    mapping(address => TokenInfo) public tokenInfo;
    
    /// @notice Contract owner with administrative privileges to manage token whitelist
    address public owner;

    /// @notice Emitted when a new token is added to the whitelist
    /// @param token Address of the whitelisted token
    /// @param symbol Token symbol for identification
    event TokenListed(address indexed token, string symbol);
    
    /// @notice Emitted when a token is removed from the whitelist
    /// @param token Address of the delisted token
    event TokenUnlisted(address indexed token);
    
    /// @notice Emitted when base price is updated (legacy event, may be unused)
    /// @param newPrice The new base price value
    event BasePriceUpdated(uint256 newPrice);

    /**
     * @notice Initializes the token registry with a base token automatically whitelisted
     * @dev Sets deployer as owner and automatically whitelists the specified base token
     * @param _baseToken Address of the base token to be auto-whitelisted (e.g., USDC, USDT)
     * @custom:setup Base token is immediately available for use in escrow jobs
     */
    constructor(address _baseToken) {
        owner = msg.sender;
        allowedTokens[_baseToken] = true;
        tokenInfo[_baseToken] = TokenInfo("BASE", 18, true);
    }

    /**
     * @notice Restricts function access to the contract owner only
     * @dev Used for administrative functions like token whitelist management
     */
    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    /**
     * @notice Adds a new token to the whitelist with metadata
     * @dev Owner-only function to whitelist ERC20 tokens for use in escrow jobs
     * @param token Address of the ERC20 token to whitelist
     * @param symbol Token symbol for display and identification
     * @param decimals Number of decimals the token uses
     * @custom:security Only owner can whitelist tokens to prevent malicious token inclusion
     * @custom:integration Whitelisted tokens become available for job creation in SEOEscrow
     */
    function allowToken(address token, string calldata symbol, uint8 decimals) external onlyOwner {
        allowedTokens[token] = true;
        tokenInfo[token] = TokenInfo(symbol, decimals, true);
        emit TokenListed(token, symbol);
    }

    /**
     * @notice Removes a token from the whitelist while preserving its metadata
     * @dev Sets both allowedTokens and active status to false, but keeps TokenInfo for reference
     * @param token Address of the token to remove from whitelist
     * @custom:security Owner can quickly disable problematic tokens
     * @custom:preservation Token metadata is preserved even when disabled
     */
    function disallowToken(address token) external onlyOwner {
        allowedTokens[token] = false;
        tokenInfo[token].active = false;
        emit TokenUnlisted(token);
    }

    /**
     * @notice Checks if a token is currently allowed for use in escrow jobs
     * @dev Public view function used by SEOEscrow for token validation
     * @param token Address of the token to check
     * @return bool True if token is whitelisted and can be used for payments
     * @custom:integration Called by SEOEscrow.createAJob() to validate payment tokens
     */
    function isAllowed(address token) external view returns (bool) {
        return allowedTokens[token];
    }
}
