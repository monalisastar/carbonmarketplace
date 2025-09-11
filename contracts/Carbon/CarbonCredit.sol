// SPDX-License-Identifier: MIT
pragma solidity ^0.8.21;

import "@openzeppelin/contracts/token/ERC1155/ERC1155.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title CarbonCreditDEX
/// @notice ERC1155-based marketplace for unique carbon credits (1 unit each).
/// Added: per-listing expiry, seller price updates, indexed events, pagination helpers, moderation hooks.
contract CarbonCreditDEX is ERC1155, Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ---------- Structs ----------
    struct Project {
        string name;
        string projectType;
        string location;
        uint256 totalCredits;     // planned supply
        uint256 mintedCredits;    // actually minted so far
        uint256 retiredCredits;   // burned/retired count
        bool exists;
    }

    struct Credit {
        uint256 projectId;
        string registryId; // Verified registry ID (e.g., Verra, Gold Standard)
        bool retired;
        bool exists;
    }

    // Batch listing of unique ERC1155 credit IDs (per-unit price, partial fills allowed)
    struct Listing {
        uint256 projectId;
        uint256[] creditIds;      // array of credit IDs (immutable order)
        uint256 start;            // index of next available credit (FIFO)
        address seller;           // depositor/seller
        uint256 pricePerUnit;     // in settlement token units (wei for ETH)
        uint256 expiry;           // unix timestamp; 0 => no expiry
        bool active;
    }

    // Buy order (bid) for a project at a per-unit price, escrowed ETH or ERC20
    struct Bid {
        uint256 projectId;
        address bidder;
        uint256 pricePerUnit;     // in settlement token units
        uint256 quantity;         // desired units
        uint256 filled;           // filled units
        bool active;
    }

    // ---------- State ----------
    uint256 public nextProjectId = 1;
    uint256 public nextCreditId = 1;

    uint256 public nextListingId = 1;
    uint256 public nextBidId = 1;

    mapping(uint256 => Project) public projects;
    mapping(uint256 => Credit) public credits;

    // projectId => array of its creditIds (for discovery)
    mapping(uint256 => uint256[]) public projectCredits;

    // Marketplace
    mapping(uint256 => Listing) public listings; // listingId => Listing
    mapping(uint256 => Bid) public bids;         // bidId => Bid

    // Per-project listing index for easier lookup
    mapping(uint256 => uint256[]) public projectListings; // projectId => listingIds[]

    // Deposits and bookkeeping
    mapping(uint256 => bool) public deposited; // creditId => true if held by contract
    mapping(uint256 => address) public depositorOf; // creditId => original depositor address (seller)
    mapping(uint256 => uint256) public listedIn; // creditId => listingId (0 if not listed)

    // Pull payments
    mapping(address => uint256) public pendingWithdrawals; // address => amount (ETH or ERC20 units)

    // Fees & settlement
    uint256 public platformFeeBps = 100; // 100 bps = 1% default
    address public feeRecipient;
    address public settlementToken; // zero address => ETH, otherwise ERC20 token address

    // Moderation: verified projects only can be listed
    mapping(uint256 => bool) public verifiedProject;

    // ---------- Events ----------
    event ProjectCreated(uint256 indexed projectId, string name, uint256 totalCredits);
    event ProjectVerified(uint256 indexed projectId, bool verified);

    event CreditMinted(uint256 indexed creditId, uint256 indexed projectId, string registryId);
    event CreditRetired(uint256 indexed creditId, uint256 indexed projectId);

    event Deposited(address indexed owner, uint256 indexed creditId);
    event WithdrawnDeposit(address indexed owner, uint256 indexed creditId);

    event ListingCreated(uint256 indexed listingId, uint256 indexed projectId, address indexed seller, uint256 pricePerUnit, uint256 initialSize, uint256 expiry);
    event ListingFilled(uint256 indexed listingId, uint256 indexed projectId, address indexed buyer, uint256[] creditIds, uint256 totalPaid);
    event ListingCancelled(uint256 indexed listingId);
    event ListingWithdrawn(uint256 indexed listingId); // when remaining credits returned to seller

    event ListingPriceUpdated(uint256 indexed listingId, uint256 oldPrice, uint256 newPrice);
    event ListingExpiryExtended(uint256 indexed listingId, uint256 oldExpiry, uint256 newExpiry);
    event ListingSizeChanged(uint256 indexed listingId, uint256 newSize); // useful for indexers

    event CreditSold(uint256 indexed listingId, uint256 indexed creditId, address indexed buyer, uint256 pricePerUnit);

    event BidPlaced(uint256 indexed bidId, uint256 indexed projectId, address indexed bidder, uint256 pricePerUnit, uint256 quantity, uint256 totalEscrowed);
    event BidFilled(uint256 indexed bidId, uint256 indexed projectId, address seller, uint256[] creditIds, uint256 totalPaid);
    event BidCancelled(uint256 indexed bidId, uint256 remainingRefund);

    event PlatformFeeUpdated(uint256 newFeeBps);
    event FeeRecipientUpdated(address newRecipient);
    event SettlementTokenUpdated(address newSettlementToken);

    // ---------- Constructor ----------
    constructor(string memory uri_) ERC1155(uri_) {
        feeRecipient = owner();
        settlementToken = address(0); // default to ETH
    }

    // ---------- Owner configuration ----------
    function setPlatformFeeBps(uint256 bps) external onlyOwner {
        require(bps <= 2000, "Fee too high"); // cap at 20% for safety
        platformFeeBps = bps;
        emit PlatformFeeUpdated(bps);
    }

    function setFeeRecipient(address recipient) external onlyOwner {
        require(recipient != address(0), "Zero recipient");
        feeRecipient = recipient;
        emit FeeRecipientUpdated(recipient);
    }

    /// @notice Set settlement token: zero address => ETH, otherwise ERC20 token address
    function setSettlementToken(address token) external onlyOwner {
        settlementToken = token;
        emit SettlementTokenUpdated(token);
    }

    /// @notice Mark a project as verified/unverified (owner only)
    function setProjectVerified(uint256 projectId, bool verified) external onlyOwner {
        require(projects[projectId].exists, "Project not found");
        verifiedProject[projectId] = verified;
        emit ProjectVerified(projectId, verified);
    }

    // ---------- Project management ----------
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
            retiredCredits: 0,
            exists: true
        });

        emit ProjectCreated(projectId, name, totalCredits);
        return projectId;
    }

    // ---------- Minting ----------
    /** @dev Batch-mint unique credits (1 unit each) with verified registry IDs */
    function mintCreditsBatch(
        uint256 projectId,
        string[] memory registryIds,
        address to
    ) external onlyOwner {
        Project storage proj = projects[projectId];
        require(proj.exists, "Project does not exist");
        require(registryIds.length > 0, "No registry ids");
        require(
            proj.mintedCredits + registryIds.length <= proj.totalCredits,
            "Exceeds total credits"
        );

        for (uint256 i = 0; i < registryIds.length; i++) {
            uint256 creditId = nextCreditId++;
            credits[creditId] = Credit({
                projectId: projectId,
                registryId: registryIds[i],
                retired: false,
                exists: true
            });

            proj.mintedCredits += 1;
            _mint(to, creditId, 1, "");

            projectCredits[projectId].push(creditId);
            emit CreditMinted(creditId, projectId, registryIds[i]);
        }
    }

    function getProjectCredits(uint256 projectId) external view returns (uint256[] memory) {
        return projectCredits[projectId];
    }

    // ---------- Retirement ----------
    function retireCredit(uint256 creditId) external nonReentrant {
        require(balanceOf(msg.sender, creditId) > 0, "Not owner");
        Credit storage cred = credits[creditId];
        require(cred.exists, "Credit not found");
        require(!cred.retired, "Already retired");

        cred.retired = true;
        _burn(msg.sender, creditId, 1);

        // Track retired count at project level
        Project storage proj = projects[cred.projectId];
        if (proj.exists) {
            proj.retiredCredits += 1;
        }

        emit CreditRetired(creditId, cred.projectId);
    }

    // ---------- Deposits (escrow) ----------
    /// @notice Deposit credits into contract for listing or fulfilling bids. Caller must `setApprovalForAll(contract, true)` beforehand.
    function depositCredits(uint256[] calldata creditIds) external nonReentrant {
        require(creditIds.length > 0, "Empty list");
        uint256 len = creditIds.length;
        for (uint256 i = 0; i < len; i++) {
            uint256 cid = creditIds[i];
            require(credits[cid].exists, "Credit unknown");
            require(!credits[cid].retired, "Retired credit");
            require(!deposited[cid], "Already deposited");

            // Transfer the token into this contract (uses public safeTransferFrom override)
            safeTransferFrom(msg.sender, address(this), cid, 1, "");
            deposited[cid] = true;
            depositorOf[cid] = msg.sender;

            emit Deposited(msg.sender, cid);
        }
    }

    /// @notice Withdraw previously deposited credits that are not currently listed.
    function withdrawDepositedCredits(uint256[] calldata creditIds) external nonReentrant {
        require(creditIds.length > 0, "Empty list");
        uint256 len = creditIds.length;
        for (uint256 i = 0; i < len; i++) {
            uint256 cid = creditIds[i];
            require(deposited[cid], "Not deposited");
            require(depositorOf[cid] == msg.sender, "Not depositor");
            require(listedIn[cid] == 0, "Currently listed");

            deposited[cid] = false;
            depositorOf[cid] = address(0);

            // Transfer token back to depositor
            _safeTransferFrom(address(this), msg.sender, cid, 1, "");
            emit WithdrawnDeposit(msg.sender, cid);
        }
    }

    // ---------- Listings ----------
    /// @notice Create a listing from credits that are already deposited into this contract
    /// @param creditIds - must all belong to same project and be deposited by msg.sender
    /// @param pricePerUnit - price per credit
    /// @param expiry - unix timestamp; 0 => no expiry
    function listDepositedCredits(
        uint256[] calldata creditIds,
        uint256 pricePerUnit,
        uint256 expiry
    ) external nonReentrant returns (uint256 listingId) {
        require(creditIds.length > 0, "Empty list");
        require(pricePerUnit > 0, "Price must be positive");

        // Validate ownership (depositor) and project consistency
        require(credits[creditIds[0]].exists, "Credit not found");
        uint256 projectId = credits[creditIds[0]].projectId;

        // moderation: only verified projects allowed to be listed
        require(verifiedProject[projectId], "Project not verified");

        uint256 len = creditIds.length;
        for (uint256 i = 0; i < len; i++) {
            uint256 cid = creditIds[i];
            require(deposited[cid], "Credit not deposited");
            require(depositorOf[cid] == msg.sender, "Not depositor");
            require(listedIn[cid] == 0, "Already listed");
            Credit storage c = credits[cid];
            require(!c.retired, "Cannot list retired credit");
            require(c.projectId == projectId, "Mixed project credits");
        }

        // expiry must be in future if non-zero
        if (expiry != 0) require(expiry > block.timestamp, "Expiry must be future");

        listingId = nextListingId++;

        // Copy calldata array into memory before assigning to storage struct (data-location safe)
        uint256[] memory ids = creditIds;

        listings[listingId] = Listing({
            projectId: projectId,
            creditIds: ids,
            start: 0,
            seller: msg.sender,
            pricePerUnit: pricePerUnit,
            expiry: expiry,
            active: true
        });

        // mark listedIn for each credit & register listing to project
        for (uint256 i = 0; i < len; i++) {
            listedIn[creditIds[i]] = listingId;
        }
        projectListings[projectId].push(listingId);

        emit ListingCreated(listingId, projectId, msg.sender, pricePerUnit, len, expiry);
    }

    /// @notice Buy a specific quantity from a batch listing.
    /// Supports ETH (if settlementToken == address(0)) or ERC20 settlement.
    function buyFromListing(
        uint256 listingId,
        uint256 quantity
    ) external payable nonReentrant {
        Listing storage lst = listings[listingId];
        require(lst.active, "Listing inactive");
        require(quantity > 0, "Quantity zero");

        // expiry check
        if (lst.expiry != 0) require(block.timestamp <= lst.expiry, "Listing expired");

        uint256 available = lst.creditIds.length > lst.start ? lst.creditIds.length - lst.start : 0;
        require(quantity <= available, "Not enough supply");

        uint256 totalPrice = lst.pricePerUnit * quantity;

        // collect payment depending on settlement token
        if (settlementToken == address(0)) {
            // ETH
            require(msg.value >= totalPrice, "Insufficient ETH sent");
        } else {
            // ERC20: buyer must have approved contract
            IERC20 token = IERC20(settlementToken);
            token.safeTransferFrom(msg.sender, address(this), totalPrice);
        }

        // determine fee and seller proceeds (pull payments)
        uint256 fee = (totalPrice * platformFeeBps) / 10000;
        uint256 sellerAmount = totalPrice - fee;

        // Transfer credits FIFO using start cursor (from contract to buyer)
        uint256[] memory soldIds = new uint256[](quantity);
        for (uint256 i = 0; i < quantity; i++) {
            uint256 index = lst.start + i;
            uint256 creditId = lst.creditIds[index];

            // mark as no longer deposited & listed
            deposited[creditId] = false;
            depositorOf[creditId] = address(0);
            listedIn[creditId] = 0;

            // transfer the token out of contract to buyer
            _safeTransferFrom(address(this), msg.sender, creditId, 1, "");

            soldIds[i] = creditId;

            emit CreditSold(listingId, creditId, msg.sender, lst.pricePerUnit);
        }

        // advance start
        lst.start += quantity;

        // emit size change for indexers
        uint256 remainingAfter = lst.creditIds.length > lst.start ? lst.creditIds.length - lst.start : 0;
        emit ListingSizeChanged(listingId, remainingAfter);

        // Deactivate listing if fully sold
        if (lst.start >= lst.creditIds.length) {
            lst.active = false;
            emit ListingWithdrawn(listingId);
        }

        // allocate pending withdrawals (pull pattern)
        pendingWithdrawals[lst.seller] += sellerAmount;
        pendingWithdrawals[feeRecipient] += fee;

        // Refund any excess ETH to buyer if ETH path
        if (settlementToken == address(0)) {
            uint256 refund = msg.value - totalPrice;
            if (refund > 0) {
                (bool okRefund, ) = payable(msg.sender).call{value: refund}("");
                require(okRefund, "Refund failed");
            }
        }

        emit ListingFilled(listingId, lst.projectId, msg.sender, soldIds, totalPrice);
    }

    /// @notice Seller cancels a listing and returns remaining credits to seller (if any)
    function cancelListing(uint256 listingId) external nonReentrant {
        Listing storage lst = listings[listingId];
        require(lst.active, "Listing inactive");
        require(lst.seller == msg.sender, "Not seller");

        // return remaining credits from start..end
        uint256 remaining = lst.creditIds.length > lst.start ? lst.creditIds.length - lst.start : 0;
        for (uint256 i = 0; i < remaining; i++) {
            uint256 index = lst.start + i;
            uint256 cid = lst.creditIds[index];

            // clear listedIn and deposited flag
            listedIn[cid] = 0;
            deposited[cid] = false;
            depositorOf[cid] = address(0);

            // transfer the token back to seller
            _safeTransferFrom(address(this), msg.sender, cid, 1, "");
            emit WithdrawnDeposit(msg.sender, cid);
        }

        lst.active = false;
        emit ListingSizeChanged(listingId, 0);
        emit ListingCancelled(listingId);
    }

    /// @notice Update the listing price — only seller may call
    function updateListingPrice(uint256 listingId, uint256 newPrice) external nonReentrant {
        Listing storage lst = listings[listingId];
        require(lst.active, "Listing inactive");
        require(lst.seller == msg.sender, "Not seller");
        require(newPrice > 0, "Price must be positive");

        uint256 oldPrice = lst.pricePerUnit;
        lst.pricePerUnit = newPrice;

        emit ListingPriceUpdated(listingId, oldPrice, newPrice);
    }

    /// @notice Extend listing expiry (seller only). `newExpiry` must be > old expiry.
    /// Use `0` for no expiry? This implementation requires newExpiry > block.timestamp.
    function extendListingExpiry(uint256 listingId, uint256 newExpiry) external nonReentrant {
        Listing storage lst = listings[listingId];
        require(lst.active, "Listing inactive");
        require(lst.seller == msg.sender, "Not seller");
        require(newExpiry > block.timestamp, "Expiry must be future");
        require(newExpiry > lst.expiry, "Must be greater than current expiry");

        uint256 oldExpiry = lst.expiry;
        lst.expiry = newExpiry;

        emit ListingExpiryExtended(listingId, oldExpiry, newExpiry);
    }

    // ---------- Bids (Buy Orders) ----------
    /// @notice Place a bid (buy order) for any credits from a project, at pricePerUnit.
    /// For ERC20 settlement, bidder must `approve` this contract for the total before calling.
    function placeBid(
        uint256 projectId,
        uint256 pricePerUnit,
        uint256 quantity
    ) external payable nonReentrant returns (uint256 bidId) {
        require(projects[projectId].exists, "Project not found");
        require(pricePerUnit > 0, "Price must be positive");
        require(quantity > 0, "Quantity must be positive");

        uint256 total = pricePerUnit * quantity;

        if (settlementToken == address(0)) {
            // ETH path: exact deposit
            require(msg.value == total, "Must escrow exact total in ETH");
        } else {
            // ERC20 path: transfer funds into contract
            IERC20 token = IERC20(settlementToken);
            token.safeTransferFrom(msg.sender, address(this), total);
        }

        bidId = nextBidId++;
        bids[bidId] = Bid({
            projectId: projectId,
            bidder: msg.sender,
            pricePerUnit: pricePerUnit,
            quantity: quantity,
            filled: 0,
            active: true
        });

        emit BidPlaced(bidId, projectId, msg.sender, pricePerUnit, quantity, total);
    }

    /// @notice Seller fulfills a bid by delivering specific credit IDs from the contract's deposits.
    /// Credits must be deposited and depositor must be msg.sender.
    function fulfillBid(
        uint256 bidId,
        uint256[] calldata creditIds
    ) external nonReentrant {
        Bid storage bd = bids[bidId];
        require(bd.active, "Bid inactive");
        require(creditIds.length > 0, "Empty list");

        uint256 remaining = bd.quantity - bd.filled;
        require(creditIds.length <= remaining, "Exceeds remaining bid qty");

        uint256 len = creditIds.length;
        // Validate depositor + project match + not retired + currently deposited
        for (uint256 i = 0; i < len; i++) {
            uint256 cid = creditIds[i];
            require(deposited[cid], "Credit not deposited");
            require(depositorOf[cid] == msg.sender, "Not depositor");
            Credit storage c = credits[cid];
            require(!c.retired, "Retired credit");
            require(c.projectId == bd.projectId, "Wrong project");
        }

        // Update filled before external interactions (CEI)
        bd.filled += len;
        if (bd.filled == bd.quantity) {
            bd.active = false;
        }

        // Transfer tokens to the bidder and allocate payment to seller (pull)
        uint256 totalPay = bd.pricePerUnit * len;
        uint256 fee = (totalPay * platformFeeBps) / 10000;
        uint256 sellerAmount = totalPay - fee;

        for (uint256 i = 0; i < len; i++) {
            uint256 cid = creditIds[i];

            // clear deposit/list flags
            deposited[cid] = false;
            depositorOf[cid] = address(0);
            listedIn[cid] = 0;

            // transfer token from contract to bidder
            _safeTransferFrom(address(this), bd.bidder, cid, 1, "");
        }

        // Allocate funds to seller and feeRecipient (pull pattern)
        pendingWithdrawals[msg.sender] += sellerAmount;
        pendingWithdrawals[feeRecipient] += fee;

        emit BidFilled(bidId, bd.projectId, msg.sender, creditIds, totalPay);
    }

    /// @notice Cancel remaining (unfilled) portion of a bid. Refunds leftover escrow.
    function cancelBid(uint256 bidId) external nonReentrant {
        Bid storage bd = bids[bidId];
        require(bd.active, "Bid inactive");
        require(bd.bidder == msg.sender, "Not bidder");

        bd.active = false;

        uint256 remaining = bd.quantity - bd.filled;
        uint256 refund = remaining * bd.pricePerUnit;
        if (refund > 0) {
            // Refund in ETH or ERC20
            if (settlementToken == address(0)) {
                (bool okRefund, ) = payable(msg.sender).call{value: refund}("");
                require(okRefund, "Refund failed");
            } else {
                IERC20 token = IERC20(settlementToken);
                token.safeTransfer(msg.sender, refund);
            }
        }

        emit BidCancelled(bidId, refund);
    }

    // ---------- Withdrawals ----------
    /// @notice Withdraw ETH or ERC20 pending balance owed to msg.sender (from sales or platform fees)
    function withdrawPending() external nonReentrant {
        uint256 amount = pendingWithdrawals[msg.sender];
        require(amount > 0, "No funds");

        pendingWithdrawals[msg.sender] = 0;

        if (settlementToken == address(0)) {
            (bool ok, ) = payable(msg.sender).call{value: amount}("");
            require(ok, "ETH withdraw failed");
        } else {
            IERC20 token = IERC20(settlementToken);
            token.safeTransfer(msg.sender, amount);
        }
    }

    // ---------- Transfer guards ----------
    /// @dev Block transfers of retired credits
    function safeTransferFrom(
        address from,
        address to,
        uint256 id,
        uint256 amount,
        bytes memory data
    ) public virtual override {
        require(!credits[id].retired, "Cannot transfer retired credit");
        super.safeTransferFrom(from, to, id, amount, data);
    }

    /// @dev Also guard batch transfer path
    function safeBatchTransferFrom(
        address from,
        address to,
        uint256[] memory ids,
        uint256[] memory amounts,
        bytes memory data
    ) public virtual override {
        for (uint256 i = 0; i < ids.length; i++) {
            require(!credits[ids[i]].retired, "Cannot transfer retired credit");
        }
        super.safeBatchTransferFrom(from, to, ids, amounts, data);
    }

    // ---------- Views / helpers ----------

    /// @notice number of remaining items in listing
    function listingSize(uint256 listingId) public view returns (uint256) {
        Listing storage lst = listings[listingId];
        if (!lst.active) {
            // if inactive, may still have remaining if cancelled? we return remaining anyway
        }
        if (lst.creditIds.length <= lst.start) return 0;
        return lst.creditIds.length - lst.start;
    }

    function bidRemaining(uint256 bidId) external view returns (uint256) {
        Bid storage bd = bids[bidId];
        return bd.quantity - bd.filled;
    }

    /// @notice Basic listing metadata (no dynamic arrays)
    function getListingMeta(uint256 listingId)
        external
        view
        returns (
            uint256 projectId,
            address seller,
            uint256 pricePerUnit,
            uint256 start,
            uint256 totalSize,
            uint256 expiry,
            bool active
        )
    {
        Listing storage lst = listings[listingId];
        return (lst.projectId, lst.seller, lst.pricePerUnit, lst.start, lst.creditIds.length, lst.expiry, lst.active);
    }
    
    /// @notice Return a slice of creditIds in a listing. Use for pagination on large listings.

