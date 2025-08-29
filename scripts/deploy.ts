// scripts/deploy.ts
import hardhatPkg from "hardhat";
const { ethers } = hardhatPkg;

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Deploying contracts with account:", deployer.address);

  const CarbonCreditDEX = await ethers.getContractFactory("CarbonCreditDEX");

  // Deploy contract
  const carbonCreditDEX = await CarbonCreditDEX.deploy(
    "https://example.com/api/metadata/{id}.json"
  );

  await carbonCreditDEX.waitForDeployment();

  console.log("CarbonCreditDEX deployed to:", await carbonCreditDEX.getAddress());
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
