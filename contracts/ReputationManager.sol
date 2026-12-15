// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

contract ReputationManager {
    address public owner;
    uint256 public constant EQUIVOCATION_EXCLUSION_CYCLES = 2;

    struct ValidatorStats {
        uint256 observedBlocks;
        uint256 onlineBlocks;

        uint256 participatedRounds;
        uint256 successfulVotes;
        uint256 unsuccessfulVotes;

        uint256 selectedRounds;
        uint256 consecutiveParticipation;
        uint256 lastParticipatedBlock;

        bool active;
    }

    struct EquivocationEvidence {
        bytes32 evidenceId;
        address validator;
        uint256 blockHeight;
        uint256 roundNumber;
        uint256 inclusionBlock;
        uint256 activationCycle;
        bytes firstPrepare;
        bytes secondPrepare;
        address reporter;
        bool exists;
    }

    mapping(address => ValidatorStats) private stats;
    address[] private validators;
    mapping(address => bool) private exists;

    mapping(bytes32 => EquivocationEvidence) private equivocationEvidences;
    bytes32[] private equivocationEvidenceIds;
    mapping(address => bytes32[]) private validatorEquivocationIds;
    mapping(bytes32 => bool) private recordedEvidencePairs;

    event ValidatorRegistered(address indexed validator);
    event ValidatorDeactivated(address indexed validator);

    event BlockObserved(address indexed validator, uint256 blockNumber);
    event OnlineRecorded(address indexed validator, uint256 blockNumber);
    event SelectionRecorded(address indexed validator, uint256 blockNumber);
    event SuccessfulVoteRecorded(address indexed validator, uint256 blockNumber);
    event UnsuccessfulVoteRecorded(address indexed validator, uint256 blockNumber);
    event EquivocationEvidenceRecorded(
        bytes32 indexed evidenceId,
        address indexed validator,
        uint256 blockHeight,
        uint256 roundNumber,
        uint256 inclusionBlock,
        uint256 activationCycle,
        address indexed reporter
    );

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    modifier onlyActiveValidator(address validator) {
        require(stats[validator].active, "Validator not active");
        _;
    }
    modifier onlyRegisteredActiveValidator() {
    require(stats[msg.sender].active, "Caller not active validator");
    _;
}

    constructor() {
        owner = msg.sender;
    }

    function registerValidator(address validator) external onlyOwner {
        require(validator != address(0), "Invalid validator");

        if (!exists[validator]) {
            validators.push(validator);
            exists[validator] = true;
        }

        stats[validator].active = true;

        emit ValidatorRegistered(validator);
    }

    function deactivateValidator(address validator)
        external
        onlyOwner
        onlyActiveValidator(validator)
    {
        stats[validator].active = false;
        emit ValidatorDeactivated(validator);
    }

    /*
        Call this after each finalized block.

        Meaning:
        - every active validator gets observedBlocks++
        - online/responsive validators get onlineBlocks++
        - selected committee validators get participatedRounds++
        - successful voters get successfulVotes++
        - unsuccessful voters get unsuccessfulVotes++
        - selected validators update consecutiveParticipation
    */
   function recordFinalizedBlock(
    uint256 blockNumber,
    address[] calldata onlineValidators,
    address[] calldata selectedValidators,
    address[] calldata successfulVoters,
    address[] calldata unsuccessfulVoters
) external onlyRegisteredActiveValidator {
        // 1. Every active validator was observed for this finalized block
        for (uint256 i = 0; i < validators.length; i++) {
            address validator = validators[i];

             if (stats[validator].active) {
        stats[validator].observedBlocks += 1;

        if (stats[validator].lastParticipatedBlock + 1 < blockNumber) {
            stats[validator].consecutiveParticipation = 0;
        }

        emit BlockObserved(validator, blockNumber);
    }
        }

        // 2. Validators that were online/responsive
        for (uint256 i = 0; i < onlineValidators.length; i++) {
            address validator = onlineValidators[i];
            require(stats[validator].active, "Online validator not active");

            stats[validator].onlineBlocks += 1;

            emit OnlineRecorded(validator, blockNumber);
        }

        // 3. Validators selected in committee
        for (uint256 i = 0; i < selectedValidators.length; i++) {
            address validator = selectedValidators[i];
            require(stats[validator].active, "Selected validator not active");

            stats[validator].selectedRounds += 1;
            stats[validator].participatedRounds += 1;

            if (stats[validator].lastParticipatedBlock + 1 == blockNumber) {
                stats[validator].consecutiveParticipation += 1;
            } else {
                stats[validator].consecutiveParticipation = 1;
            }

            stats[validator].lastParticipatedBlock = blockNumber;

            emit SelectionRecorded(validator, blockNumber);
        }

        // 4. Successful votes
        for (uint256 i = 0; i < successfulVoters.length; i++) {
            address validator = successfulVoters[i];
            require(stats[validator].active, "Successful voter not active");

            stats[validator].successfulVotes += 1;

            emit SuccessfulVoteRecorded(validator, blockNumber);
        }

        // 5. Unsuccessful votes
        for (uint256 i = 0; i < unsuccessfulVoters.length; i++) {
            address validator = unsuccessfulVoters[i];
            require(stats[validator].active, "Unsuccessful voter not active");

            stats[validator].unsuccessfulVotes += 1;

            emit UnsuccessfulVoteRecorded(validator, blockNumber);
        }
    }

    function getValidatorStats(address validator)
        external
        view
        returns (
            uint256 observedBlocks,
            uint256 onlineBlocks,
            uint256 participatedRounds,
            uint256 successfulVotes,
            uint256 unsuccessfulVotes,
            uint256 selectedRounds,
            uint256 consecutiveParticipation,
            uint256 lastParticipatedBlock,
            bool active
        )
    {
        ValidatorStats memory v = stats[validator];

        return (
            v.observedBlocks,
            v.onlineBlocks,
            v.participatedRounds,
            v.successfulVotes,
            v.unsuccessfulVotes,
            v.selectedRounds,
            v.consecutiveParticipation,
            v.lastParticipatedBlock,
            v.active
        );
    }

  

   

    function getActiveValidators() external view returns (address[] memory) {
        uint256 activeCount = 0;

        for (uint256 i = 0; i < validators.length; i++) {
            if (stats[validators[i]].active) {
                activeCount++;
            }
        }

        address[] memory activeValidators = new address[](activeCount);
        uint256 index = 0;

        for (uint256 i = 0; i < validators.length; i++) {
            if (stats[validators[i]].active) {
                activeValidators[index] = validators[i];
                index++;
            }
        }

        return activeValidators;
    }

    function computeEvidenceId(
        address validator,
        uint256 blockHeight,
        uint256 roundNumber,
        bytes calldata firstPrepare,
        bytes calldata secondPrepare
    ) public pure returns (bytes32) {
        require(blockHeight <= type(uint64).max && roundNumber <= type(uint64).max, "Height or round overflow");
        bytes32 firstHash = keccak256(firstPrepare);
        bytes32 secondHash = keccak256(secondPrepare);
        (bytes32 canonicalFirstHash, bytes32 canonicalSecondHash) =
            _isLexicographicallyLessOrEqual(firstPrepare, secondPrepare)
                ? (firstHash, secondHash)
                : (secondHash, firstHash);
        return keccak256(
            abi.encodePacked(
                validator,
                uint64(blockHeight),
                uint64(roundNumber),
                canonicalFirstHash,
                canonicalSecondHash
            )
        );
    }

    function _isLexicographicallyLessOrEqual(
        bytes calldata a,
        bytes calldata b
    ) internal pure returns (bool) {
        uint256 minLen = a.length < b.length ? a.length : b.length;
        for (uint256 i = 0; i < minLen; i++) {
            if (a[i] != b[i]) {
                return a[i] < b[i];
            }
        }
        return a.length <= b.length;
    }

    function recordEquivocationEvidence(
        address validator,
        bytes32 evidenceId,
        uint256 blockHeight,
        uint256 roundNumber,
        bytes calldata firstPrepare,
        bytes calldata secondPrepare
    ) external onlyRegisteredActiveValidator {
        require(validator != address(0), "Invalid validator");
        require(exists[validator], "Unknown validator");
        require(evidenceId != bytes32(0), "Invalid evidence ID");
        require(blockHeight > 0 && blockHeight <= block.number, "Invalid or future block height");
        require(blockHeight <= type(uint64).max && roundNumber <= type(uint64).max, "Height or round overflow");
        require(firstPrepare.length > 0 && secondPrepare.length > 0, "Empty PREPARE evidence");

        bytes32 firstHash = keccak256(firstPrepare);
        bytes32 secondHash = keccak256(secondPrepare);
        require(firstHash != secondHash, "Identical PREPARE messages");

        bytes32 expectedEvidenceId = computeEvidenceId(
            validator, blockHeight, roundNumber, firstPrepare, secondPrepare
        );
        require(evidenceId == expectedEvidenceId, "Evidence ID mismatch");
        require(!equivocationEvidences[evidenceId].exists, "Duplicate evidence");

        bytes32 pairKey = firstHash < secondHash
            ? keccak256(abi.encodePacked(validator, blockHeight, roundNumber, firstHash, secondHash))
            : keccak256(abi.encodePacked(validator, blockHeight, roundNumber, secondHash, firstHash));
        require(!recordedEvidencePairs[pairKey], "Duplicate evidence");

        uint256 inclusionBlock = block.number;
        uint256 activationCycle = inclusionBlock + 1;

        equivocationEvidences[evidenceId] = EquivocationEvidence({
            evidenceId: evidenceId,
            validator: validator,
            blockHeight: blockHeight,
            roundNumber: roundNumber,
            inclusionBlock: inclusionBlock,
            activationCycle: activationCycle,
            firstPrepare: firstPrepare,
            secondPrepare: secondPrepare,
            reporter: msg.sender,
            exists: true
        });
        equivocationEvidenceIds.push(evidenceId);
        validatorEquivocationIds[validator].push(evidenceId);
        recordedEvidencePairs[pairKey] = true;

        emit EquivocationEvidenceRecorded(
            evidenceId,
            validator,
            blockHeight,
            roundNumber,
            inclusionBlock,
            activationCycle,
            msg.sender
        );
    }

    function getEquivocationCount() external view returns (uint256) {
        return equivocationEvidenceIds.length;
    }

    function getEquivocationEvidenceIdAt(uint256 index) external view returns (bytes32) {
        require(index < equivocationEvidenceIds.length, "Index out of bounds");
        return equivocationEvidenceIds[index];
    }

    function getValidatorEquivocationIds(address validator) external view returns (bytes32[] memory) {
        return validatorEquivocationIds[validator];
    }

    function getEquivocationEvidence(bytes32 evidenceId)
        external
        view
        returns (
            address validator,
            uint256 blockHeight,
            uint256 roundNumber,
            uint256 inclusionBlock,
            uint256 activationCycle,
            bytes memory firstPrepare,
            bytes memory secondPrepare,
            address reporter,
            bool evidenceExists
        )
    {
        EquivocationEvidence storage ev = equivocationEvidences[evidenceId];
        return (
            ev.validator,
            ev.blockHeight,
            ev.roundNumber,
            ev.inclusionBlock,
            ev.activationCycle,
            ev.firstPrepare,
            ev.secondPrepare,
            ev.reporter,
            ev.exists
        );
    }

    function isValidatorExcluded(address validator, uint256 selectionCycle)
        public
        view
        returns (bool)
    {
        bytes32[] storage ids = validatorEquivocationIds[validator];
        for (uint256 i = 0; i < ids.length; i++) {
            EquivocationEvidence storage ev = equivocationEvidences[ids[i]];
            if (selectionCycle >= ev.activationCycle
                && selectionCycle < ev.activationCycle + EQUIVOCATION_EXCLUSION_CYCLES) {
                return true;
            }
        }
        return false;
    }

    function getExclusionWindow(address validator, uint256 selectionCycle)
        external
        view
        returns (
            bool excluded,
            uint256 activationCycle,
            uint256 expiryCycle
        )
    {
        bytes32[] storage ids = validatorEquivocationIds[validator];
        for (uint256 i = 0; i < ids.length; i++) {
            EquivocationEvidence storage ev = equivocationEvidences[ids[i]];
            uint256 endCycle = ev.activationCycle + EQUIVOCATION_EXCLUSION_CYCLES;
            if (selectionCycle >= ev.activationCycle && selectionCycle < endCycle) {
                return (true, ev.activationCycle, endCycle);
            }
        }
        return (false, 0, 0);
    }
}