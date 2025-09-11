// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IProjectVerificationOracle {
    function isVerified(uint256 projectId) external view returns (bool);
}

contract MultiSigVerificationOracle is IProjectVerificationOracle {
    address[] public signers;           // trusted verification authorities
    uint256 public threshold;           // min approvals required
    mapping(uint256 => bool) public verifiedProjects;
    mapping(uint256 => mapping(address => bool)) public approvals; 
    mapping(uint256 => uint256) public approvalCount;

    event ProjectProposed(uint256 indexed projectId, address indexed proposer);
    event ProjectApproved(uint256 indexed projectId, address indexed signer);
    event ProjectVerified(uint256 indexed projectId);

    modifier onlySigner() {
        bool isSigner = false;
        for (uint256 i = 0; i < signers.length; i++) {
            if (signers[i] == msg.sender) {
                isSigner = true;
                break;
            }
        }
        require(isSigner, "Not an authorized signer");
        _;
    }

    constructor(address[] memory _signers, uint256 _threshold) {
        require(_signers.length > 0, "Need at least one signer");
        require(_threshold > 0 && _threshold <= _signers.length, "Invalid threshold");
        signers = _signers;
        threshold = _threshold;
    }

    /// @notice Propose a project (optional step, just logs intent)
    function proposeProject(uint256 projectId) external onlySigner {
        emit ProjectProposed(projectId, msg.sender);
    }

    /// @notice Approve a project for verification
    function approveProject(uint256 projectId) external onlySigner {
        require(!verifiedProjects[projectId], "Already verified");
        require(!approvals[projectId][msg.sender], "Already approved");

        approvals[projectId][msg.sender] = true;
        approvalCount[projectId] += 1;

        emit ProjectApproved(projectId, msg.sender);

        // If enough approvals → mark as verified
        if (approvalCount[projectId] >= threshold) {
            verifiedProjects[projectId] = true;
            emit ProjectVerified(projectId);
        }
    }

    function isVerified(uint256 projectId) external view override returns (bool) {
        return verifiedProjects[projectId];
    }
}
