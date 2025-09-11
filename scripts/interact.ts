// scripts/interact.ts
const { ethers } = require("hardhat");
const {
  createProject,
  getProject,
  verifyProject,
  mintCreditsBatch,
  depositCredits,
  listDepositedCredits,
  buyFromListing,
  getProjectCredits,
} = require("./helpers.js");

const main = async () => {
  try {
    const [deployer, buyer] = await ethers.getSigners();

    console.log("=== 1️⃣ Creating project ===");
    const { projectId, receipt } = await createProject(
      "Forest Reforestation",
      "Reforestation",
      "Kenya",
      1000,
      deployer
    );
    console.log("Project ID:", projectId.toString());
    console.log("Transaction hash:", receipt.transactionHash);

    const project = await getProject(projectId);
    console.log("Project details:", {
      name: project.name,
      projectType: project.projectType,
      location: project.location,
      totalCredits: project.totalCredits.toString(),
      mintedCredits: project.mintedCredits.toString(),
      retiredCredits: project.retiredCredits.toString(),
      exists: project.exists,
    });

    console.log("\n=== 2️⃣ Verifying project ===");
    await verifyProject(projectId, true, deployer);
    console.log("Project verified ✅");

    console.log("\n=== 3️⃣ Minting credits ===");
    // Example: mint 3 credits with registry IDs as strings
    const registryIds = ["1", "2", "3"];
    const mintTx = await mintCreditsBatch(projectId, registryIds, deployer.address, deployer);
    console.log("Credits minted, tx hash:", mintTx.transactionHash);

    console.log("\n=== 4️⃣ Depositing credits ===");
    // Convert read-only array to normal array of BigInts
    const projectCreditsResult = await getProjectCredits(projectId);
    const projectCredits = projectCreditsResult.map((c) => BigInt(c.toString()));

    const depositTx = await depositCredits(projectCredits, deployer);
    console.log("Credits deposited, tx hash:", depositTx.transactionHash);

    console.log("\n=== 5️⃣ Listing credits for sale ===");
    const pricePerUnit = ethers.parseEther("0.01"); // 0.01 ETH per credit
    const expiry = Math.floor(Date.now() / 1000) + 86400; // 24h from now
    const listTx = await listDepositedCredits(projectCredits, pricePerUnit, expiry, deployer);
    console.log("Credits listed, tx hash:", listTx.transactionHash);

    console.log("\n=== 6️⃣ Simulating purchase (buyer) ===");
    const listingId = 0; // first listing
    const quantity = 2;
    const totalValue = pricePerUnit * BigInt(quantity); // BigInt multiplication
    const buyTx = await buyFromListing(listingId, quantity, totalValue, buyer);
    console.log("Credits purchased, tx hash:", buyTx.transactionHash);

    console.log("\n✅ Full marketplace workflow completed successfully!");
  } catch (err) {
    console.error("Error:", err);
  }
};

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
