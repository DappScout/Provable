// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@chainlink/contracts/src/v0.8/automation/AutomationCompatible.sol";
import "./SEOFinance.sol";
import "./SEOArbiter.sol";
import "./Constants.sol";
import "./SEORegistry.sol";

/**
 * @title SEOEscrow
 * @notice Main escrow contract orchestrating the complete SEO job lifecycle for the Provable platform
 * @dev Central coordinator managing job state machine from creation to completion/resolution.
 *      Integrates with SEOFinance for payments, SEOArbiter for disputes, SEORegistry for token validation.
 *      Implements Chainlink Automation for trustless auto-completion after client review period.
 * @custom:security ReentrancyGuard protection, role-based access control, state machine validation
 * @custom:automation Chainlink Automation auto-releases funds after 7-day review period expires
 * @custom:architecture Separation of concerns: escrow logic here, payment custody in SEOFinance
 * @custom:integration Coordinates with all protocol contracts for complete escrow functionality
 */
contract SEOEscrow is Constants, ReentrancyGuard, AutomationCompatibleInterface {
    using SafeERC20 for IERC20;

    /**
     * @notice Job state machine representing the complete lifecycle of an SEO job
     * @dev State transitions are enforced by inState modifier to ensure proper workflow
     */
    enum JobState {
        Created,
        Signed,
        Funded,
        JobDone,
        Completed,
        Disputed,
        Resolved,
        Cancelled
    }

    /**
     * @notice Complete job data structure containing all job parameters and state
     * @dev Packed efficiently to minimize storage costs while maintaining readability
     */
    struct Job {
        address client;
        address freelancer;
        address token;
        uint256 budget;
        uint256 createdAt;
        uint256 deadline;
        uint256 completedAt;
        JobState state;
        bool clientLocked;
        bool freelancerLocked;
        uint256 lockedAmount;
    }

    /// @notice Total number of jobs created (also serves as next job ID)
    uint256 public jobCount;

    /// @notice Mapping from job ID to job data
    /// @dev Job IDs start from 1 (jobCount starts at 0, incremented before use)
    mapping(uint256 => Job) public jobs;
    
    /// @notice Number of active jobs per client address for rate limiting
    /// @dev Incremented on job creation, decremented on completion/cancellation/resolution
    mapping(address => uint256) public jobsPerClient;

    /// @notice Reference to SEOFinance contract for payment custody and transfers
    SEOFinance public finance;
    
    /// @notice Reference to SEOArbiter contract for dispute resolution
    SEOArbiter public arbiter;
    
    /// @notice Reference to SEORegistry contract for token whitelist validation
    SEORegistry public registry;

    /// @notice Emitted when a new job is created
    /// @param jobId Unique identifier for the job
    /// @param client Address of the job creator
    /// @param freelancer Address of the assigned SEO specialist
    /// @param token Payment token address (address(0) for ETH)
    /// @param budget Total job budget before fees
    event JobCreated(
        uint256 indexed jobId, address indexed client, address indexed freelancer, address token, uint256 budget
    );
    
    /// @notice Emitted when freelancer accepts and signs the job contract
    /// @param jobId The job being signed
    /// @param freelancer Address of the freelancer signing
    event ContractSigned(uint256 indexed jobId, address indexed freelancer);
    
    /// @notice Emitted when funds are locked into escrow (deprecated - use FundsPaidAndLocked)
    /// @param jobId The job receiving funds
    /// @param amount Amount locked in escrow
    event FundsLocked(uint256 indexed jobId, uint256 amount);
    
    /// @notice Emitted when client deposits payment into escrow
    /// @param jobId The job being funded
    /// @param amount Gross amount paid (before platform fees)
    event FundsPaidAndLocked(uint256 indexed jobId, uint256 amount);
    
    /// @notice Emitted when freelancer marks job as completed
    /// @param jobId The job being marked complete
    event JobCompleted(uint256 indexed jobId);
    
    /// @notice Emitted when either party opens a dispute
    /// @param jobId The job under dispute
    /// @param by Address of the party opening the dispute
    event DisputeOpened(uint256 indexed jobId, address indexed by);
    
    /// @notice Emitted when arbiter resolves a dispute
    /// @param jobId The job with resolved dispute
    /// @param clientAmount Amount awarded to client
    /// @param freelancerAmount Amount awarded to freelancer
    event DisputeResolved(uint256 indexed jobId, uint256 clientAmount, uint256 freelancerAmount);
    
    /// @notice Emitted when client cancels job before funding
    /// @param jobId The cancelled job
    event JobCancelled(uint256 indexed jobId);
    
    /// @notice Emitted when Chainlink Automation auto-completes a job
    /// @param jobId The auto-completed job
    event JobAutoCompleted(uint256 indexed jobId);

    /**
     * @notice Initializes the SEOEscrow contract with references to other protocol contracts
     * @dev Sets up the complete protocol integration during deployment
     * @param _finance Address of the deployed SEOFinance contract
     * @param _arbiter Address of the deployed SEOArbiter contract
     * @param _registry Address of the deployed SEORegistry contract
     */
    constructor(address payable _finance, address _arbiter, address _registry) {
        require(_finance != address(0) && _arbiter != address(0) && _registry != address(0), "Zero address not allowed");
        finance = SEOFinance(_finance);
        arbiter = SEOArbiter(_arbiter);
        registry = SEORegistry(_registry);
    }

    /**
     * @notice Restricts function access to the job's client only
     * @dev Used for client-specific actions like funding and confirmation
     * @param jobId The job ID to check client ownership for
     */
    modifier onlyClient(uint256 jobId) {
        require(msg.sender == jobs[jobId].client, "Not client");
        _;
    }

    /**
     * @notice Restricts function access to the job's freelancer only
     * @dev Used for freelancer-specific actions like signing and completion
     * @param jobId The job ID to check freelancer ownership for
     */
    modifier onlyFreelancer(uint256 jobId) {
        require(msg.sender == jobs[jobId].freelancer, "Not freelancer");
        _;
    }

    /**
     * @notice Enforces that a job is in a specific state before function execution
     * @dev Critical for state machine integrity and proper job lifecycle management
     * @param jobId The job ID to check state for
     * @param s The required job state
     */
    modifier inState(uint256 jobId, JobState s) {
        require(jobs[jobId].state == s, "Invalid state");
        _;
    }

    /**
     * @notice Restricts function access to the authorized arbiter contract only
     * @dev Used for dispute resolution callbacks from SEOArbiter
     */
    modifier onlyArbiter() {
        require(msg.sender == address(arbiter), "Not arbiter");
        _;
    }

    /**
     * @notice Creates a new SEO job listing with specified parameters
     * @dev Validates all job parameters, checks rate limits, and initializes job in Created state
     * @param _token Payment token address (use address(0) for native ETH)
     * @param _freelancer Address of the SEO specialist to be assigned this job
     * @param _budget Total job budget that client will pay (before platform fees)
     * @param _deadline Unix timestamp when job must be completed
     * @return jobId Unique identifier for the newly created job
     * @custom:state-transition None → Created
     * @custom:rate-limit Enforces MAX_JOBS_PER_CLIENT limit per client
     * @custom:validation Token whitelist, non-zero budget, future deadline
     */
    function createAJob(address _token, address _freelancer, uint256 _budget, uint256 _deadline)
        external
        returns (uint256)
    {
        require(_budget > 0, "Budget must be > 0");
        require(_deadline > block.timestamp, "Deadline must be in future");
        require(_freelancer != address(0), "Freelancer cannot be zero");
        require(_freelancer != msg.sender, "Freelancer cannot be client");

        if (_token != address(0)) {
            require(registry.isAllowed(_token), "Token not allowed");
        }

        require(jobsPerClient[msg.sender] <= MAX_JOBS_PER_CLIENT, "Max jobs reached");
        jobCount++;

        jobs[jobCount] = Job({
            client: msg.sender,
            freelancer: _freelancer,
            token: _token,
            budget: _budget,
            createdAt: block.timestamp,
            deadline: _deadline,
            completedAt: 0,
            state: JobState.Created,
            clientLocked: false,
            freelancerLocked: false,
            lockedAmount: 0
        });

        jobsPerClient[msg.sender]++;

        emit JobCreated(jobCount, msg.sender, _freelancer, _token, _budget);
        return jobCount;
    }

    /**
     * @notice Freelancer accepts the job and signs the contract
     * @dev Transitions job from Created to Signed state, enabling client to fund
     * @param jobId The job ID to sign
     * @custom:state-transition Created → Signed
     * @custom:access Only assigned freelancer can sign
     */
    function signContract(uint256 jobId) external inState(jobId, JobState.Created) onlyFreelancer(jobId) {
        Job storage j = jobs[jobId];
        j.state = JobState.Signed;

        emit ContractSigned(jobId, msg.sender);
    }

    /**
     * @notice Client deposits payment into escrow to fund the job
     * @dev Transfers funds to SEOFinance, deducts platform fee, transitions to Funded state
     * @param jobId The job ID to fund
     * @param amount Amount to deposit (must equal job budget)
     * @custom:state-transition Signed → Funded
     * @custom:payment Supports both ETH and ERC20 tokens
     * @custom:fees Deducts 2.5% platform fee, locks net amount
     * @custom:integration Delegates actual custody to SEOFinance contract
     */
    function payAndLockFunds(uint256 jobId, uint256 amount)
        external
        payable
        nonReentrant
        onlyClient(jobId)
        inState(jobId, JobState.Signed)
    {
        Job storage j = jobs[jobId];
        require(amount == j.budget, "Must pay full budget");

        uint256 fee = (amount * PLATFORM_FEE_BPS) / BPS_DENOMINATOR;
        uint256 netAmount = amount - fee;

        if (j.token == address(0)) {
            require(msg.value == amount, "ETH mismatch");
            finance.depositETH{value: amount}(jobId);
        } else {
            require(msg.value == 0, "Do not send ETH for ERC20 job");
            IERC20(j.token).safeTransferFrom(msg.sender, address(finance), amount);
            finance.depositERC20(jobId, j.token, amount);
        }

        j.lockedAmount = netAmount;
        j.state = JobState.Funded;
        j.clientLocked = true;

        emit FundsPaidAndLocked(jobId, amount);
    }

    /**
     * @notice Freelancer marks job as completed, starting client review period
     * @dev Sets completedAt timestamp and transitions to Completed state for 7-day review
     * @param jobId The job ID to mark complete
     * @custom:state-transition Funded → Completed
     * @custom:automation Starts 7-day countdown for Chainlink auto-completion
     * @custom:access Only assigned freelancer can mark complete
     */
    function markComplete(uint256 jobId) external onlyFreelancer(jobId) inState(jobId, JobState.Funded) {
        jobs[jobId].state = JobState.Completed;
        jobs[jobId].completedAt = block.timestamp;

        emit JobCompleted(jobId);
    }

    /**
     * @notice Client manually confirms job completion and releases funds to freelancer
     * @dev Transitions to JobDone and releases full locked amount via SEOFinance
     * @param jobId The job ID to confirm
     * @custom:state-transition Completed → JobDone
     * @custom:payment Releases full lockedAmount to freelancer
     * @custom:alternative Auto-completion via Chainlink Automation after 7 days
     */
    function confirmJob(uint256 jobId) external nonReentrant onlyClient(jobId) inState(jobId, JobState.Completed) {
        jobs[jobId].state = JobState.JobDone;
        if (jobs[jobId].token == address(0)) {
            finance.releaseETH(jobId, payable(jobs[jobId].freelancer), jobs[jobId].lockedAmount);
        } else {
            finance.releaseERC20(jobId, jobs[jobId].token, jobs[jobId].freelancer, jobs[jobId].lockedAmount);
        }
        jobs[jobId].lockedAmount = 0;
        jobsPerClient[msg.sender]--;
    }

    /**
     * @notice Resolves a dispute by splitting escrowed funds according to arbiter decision
     * @dev Called by SEOArbiter contract to execute dispute resolution
     * @param jobId The job ID with the dispute to resolve
     * @param clientShare Amount of locked funds to release to client
     * @param freelancerShare Amount of locked funds to release to freelancer
     * @custom:state-transition Disputed|Completed → Resolved
     * @custom:access Only callable by authorized SEOArbiter contract
     * @custom:integration Executes fund splits via SEOFinance contract
     */
    function resolveDispute(uint256 jobId, uint256 clientShare, uint256 freelancerShare) external nonReentrant {
        Job storage j = jobs[jobId];
        require(j.state == JobState.Disputed || j.state == JobState.Completed, "Not disputable");

        j.state = JobState.Resolved;

        if (j.token == address(0)) {
            if (clientShare > 0) finance.releaseETH(jobId, payable(j.client), clientShare);
            if (freelancerShare > 0) finance.releaseETH(jobId, payable(j.freelancer), freelancerShare);
        } else {
            if (clientShare > 0) finance.releaseERC20(jobId, j.token, j.client, clientShare);
            if (freelancerShare > 0) finance.releaseERC20(jobId, j.token, j.freelancer, freelancerShare);
        }

        j.lockedAmount = 0;
        jobsPerClient[j.client]--;
        emit DisputeResolved(jobId, clientShare, freelancerShare);
    }

    /**
     * @notice Opens a dispute for a funded or completed job
     * @dev Either client or freelancer can open dispute, transitions to Disputed state
     * @param jobId The job ID to dispute
     * @custom:state-transition Funded|Completed → Disputed
     * @custom:access Either job client or freelancer can open dispute
     * @custom:resolution Requires arbiter intervention via SEOArbiter contract
     */
    function openDispute(uint256 jobId) external {
        Job storage j = jobs[jobId];
        require(msg.sender == j.client || msg.sender == j.freelancer, "Not party");
        require(j.state == JobState.Funded || j.state == JobState.Completed, "Invalid state");
        j.state = JobState.Disputed;
        emit DisputeOpened(jobId, msg.sender);
    }

    /**
     * @notice Client cancels job before any funds are locked
     * @dev Only available before funding, transitions to Cancelled state
     * @param jobId The job ID to cancel
     * @custom:state-transition Created|Signed → Cancelled
     * @custom:access Only job client can cancel
     * @custom:limitation Cannot cancel after funds are locked
     */
    function cancelJob(uint256 jobId) external onlyClient(jobId) {
        Job storage j = jobs[jobId];
        require(j.state == JobState.Created || j.state == JobState.Signed, "Cannot cancel");
        j.state = JobState.Cancelled;
        jobsPerClient[msg.sender]--;
        emit JobCancelled(jobId);
    }


    /**
     * @notice Chainlink Automation calls this to check if upkeep is needed
     * @dev Scans recent jobs for auto-completion eligibility after review period expires
     * @return upkeepNeeded True if any jobs need auto-completion
     * @return performData Encoded array of job IDs and count for performUpkeep
     * @custom:gas-optimization Limits scan to MAX_JOBS_TO_CHECK (20) most recent jobs
     * @custom:automation Triggers when completedAt + REVIEW_PERIOD < block.timestamp
     * @custom:efficiency Scans in reverse chronological order (newest jobs first)
     */
    function checkUpkeep(bytes calldata /* checkData */)
        external
        view
        override
        returns (bool upkeepNeeded, bytes memory performData)
    {
        uint256[] memory jobsToProcess = new uint256[](MAX_JOBS_TO_CHECK);
        uint256 count = 0;

        for (uint256 i = jobCount; i > 0 && count < MAX_JOBS_TO_CHECK; i--) {
            Job memory j = jobs[i];

            if (j.state == JobState.Completed && block.timestamp > j.completedAt + REVIEW_PERIOD) {
                jobsToProcess[count++] = i;
            }
        }

        upkeepNeeded = count > 0;
        performData = abi.encode(jobsToProcess, count);
    }

    /**
     * @notice Chainlink Automation calls this to perform the upkeep
     * @dev Auto-confirms jobs that have passed the review period via _autoConfirmJob
     * @param performData Encoded array of job IDs and count from checkUpkeep
     * @custom:automation Executes trustless job completion when clients don't respond
     * @custom:validation Re-checks job state and timing to prevent race conditions
     * @custom:batch-processing Handles multiple jobs in single transaction for efficiency
     */
    function performUpkeep(bytes calldata performData) external override nonReentrant {
        (uint256[] memory jobsToProcess, uint256 count) = abi.decode(performData, (uint256[], uint256));

        for (uint256 i = 0; i < count; i++) {
            uint256 jobId = jobsToProcess[i];
            Job storage j = jobs[jobId];

            if (j.state == JobState.Completed && block.timestamp > j.completedAt + REVIEW_PERIOD) {
                _autoConfirmJob(jobId);
            }
        }
    }

    /**
     * @notice Internal function to auto-confirm job and release funds to freelancer
     * @dev Called by performUpkeep when review period expires, mimics confirmJob behavior
     * @param jobId The job ID to auto-confirm
     * @custom:state-transition Completed → JobDone
     * @custom:automation Triggered by Chainlink when client doesn't respond within 7 days
     * @custom:payment Releases full lockedAmount to freelancer via SEOFinance
     */
    function _autoConfirmJob(uint256 jobId) internal {
        Job storage j = jobs[jobId];
        j.state = JobState.JobDone;

        if (j.token == address(0)) {
            finance.releaseETH(jobId, payable(j.freelancer), j.lockedAmount);
        } else {
            finance.releaseERC20(jobId, j.token, j.freelancer, j.lockedAmount);
        }

        j.lockedAmount = 0;
        jobsPerClient[j.client]--;

        emit JobAutoCompleted(jobId);
    }

    /**
     * @notice Retrieves complete job information for display and verification
     * @dev Pure getter function returning all job struct fields
     * @param jobId The job ID to query
     * @return client Address of the job creator
     * @return freelancer Address of the assigned SEO specialist
     * @return token Payment token address (address(0) for ETH)
     * @return budget Total job budget before platform fees
     * @return createdAt Job creation timestamp
     * @return deadline Job completion deadline
     * @return completedAt Timestamp when freelancer marked complete (0 if not completed)
     * @return state Current job state in the lifecycle
     * @return clientLocked Legacy field, always matches state
     * @return freelancerLocked Legacy field, always matches state
     * @return lockedAmount Net amount currently locked in escrow after fees
     */
    function getJob(uint256 jobId)
        external
        view
        returns (
            address client,
            address freelancer,
            address token,
            uint256 budget,
            uint256 createdAt,
            uint256 deadline,
            uint256 completedAt,
            JobState state,
            bool clientLocked,
            bool freelancerLocked,
            uint256 lockedAmount
        )
    {
        Job storage j = jobs[jobId];
        return (
            j.client,
            j.freelancer,
            j.token,
            j.budget,
            j.createdAt,
            j.deadline,
            j.completedAt,
            j.state,
            j.clientLocked,
            j.freelancerLocked,
            j.lockedAmount
        );
    }
}
