// SPDX-License-Identifier: MIT
pragma solidity ^0.8.21;

import "@openzeppelin/contracts/token/ERC1155/ERC1155.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

contract CarbonCreditDEX is ERC1155, Ownable {
    struct Project {
        string name;
        string projectType;
        string location;
        uint256 totalCredits;
        uint256 mintedCredits;
        bool exists;
    }

    struct Credit {
        uint256 projectId;
        string registryId; // Verified registry ID
        bool retired;
    }

    struct Listing {
        uint256 creditId;
        address seller;
        uint256 price; // in wei
        bool active;
    }

    uint256 public nextProjectId = 1;
    uint256 public nextCreditId = 1;
    uint256 public nextListingId = 1;

    mapping(uint256 => Project) public projects;
    mapping(uint256 => Credit) public credits;
    mapping(uint256 => Listing) public listings;
    mapping(uint256 => uint256[]) public projectCredits;

    // Events
    event ProjectCreated(uint256 indexed projectId, string name, uint256 totalCredits);
    event CreditMinted(uint256 indexed creditId, uint256 indexed projectId, string registryId);
    event CreditRetired(uint256 indexed creditId, uint256 indexed projectId);
    event CreditListed(uint256 indexed listingId, uint256 indexed creditId, uint256 price, address seller);
    event CreditSold(uint256 indexed listingId, uint256 indexed creditId, address buyer, uint256 price);
    event ListingCancelled(uint256 indexed listingId);

    constructor(string memory uri_) ERC1155(uri_) {}

    /*** Project Management ***/
    function createProject(
        string memory name,
        string memory projectType,
        string memory location,
        uint256 totalCredits
    ) external onlyOwner returns (uint256) {
        require(totalCredits > 0, "Total credits must be positive");

        uint256 projectId = nextProjectId++;
        projects[projectId] = Project({
            name: name,
            projectType: projectType,
            location: location,
            totalCredits: totalCredits,
            mintedCredits: 0,
            exists: true
        });

        emit ProjectCreated(projectId, name, totalCredits);
        return projectId;
    }

    /*** Batch Minting Verified Credits ***/
    function mintCreditsBatch(uint256 projectId, string[] memory registryIds, address to) external onlyOwner {
        Project storage proj = projects[projectId];
        require(proj.exists, "Project does not exist");
        require(proj.mintedCredits + registryIds.length <= proj.totalCredits, "Exceeds total credits");

        for (uint256 i = 0; i < registryIds.length; i++) {
            uint256 creditId = nextCreditId++;
            credits[creditId] = Credit({
                projectId: projectId,
                registryId: registryIds[i],
                retired: false
            });

            proj.mintedCredits += 1;
            _mint(to, creditId, 1, "");

            // Track the minted credit ID for this project
            projectCredits[projectId].push(creditId);

            emit CreditMinted(creditId, projectId, registryIds[i]);
        }
    }

    // Getter function to fetch all credits for a project
    function getProjectCredits(uint256 projectId) external view returns (uint256[] memory) {
        return projectCredits[projectId];
    }

    /*** Retire Credit ***/
    function retireCredit(uint256 creditId) external {
        require(balanceOf(msg.sender, creditId) > 0, "You don't own this credit");
        Credit storage cred = credits[creditId];
        require(!cred.retired, "Credit already retired");

        cred.retired = true;
        _burn(msg.sender, creditId, 1);

        emit CreditRetired(creditId, cred.projectId);
    }

    /*** Marketplace Functions ***/
    function listCredit(uint256 creditId, uint256 price) external {
        require(balanceOf(msg.sender, creditId) > 0, "You don't own this credit");
        require(!credits[creditId].retired, "Cannot list retired credit");
        require(price > 0, "Price must be positive");

        uint256 listingId = nextListingId++;
        listings[listingId] = Listing({
            creditId: creditId,
            seller: msg.sender,
            price: price,
            active: true
        });

        emit CreditListed(listingId, creditId, price, msg.sender);
    }

    function buyCredit(uint256 listingId) external payable {
        Listing storage listing = listings[listingId];
        require(listing.active, "Listing not active");
        require(msg.value >= listing.price, "Insufficient payment");

        listing.active = false;
        _safeTransferFrom(listing.seller, msg.sender, listing.creditId, 1, "");

        // Send payment to seller
        payable(listing.seller).transfer(listing.price);

        emit CreditSold(listingId, listing.creditId, msg.sender, listing.price);
    }

    function cancelListing(uint256 listingId) external {
        Listing storage listing = listings[listingId];
        require(listing.active, "Listing not active");
        require(listing.seller == msg.sender, "Not seller");

        listing.active = false;
        emit ListingCancelled(listingId);
    }

    /*** Override transfer to block retired credits ***/
    function safeTransferFrom(address from, address to, uint256 id, uint256 amount, bytes memory data) public virtual override {
        require(!credits[id].retired, "Cannot transfer retired credit");
        super.safeTransferFrom(from, to, id, amount, data);
    }
}
