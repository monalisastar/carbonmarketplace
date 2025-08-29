// scripts/interact.ts
import { ethers } from "hardhat";
import { parseEther } from "ethers";

async function main() {
  const [admin, user1, user2] = await ethers.getSigners();

  // Replace with your deployed contract address
  const contractAddress = "0xa82fF9aFd8f496c3d6ac40E2a0F282E47488CFc9";

  // Connect to the contract
  const CarbonCreditDEX = await ethers.getContractFactory("CarbonCreditDEX");
  const carbonDEX = CarbonCreditDEX.attach(contractAddress);

  console.log("Connected to CarbonCreditDEX at:", await carbonDEX.getAddress());

  /*** 1️⃣ Create a Project ***/
  const tx1 = await carbonDEX.createProject(
    "Sunking Clean Cooking",
    "Clean Cooking",
    "Kenya",
    5 // total credits
  );
  await tx1.wait();
  console.log("Project created!");

  /*** 2️⃣ Batch Mint Credits ***/
  const registryIds = [
    "VER1234",
    "VER1235",
    "VER1236",
    "VER1237",
    "VER1238"
  ];
  const tx2 = await carbonDEX.mintCreditsBatch(1, registryIds, admin.address);
  await tx2.wait();
  console.log("Batch credits minted!");

  /*** 3️⃣ List a Credit for Sale ***/
  const tx3 = await carbonDEX.listCredit(1, parseEther("0.1"));
  await tx3.wait();
  console.log("Credit #1 listed for sale at 0.1 ETH!");

  /*** 4️⃣ Buy a Credit as user1 ***/
  const tx4 = await carbonDEX.connect(user1).buyCredit(1, { value: parseEther("0.1") });
  await tx4.wait();
  console.log("User1 bought Credit #1!");

  /*** 5️⃣ Retire a Credit ***/
  const tx5 = await carbonDEX.retireCredit(2);
  await tx5.wait();
  console.log("Credit #2 retired!");

  /*** 6️⃣ Fetch Project Credits ***/
  // Ensure your contract has `getProjectCredits(projectId)` implemented
  const credits = await carbonDEX.getProjectCredits(1);
  console.log("Project 1 credits:", credits.map(c => c.toString()));
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
