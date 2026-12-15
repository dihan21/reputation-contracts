// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ReputationManager} from "../contracts/ReputationManager.sol";

interface Vm {
    function prank(address msgSender) external;
    function roll(uint256 newBlockNumber) external;
    function expectRevert(bytes calldata revertData) external;
    function expectEmit(bool checkTopic1, bool checkTopic2, bool checkTopic3, bool checkData) external;
}

contract ReputationManagerEquivocationTest {
    Vm private constant vm =
        Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    ReputationManager private manager;

    address private constant VALIDATOR_1 = address(0x1001);
    address private constant VALIDATOR_2 = address(0x1002);
    address private constant VALIDATOR_3 = address(0x1003);
    address private constant NON_VALIDATOR = address(0x9999);

    bytes private constant PREPARE_A = hex"f846a001";
    bytes private constant PREPARE_B = hex"f846a002";
    bytes private constant FAKE_A = hex"deadbeef01";
    bytes private constant FAKE_B = hex"cafebabe02";

    event EquivocationEvidenceRecorded(
        bytes32 indexed evidenceId,
        address indexed validator,
        uint256 blockHeight,
        uint256 roundNumber,
        uint256 inclusionBlock,
        uint256 activationCycle,
        address indexed reporter
    );

    function setUp() public {
        manager = new ReputationManager();
        manager.registerValidator(VALIDATOR_1);
        manager.registerValidator(VALIDATOR_2);
        manager.registerValidator(VALIDATOR_3);
    }

    function testRecordValidEvidenceAndReadBack() public {
        vm.roll(10);
        bytes32 evidenceId = manager.computeEvidenceId(VALIDATOR_1, 9, 1, PREPARE_A, PREPARE_B);

        vm.expectEmit(true, true, true, true);
        emit EquivocationEvidenceRecorded(
            evidenceId, VALIDATOR_1, 9, 1, 10, 11, VALIDATOR_2
        );

        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, evidenceId, 9, 1, PREPARE_A, PREPARE_B
        );

        assert(manager.getEquivocationCount() == 1);
        assert(manager.getEquivocationEvidenceIdAt(0) == evidenceId);

        bytes32[] memory ids = manager.getValidatorEquivocationIds(VALIDATOR_1);
        assert(ids.length == 1);
        assert(ids[0] == evidenceId);

        (
            address validator,
            uint256 blockHeight,
            uint256 roundNumber,
            uint256 inclusionBlock,
            uint256 activationCycle,
            bytes memory firstPrepare,
            bytes memory secondPrepare,
            address reporter,
            bool evidenceExists
        ) = manager.getEquivocationEvidence(evidenceId);

        assert(evidenceExists);
        assert(validator == VALIDATOR_1);
        assert(blockHeight == 9);
        assert(roundNumber == 1);
        assert(inclusionBlock == 10);
        assert(activationCycle == 11);
        assert(keccak256(firstPrepare) == keccak256(PREPARE_A));
        assert(keccak256(secondPrepare) == keccak256(PREPARE_B));
        assert(reporter == VALIDATOR_2);
    }

    function testRejectDuplicateEvidenceByIdAndBySwappedPair() public {
        vm.roll(20);
        bytes32 evidenceId = manager.computeEvidenceId(VALIDATOR_1, 19, 0, PREPARE_A, PREPARE_B);
        bytes32 swappedId = manager.computeEvidenceId(VALIDATOR_1, 19, 0, PREPARE_B, PREPARE_A);
        assert(evidenceId == swappedId);

        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, evidenceId, 19, 0, PREPARE_A, PREPARE_B
        );

        // Same evidenceId rejected
        vm.expectRevert(bytes("Duplicate evidence"));
        vm.prank(VALIDATOR_3);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, evidenceId, 19, 0, PREPARE_A, PREPARE_B
        );

        // Swapped PREPARE pair produces identical canonical ID and is rejected as duplicate
        vm.expectRevert(bytes("Duplicate evidence"));
        vm.prank(VALIDATOR_3);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, swappedId, 19, 0, PREPARE_B, PREPARE_A
        );

        assert(manager.getEquivocationCount() == 1);
    }

    function testActivationCycleTwoCycleExclusionAndAutomaticExpiry() public {
        vm.roll(42);
        bytes32 evidenceId = manager.computeEvidenceId(VALIDATOR_1, 41, 2, PREPARE_A, PREPARE_B);

        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, evidenceId, 41, 2, PREPARE_A, PREPARE_B
        );

        // Inclusion block 42 -> activationCycle = 43, excluded for cycles 43 and 44
        assert(!manager.isValidatorExcluded(VALIDATOR_1, 42));
        assert(manager.isValidatorExcluded(VALIDATOR_1, 43));
        assert(manager.isValidatorExcluded(VALIDATOR_1, 44));

        (bool excluded, uint256 activationCycle, uint256 expiryCycle) =
            manager.getExclusionWindow(VALIDATOR_1, 43);
        assert(excluded);
        assert(activationCycle == 43);
        assert(expiryCycle == 45);

        // Automatic expiry at cycle 45 and beyond
        assert(!manager.isValidatorExcluded(VALIDATOR_1, 45));
        assert(!manager.isValidatorExcluded(VALIDATOR_1, 46));
    }

    function testNormalValidatorsRemainEligibleAndReputationPreserved() public {
        vm.roll(50);
        bytes32 evidenceId = manager.computeEvidenceId(VALIDATOR_1, 49, 0, PREPARE_A, PREPARE_B);

        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, evidenceId, 49, 0, PREPARE_A, PREPARE_B
        );

        assert(manager.isValidatorExcluded(VALIDATOR_1, 51));
        assert(!manager.isValidatorExcluded(VALIDATOR_2, 51));
        assert(!manager.isValidatorExcluded(VALIDATOR_3, 51));

        // Existing active validator list and participation recording remain intact
        address[] memory active = manager.getActiveValidators();
        assert(active.length == 3);

        address[] memory online = new address[](2);
        online[0] = VALIDATOR_2;
        online[1] = VALIDATOR_3;
        address[] memory selected = new address[](2);
        selected[0] = VALIDATOR_2;
        selected[1] = VALIDATOR_3;
        address[] memory empty = new address[](0);

        vm.prank(VALIDATOR_2);
        manager.recordFinalizedBlock(50, online, selected, selected, empty);

        (uint256 observed, uint256 onlineBlocks, , uint256 successfulVotes, , , , , bool isActive) =
            manager.getValidatorStats(VALIDATOR_2);
        assert(observed == 1);
        assert(onlineBlocks == 1);
        assert(successfulVotes == 1);
        assert(isActive);
    }

    function testRejectInvalidInputs() public {
        vm.roll(60);
        bytes32 validId = manager.computeEvidenceId(VALIDATOR_1, 59, 0, PREPARE_A, PREPARE_B);

        // Non-active caller
        vm.expectRevert(bytes("Caller not active validator"));
        vm.prank(NON_VALIDATOR);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, validId, 59, 0, PREPARE_A, PREPARE_B
        );

        // Zero validator address
        vm.expectRevert(bytes("Invalid validator"));
        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            address(0), validId, 59, 0, PREPARE_A, PREPARE_B
        );

        // Unknown validator
        vm.expectRevert(bytes("Unknown validator"));
        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            NON_VALIDATOR, validId, 59, 0, PREPARE_A, PREPARE_B
        );

        // Zero evidenceId
        vm.expectRevert(bytes("Invalid evidence ID"));
        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, bytes32(0), 59, 0, PREPARE_A, PREPARE_B
        );

        // Future block height rejected
        vm.expectRevert(bytes("Invalid or future block height"));
        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, validId, 61, 0, PREPARE_A, PREPARE_B
        );

        // Zero block height rejected
        vm.expectRevert(bytes("Invalid or future block height"));
        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, validId, 0, 0, PREPARE_A, PREPARE_B
        );

        // Empty PREPARE bytes
        vm.expectRevert(bytes("Empty PREPARE evidence"));
        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, validId, 59, 0, bytes(""), PREPARE_B
        );

        // Identical PREPARE messages
        vm.expectRevert(bytes("Identical PREPARE messages"));
        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, validId, 59, 0, PREPARE_A, PREPARE_A
        );

        // Caller-supplied incorrect evidenceId rejected
        vm.expectRevert(bytes("Evidence ID mismatch"));
        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, keccak256("wrong-id"), 59, 0, PREPARE_A, PREPARE_B
        );
    }

    function testFabricatedEvidenceCannotSquatOnGenuineEvidenceIdOrBlockGenuineRecord() public {
        vm.roll(70);
        bytes32 genuineId = manager.computeEvidenceId(VALIDATOR_1, 69, 0, PREPARE_A, PREPARE_B);
        bytes32 fakeId = manager.computeEvidenceId(VALIDATOR_1, 69, 0, FAKE_A, FAKE_B);
        assert(genuineId != fakeId);

        // 1. Malicious validator attempts to front-run genuineId using fabricated bytes -> REVERTS
        vm.expectRevert(bytes("Evidence ID mismatch"));
        vm.prank(VALIDATOR_1);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, genuineId, 69, 0, FAKE_A, FAKE_B
        );

        // 2. Malicious validator submits fabricated bytes with its own fakeId -> accepted on-chain
        //    (to be rejected off-chain by Besu), but MUST NOT block genuine evidence for same (validator, 69, 0)
        vm.prank(VALIDATOR_1);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, fakeId, 69, 0, FAKE_A, FAKE_B
        );

        // 3. Honest validator submits genuine evidence for the same (VALIDATOR_1, 69, 0) -> SUCCEEDS
        vm.prank(VALIDATOR_2);
        manager.recordEquivocationEvidence(
            VALIDATOR_1, genuineId, 69, 0, PREPARE_A, PREPARE_B
        );

        assert(manager.getEquivocationCount() == 2);
        (, , , , , bytes memory firstStored, bytes memory secondStored, address reporter, bool existsFlag) =
            manager.getEquivocationEvidence(genuineId);
        assert(existsFlag);
        assert(reporter == VALIDATOR_2);
        assert(keccak256(firstStored) == keccak256(PREPARE_A));
        assert(keccak256(secondStored) == keccak256(PREPARE_B));
    }
}