function getListingCreditIdsSlice(
    uint256 listingId,
    uint256 offset,
    uint256 limit
) external view returns (uint256[] memory) {
    Listing storage lst = listings[listingId];
    uint256 total = lst.creditIds.length;

    // if offset is out of range, return empty array
    if (offset >= total) {
        uint256[] memory empty; // default empty array
        return empty;
    }

    uint256 to = offset + limit;
    if (to > total) {
        to = total;
    }

    uint256 outLen = to - offset;
    uint256[] memory out = new uint256[](outLen);

    for (uint256 i = 0; i < outLen; i++) {
        out[i] = lst.creditIds[offset + i];
    }

    return out;
}




    /// @notice Get all listingIds for a project (useful for frontends/indexers). Pagination can be implemented off-chain if large.
    function getListingsByProject(uint256 projectId) external view returns (uint256[] memory) {
        return projectListings[projectId];
    }

    /// @notice Convenience view to fetch credit details
    function getCredit(uint256 creditId) external view returns (uint256 projectId, string memory registryId, bool retired, bool exists) {
        Credit storage c = credits[creditId];
        return (c.projectId, c.registryId, c.retired, c.exists);
    }

    // Fallbacks to accept ETH for ETH settlement when needed
    receive() external payable {}
    fallback() external payable {}
}
