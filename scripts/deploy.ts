import hardhat from "hardhat";
const { ethers } = hardhat;

async function main() {
  const [deployer, signer1, signer2, signer3] = await ethers.getSigners();
  console.log("Deploying contracts with:", deployer.address);

  // === Deploy MultiSigVerificationOracle ===
  const signers = [signer1.address, signer2.address, signer3.address];
  const threshold = 2;

  const Oracle = await ethers.getContractFactory("MultiSigVerificationOracle");
  const oracle = await Oracle.deploy(signers, threshold);
  await oracle.waitForDeployment();

  console.log("Oracle deployed to:", await oracle.getAddress());

  // === Deploy CarbonCreditDEX ===
  const Dex = await ethers.getContractFactory("CarbonCreditDEX");
  const dex = await Dex.deploy("https://example.com/metadata/{id}.json");
  await dex.waitForDeployment();

  console.log("DEX deployed to:", await dex.getAddress());

  // === Optional linking ===
  // const tx = await dex.setVerificationOracle(await oracle.getAddress());
  // await tx.wait();
  // console.log("DEX linked to Oracle:", await oracle.getAddress());
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
