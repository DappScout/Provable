// SPDX-License-Identifier: MIT
/*
 * ⚠️ ⚠️ ⚠️ WARNING: NOT PRODUCTION READY ⚠️ ⚠️ ⚠️
 * 
 * This smart contract is in ALPHA/DEVELOPMENT stage and has NOT been:
 * - Security audited by professional auditors
 * - Tested comprehensively in production environments
 * - Reviewed for all edge cases and attack vectors
 * 
 * DO NOT USE WITH REAL FUNDS ON MAINNET
 * 
 * This code is provided for:
 * - Development and testing purposes only
 * - Educational and demonstration use
 * - Testnet deployments (Base Sepolia recommended)
 * 
 * The authors assume NO LIABILITY for any losses incurred from using this code.
 * Use at your own risk.
 * 
 * For production use, this contract MUST undergo:
 * ✓ Professional security audit
 * ✓ Comprehensive testing (unit, integration, fuzzing)
 * ✓ Legal and compliance review
 * ✓ Community review and bug bounty program
 */

pragma solidity 0.8.30;

import {SEOEscrow} from "./SEOEscrow.sol";

/**
 * @title SEOArbiter
 * @notice Dispute resolution contract for the Provable SEO escrow platform
 * @dev Manages whitelist of authorized arbiters who can resolve disputes between clients and freelancers.
 *      Works in conjunction with SEOEscrow to provide fair dispute resolution mechanism.
 * @custom:security Uses centralized trust model - owner controls arbiter whitelist
 * @custom:workflow 1) Dispute opened in SEOEscrow 2) Arbiter calls resolveDisputeOnEscrow() 3) Funds split per decision
 * @custom:integration Calls back to SEOEscrow.resolveDispute() to execute fund splits
 */
contract SEOArbiter {
    /// @notice Reference to the main SEOEscrow contract for dispute resolution callbacks
    SEOEscrow public escrow;
    
    /// @notice Contract owner who can manage arbiters and escrow configuration
    address public owner;

    /// @notice Tracks which job disputes have already been resolved to prevent double resolution
    /// @dev jobId => resolved status mapping
    mapping(uint256 => bool) public resolvedDisputes;
    
    /// @notice Whitelist of authorized arbiters who can resolve disputes
    /// @dev arbiter address => authorized status mapping
    mapping(address => bool) public isArbiter;

    /// @notice Emitted when a new arbiter is added to the whitelist
    /// @param arbiter Address of the newly authorized arbiter
    event ArbiterAdded(address indexed arbiter);
    
    /// @notice Emitted when an arbiter is removed from the whitelist
    /// @param arbiter Address of the arbiter being removed
    event ArbiterRemoved(address indexed arbiter);

    /**
     * @notice Initializes the arbiter contract with the deployer as owner
     * @dev Sets up initial ownership but escrow contract must be set separately via setEscrow()
     */
    constructor() {
        owner = msg.sender;
    }

    /**
     * @notice Restricts access to contract owner only
     * @dev Used for administrative functions like adding/removing arbiters
     */
    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    /**
     * @notice Restricts access to whitelisted arbiters only
     * @dev Used for dispute resolution functions
     */
    modifier onlyArbiter() {
        require(isArbiter[msg.sender], "Not arbiter");
        _;
    }

    /**
     * @notice Sets the SEOEscrow contract address for dispute resolution callbacks
     * @dev Required during deployment due to circular dependency pattern
     * @param _escrow Address of the deployed SEOEscrow contract
     */
    function setEscrow(SEOEscrow _escrow) external onlyOwner {
        require(address(_escrow) != address(0), "SEOFinance: zero escrow");
        escrow = _escrow;
    }

    /**
     * @notice Adds a new address to the authorized arbiters whitelist
     * @dev Only owner can manage arbiter permissions
     * @param _arbiter Address to be granted arbiter privileges
     */
    function addArbiter(address _arbiter) external onlyOwner {
        isArbiter[_arbiter] = true;
        emit ArbiterAdded(_arbiter);
    }

    /**
     * @notice Removes an address from the authorized arbiters whitelist
     * @dev Only owner can revoke arbiter permissions
     * @param _arbiter Address to have arbiter privileges revoked
     */
    function removeArbiter(address _arbiter) external onlyOwner {
        isArbiter[_arbiter] = false;
        emit ArbiterRemoved(_arbiter);
    }

    /**
     * @notice Resolves a dispute by deciding how to split escrowed funds between parties
     * @dev Core dispute resolution function - calls back to SEOEscrow to execute the decision
     * @param jobId The job ID with the dispute to resolve
     * @param clientAmount Amount of escrowed funds to release to the client
     * @param freelancerAmount Amount of escrowed funds to release to the freelancer
     */
    function resolveDisputeOnEscrow(uint256 jobId, uint256 clientAmount, uint256 freelancerAmount)
        external
        onlyArbiter
    {
        require(!resolvedDisputes[jobId], "Already resolved");

        escrow.resolveDispute(jobId, clientAmount, freelancerAmount);

        resolvedDisputes[jobId] = true;
    }

    /**
     * @notice Transfers contract ownership to a new address
     * @dev New owner will control arbiter management and contract configuration
     * @param newOwner Address of the new contract owner
     */
    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "Invalid owner");
        owner = newOwner;
    }
}
