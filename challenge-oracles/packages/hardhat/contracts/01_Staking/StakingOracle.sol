// SPDX-License-Identifier: MIT
pragma solidity >=0.8.0 <0.9.0;

import { ORA } from "./OracleToken.sol";
import { StatisticsUtils } from "../utils/StatisticsUtils.sol";

contract StakingOracle {
    using StatisticsUtils for uint256[];

    /////////////////
    /// Errors //////
    /////////////////

    error NodeNotRegistered();
    error InsufficientStake();
    error NodeAlreadyRegistered();
    error NoRewardsAvailable();
    error OnlyPastBucketsAllowed();
    error NodeAlreadySlashed();
    error AlreadyReportedInCurrentBucket();
    error NotDeviated();
    error WaitingPeriodNotOver();
    error InvalidPrice();
    error IndexOutOfBounds();
    error NodeNotAtGivenIndex();
    error TransferFailed();
    error MedianNotRecorded();
    error BucketMedianAlreadyRecorded();
    error NodeDidNotReport();

    //////////////////////
    /// State Variables //
    //////////////////////

    ORA public oracleToken;

    struct OracleNode {
        uint256 stakedAmount;
        uint256 lastReportedBucket;
        uint256 reportCount;
        uint256 claimedReportCount;
        uint256 firstBucket; // block when node registered
        bool active;
    }

    struct BlockBucket {
        mapping(address => bool) slashedOffenses;
        address[] reporters;
        uint256[] prices;
        uint256 medianPrice;
    }

    mapping(address => OracleNode) public nodes;
    mapping(uint256 => BlockBucket) public blockBuckets; // one bucket per 24 blocks
    address[] public nodeAddresses;

    uint256 public constant MINIMUM_STAKE = 100 ether;
    uint256 public constant BUCKET_WINDOW = 24; // 24 blocks
    uint256 public constant SLASHER_REWARD_PERCENTAGE = 10;
    uint256 public constant REWARD_PER_REPORT = 1 ether; // ORA Token reward per report
    uint256 public constant INACTIVITY_PENALTY = 1 ether;
    uint256 public constant MISREPORT_PENALTY = 100 ether;
    uint256 public constant MAX_DEVIATION_BPS = 1000; // 10% default threshold
    uint256 public constant WAITING_PERIOD = 2; // 2 buckets after last report before exit allowed

    ////////////////
    /// Events /////
    ////////////////

    event NodeRegistered(address indexed node, uint256 stakedAmount);
    event PriceReported(address indexed node, uint256 price, uint256 bucketNumber);
    event BucketMedianRecorded(uint256 indexed bucketNumber, uint256 medianPrice);
    event NodeSlashed(address indexed node, uint256 amount);
    event NodeRewarded(address indexed node, uint256 amount);
    event StakeAdded(address indexed node, uint256 amount);
    event NodeExited(address indexed node, uint256 amount);

    ///////////////////
    /// Modifiers /////
    ///////////////////

    /**
     * @notice Modifier to restrict function access to registered oracle nodes
     * @dev Checks if the sender has a registered node in the mapping
     */
    modifier onlyNode() {
        if (nodes[msg.sender].active == false) revert NodeNotRegistered();
        _;
    }

    ///////////////////
    /// Constructor ///
    ///////////////////

    constructor(address oraTokenAddress) {
        oracleToken = ORA(payable(oraTokenAddress));
    }

    ///////////////////
    /// Functions /////
    ///////////////////

    function registerNode(uint256 amount) public {
        if (nodes[msg.sender].active) revert NodeAlreadyRegistered();
        if (amount < MINIMUM_STAKE) revert InsufficientStake();

        bool ok = oracleToken.transferFrom(msg.sender, address(this), amount);
        if (!ok) revert TransferFailed();

        nodes[msg.sender] = OracleNode({
            stakedAmount: amount,
            lastReportedBucket: 0,
            reportCount: 0,
            claimedReportCount: 0,
            firstBucket: getCurrentBucketNumber(),
            active: true
        });
        nodeAddresses.push(msg.sender);

        emit NodeRegistered(msg.sender, amount);
    }

    function addStake(uint256 amount) public onlyNode {
        if (amount == 0) revert InsufficientStake();
        bool ok = oracleToken.transferFrom(msg.sender, address(this), amount);
        if (!ok) revert TransferFailed();

        nodes[msg.sender].stakedAmount += amount;
        emit StakeAdded(msg.sender, amount);
    }

    function reportPrice(uint256 price) public onlyNode {
        if (getEffectiveStake(msg.sender) < MINIMUM_STAKE) revert InsufficientStake();
        if (price == 0) revert InvalidPrice();
        uint256 currentBucket = getCurrentBucketNumber();
        OracleNode storage node = nodes[msg.sender];
        if (node.lastReportedBucket == currentBucket) revert AlreadyReportedInCurrentBucket();

        BlockBucket storage bucket = blockBuckets[currentBucket];
        bucket.reporters.push(msg.sender);
        bucket.prices.push(price);

        node.lastReportedBucket = currentBucket;
        node.reportCount += 1;

        emit PriceReported(msg.sender, price, currentBucket);
    }

    function recordBucketMedian(uint256 bucketNumber) public {
        if (bucketNumber >= getCurrentBucketNumber()) revert OnlyPastBucketsAllowed();
        BlockBucket storage bucket = blockBuckets[bucketNumber];
        if (bucket.medianPrice != 0) revert BucketMedianAlreadyRecorded();
        if (bucket.prices.length == 0) revert MedianNotRecorded();

        uint256[] memory sortedPrices = bucket.prices;
        sortedPrices.sort();
        uint256 med = sortedPrices.getMedian();
        bucket.medianPrice = med;

        emit BucketMedianRecorded(bucketNumber, med);
    }

    function claimReward() public {
        OracleNode storage node = nodes[msg.sender];
        if (!node.active && node.reportCount == node.claimedReportCount) revert NoRewardsAvailable();
        uint256 unclaimed = node.reportCount - node.claimedReportCount;
        if (unclaimed == 0) revert NoRewardsAvailable();

        node.claimedReportCount = node.reportCount;
        uint256 rewardAmount = unclaimed * REWARD_PER_REPORT;
        oracleToken.mint(msg.sender, rewardAmount);
        emit NodeRewarded(msg.sender, rewardAmount);
    }

    function slashNode(
        address nodeToSlash,
        uint256 bucketNumber,
        uint256 reportIndex,
        uint256 nodeAddressesIndex
    ) public {
        if (bucketNumber >= getCurrentBucketNumber()) revert OnlyPastBucketsAllowed();
        if (nodeAddressesIndex >= nodeAddresses.length) revert IndexOutOfBounds();
        if (nodeAddresses[nodeAddressesIndex] != nodeToSlash) revert NodeNotAtGivenIndex();

        BlockBucket storage bucket = blockBuckets[bucketNumber];
        if (bucket.medianPrice == 0) revert MedianNotRecorded();
        if (bucket.slashedOffenses[nodeToSlash]) revert NodeAlreadySlashed();
        if (reportIndex >= bucket.reporters.length) revert IndexOutOfBounds();
        if (bucket.reporters[reportIndex] != nodeToSlash) revert NodeNotAtGivenIndex();

        uint256 reportedPrice = bucket.prices[reportIndex];
        if (!_checkPriceDeviated(reportedPrice, bucket.medianPrice)) revert NotDeviated();

        bucket.slashedOffenses[nodeToSlash] = true;

        OracleNode storage targetNode = nodes[nodeToSlash];
        uint256 penalty = targetNode.stakedAmount < MISREPORT_PENALTY ? targetNode.stakedAmount : MISREPORT_PENALTY;
        targetNode.stakedAmount -= penalty;

        uint256 slasherReward = (penalty * SLASHER_REWARD_PERCENTAGE) / 100;
        if (slasherReward > 0) {
            bool ok = oracleToken.transfer(msg.sender, slasherReward);
            if (!ok) revert TransferFailed();
        }

        if (targetNode.stakedAmount == 0) {
            targetNode.active = false;
            _removeNode(nodeToSlash, nodeAddressesIndex);
        }

        emit NodeSlashed(nodeToSlash, penalty);
    }

    function exitNode(uint256 index) public onlyNode {
        if (index >= nodeAddresses.length) revert IndexOutOfBounds();
        if (nodeAddresses[index] != msg.sender) revert NodeNotAtGivenIndex();

        OracleNode storage node = nodes[msg.sender];
        uint256 currentBucket = getCurrentBucketNumber();
        if (currentBucket < node.lastReportedBucket + WAITING_PERIOD) revert WaitingPeriodNotOver();

        uint256 stakeToReturn = getEffectiveStake(msg.sender);
        node.stakedAmount = 0;
        node.active = false;
        _removeNode(msg.sender, index);

        if (stakeToReturn > 0) {
            bool ok = oracleToken.transfer(msg.sender, stakeToReturn);
            if (!ok) revert TransferFailed();
        }

        emit NodeExited(msg.sender, stakeToReturn);
    }

    function getNodeAddresses() public view returns (address[] memory) {
        return nodeAddresses;
    }

    function getLatestPrice() public view returns (uint256) {
        uint256 currentBucket = getCurrentBucketNumber();
        for (uint256 b = currentBucket - 1; b >= 1; b--) {
            if (blockBuckets[b].medianPrice != 0) {
                return blockBuckets[b].medianPrice;
            }
            if (b == 1) break;
        }
        revert MedianNotRecorded();
    }

    function getPastPrice(uint256 bucketNumber) public view returns (uint256) {
        uint256 med = blockBuckets[bucketNumber].medianPrice;
        if (med == 0) revert MedianNotRecorded();
        return med;
    }

    function getSlashedStatus(
        address nodeAddress,
        uint256 bucketNumber
    ) public view returns (uint256 price, bool slashed) {
        BlockBucket storage bucket = blockBuckets[bucketNumber];
        slashed = bucket.slashedOffenses[nodeAddress];
        for (uint256 i = 0; i < bucket.reporters.length; i++) {
            if (bucket.reporters[i] == nodeAddress) {
                price = bucket.prices[i];
                break;
            }
        }
    }

    function getEffectiveStake(address nodeAddress) public view returns (uint256) {
        OracleNode storage node = nodes[nodeAddress];
        if (!node.active && node.stakedAmount == 0) return 0;

        uint256 currentBucket = getCurrentBucketNumber();
        uint256 lastBucket = node.lastReportedBucket > 0 ? node.lastReportedBucket : node.firstBucket;
        uint256 missedBuckets = currentBucket > lastBucket ? currentBucket - lastBucket : 0;
        if (node.lastReportedBucket > 0 && missedBuckets > 0) {
            missedBuckets -= 1;
        }

        uint256 penalty = missedBuckets * INACTIVITY_PENALTY;
        if (penalty >= node.stakedAmount) return 0;
        return node.stakedAmount - penalty;
    }

    function getOutlierNodes(uint256 bucketNumber) public view returns (address[] memory) {
        BlockBucket storage bucket = blockBuckets[bucketNumber];
        uint256 len = bucket.reporters.length;
        if (len == 0 || bucket.medianPrice == 0) {
            return new address[](0);
        }

        address[] memory tempOutliers = new address[](len);
        uint256 count = 0;

        for (uint256 i = 0; i < len; i++) {
            if (_checkPriceDeviated(bucket.prices[i], bucket.medianPrice)) {
                tempOutliers[count] = bucket.reporters[i];
                count++;
            }
        }

        address[] memory outliers = new address[](count);
        for (uint256 i = 0; i < count; i++) {
            outliers[i] = tempOutliers[i];
        }

        return outliers;
    }

    function _removeNode(address nodeAddress, uint256 index) internal {
        if (index >= nodeAddresses.length) revert IndexOutOfBounds();
        if (nodeAddresses[index] != nodeAddress) revert NodeNotAtGivenIndex();

        uint256 lastIndex = nodeAddresses.length - 1;
        if (index != lastIndex) {
            nodeAddresses[index] = nodeAddresses[lastIndex];
        }
        nodeAddresses.pop();
    }

    function _checkPriceDeviated(uint256 reportedPrice, uint256 medianPrice) internal pure returns (bool) {
        if (medianPrice == 0) return false;
        uint256 diff = reportedPrice > medianPrice ? reportedPrice - medianPrice : medianPrice - reportedPrice;
        return (diff * 10_000) > (medianPrice * MAX_DEVIATION_BPS);
    }

    function getCurrentBucketNumber() public view returns (uint256) {
        return (block.number / BUCKET_WINDOW) + 1;
    }
}
