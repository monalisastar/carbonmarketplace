// scripts/helpers.js
const { ethers } = require("hardhat");
const CarbonCreditDEXJSON = require("../artifacts/contracts/Carbon/CarbonCredit.sol/CarbonCreditDEX.json");
const MultiSigVerificationOracleJSON = require("../artifacts/contracts/Carbon/MultiSigVerificationOracle.sol/MultiSigVerificationOracle.json");

// ---------- CONFIG ----------
const CARBON_DEX_ADDRESS = "0x610178dA211FEF7D417bC0e6FeD39F05609AD788";
const ORACLE_ADDRESS = "0x8A791620dd6260079BF849Dc5567aDC3F2FdC318";

// ---------- PROVIDER & SIGNER ----------
const getProvider = () => new ethers.JsonRpcProvider("http://127.0.0.1:8545");

const getSigner = (index = 0) => {
  const provider = getProvider();
  return provider.getSigner(index); // pick first account by default
};

// ---------- CONTRACTS ----------
const getCarbonContract = (signerOrProvider) => {
  return new ethers.Contract(CARBON_DEX_ADDRESS, CarbonCreditDEXJSON.abi, signerOrProvider || getSigner());
};

const getOracleContract = (signerOrProvider) => {
  return new ethers.Contract(ORACLE_ADDRESS, MultiSigVerificationOracleJSON.abi, signerOrProvider || getSigner());
};

// ---------- PROJECTS ----------
const createProject = async (name, projectType, location, totalCredits, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);

  const tx = await contract.createProject(name, projectType, location, totalCredits);
  const receipt = await tx.wait();

  // Parse logs using contract interface (Ethers v6)
  const iface = contract.interface;
  const log = receipt.logs
    .map((l) => {
      try {
        return iface.parseLog(l);
      } catch {
        return null;
      }
    })
    .find((e) => e && e.name === "ProjectCreated");

  if (!log) throw new Error("ProjectCreated event not found");

  const projectId = log.args.projectId;
  return { projectId, receipt };
};

const verifyProject = async (projectId, verified, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.setProjectVerified(projectId, verified);
  return tx.wait();
};

const getProject = async (projectId) => {
  const contract = getCarbonContract(getProvider());
  return contract.projects(projectId);
};

const getProjectCredits = async (projectId) => {
  const contract = getCarbonContract(getProvider());
  return contract.getProjectCredits(projectId);
};

// ---------- CREDITS ----------
const mintCreditsBatch = async (projectId, registryIds, to, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.mintCreditsBatch(projectId, registryIds, to);
  return tx.wait();
};

const retireCredit = async (creditId, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.retireCredit(creditId);
  return tx.wait();
};

// ---------- DEPOSITS ----------
const depositCredits = async (creditIds, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.depositCredits(creditIds);
  return tx.wait();
};

const withdrawDepositedCredits = async (creditIds, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.withdrawDepositedCredits(creditIds);
  return tx.wait();
};

// ---------- LISTINGS ----------
const listDepositedCredits = async (creditIds, pricePerUnit, expiry, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.listDepositedCredits(creditIds, pricePerUnit, expiry);
  return tx.wait();
};

const buyFromListing = async (listingId, quantity, value, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.buyFromListing(listingId, quantity, { value });
  return tx.wait();
};

const cancelListing = async (listingId, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.cancelListing(listingId);
  return tx.wait();
};

const updateListingPrice = async (listingId, newPrice, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.updateListingPrice(listingId, newPrice);
  return tx.wait();
};

const extendListingExpiry = async (listingId, newExpiry, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.extendListingExpiry(listingId, newExpiry);
  return tx.wait();
};

// ---------- BIDS ----------
const placeBid = async (projectId, pricePerUnit, quantity, value, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.placeBid(projectId, pricePerUnit, quantity, { value });
  return tx.wait();
};

const fulfillBid = async (bidId, creditIds, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.fulfillBid(bidId, creditIds);
  return tx.wait();
};

const cancelBid = async (bidId, signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.cancelBid(bidId);
  return tx.wait();
};

// ---------- WITHDRAW ----------
const withdrawPending = async (signer) => {
  signer = signer || getSigner();
  const contract = getCarbonContract(signer);
  const tx = await contract.withdrawPending();
  return tx.wait();
};

// ---------- ORACLE ----------
const proposeProjectOracle = async (projectId, signer) => {
  signer = signer || getSigner();
  const oracle = getOracleContract(signer);
  const tx = await oracle.proposeProject(projectId);
  return tx.wait();
};

const approveProjectOracle = async (projectId, signer) => {
  signer = signer || getSigner();
  const oracle = getOracleContract(signer);
  const tx = await oracle.approveProject(projectId);
  return tx.wait();
};

const isProjectVerifiedOracle = async (projectId) => {
  const oracle = getOracleContract(getProvider());
  return oracle.isVerified(projectId);
};

// ---------- EXPORTS ----------
module.exports = {
  getProvider,
  getSigner,
  getCarbonContract,
  getOracleContract,
  createProject,
  verifyProject,
  getProject,
  getProjectCredits,
  mintCreditsBatch,
  retireCredit,
  depositCredits,
  withdrawDepositedCredits,
  listDepositedCredits,
  buyFromListing,
  cancelListing,
  updateListingPrice,
  extendListingExpiry,
  placeBid,
  fulfillBid,
  cancelBid,
  withdrawPending,
  proposeProjectOracle,
  approveProjectOracle,
  isProjectVerifiedOracle
};
