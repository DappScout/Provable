// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

/**
 * @title Constants
 * @notice System-wide constants for the Provable SEO escrow platform
 * @dev Inherited by SEOEscrow and SEOFinance contracts
 */
contract Constants {
    /**
     * @notice Maximum concurrent jobs per client (prevents spam)
     * @dev Used in SEOEscrow.createAJob() to prevent DoS attacks
     */
    uint256 internal constant MAX_JOBS_PER_CLIENT = 5;
    
    /**
     * @notice Platform fee in basis points (250 = 2.5%)
     * @dev Used in fee calculation: (amount * PLATFORM_FEE_BPS) / BPS_DENOMINATOR
     */
    uint256 public constant PLATFORM_FEE_BPS = 250;

    /**
     * @notice Basis points denominator for percentage calculations
     * @dev Standard denominator for precise percentage math without floats
     */
    uint256 public constant BPS_DENOMINATOR = 10000;


    /**
     * @notice Client review period before automatic fund release (7 days)
     * @dev Used by Chainlink Automation to trigger auto-completion after deadline
     */
    uint256 public constant REVIEW_PERIOD = 7 days;

    /**
     * @notice Max jobs checked per Chainlink upkeep (gas optimization)
     * @dev Limits gas usage in checkUpkeep() by capping job iteration
     */
    uint256 public constant MAX_JOBS_TO_CHECK = 20;
}
