// SPDX-License-Identifier: MIT
pragma solidity >=0.8.0 <0.9.0;

import "./YourToken.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

contract Vendor is Ownable {
    error InvalidEthAmount();
    error EthTransferFailed(address recipient, uint256 amount);
    error InvalidTokenAmount();
    error InsufficientVendorTokenBalance(uint256 available, uint256 required);
    error InsufficientVendorEthBalance(uint256 available, uint256 required);

    // --- State Variables & Events ---
    YourToken public yourToken;
    uint256 public constant tokensPerEth = 100;

    event BuyTokens(address buyer, uint256 amountOfETH, uint256 amountOfTokens);
    event SellTokens(address seller, uint256 amountOfTokens, uint256 amountOfETH);

    constructor(address tokenAddress) Ownable(msg.sender) {
        yourToken = YourToken(tokenAddress);
    }

    // 1. Mua Token
    function buyTokens() public payable {
        if (msg.value == 0) {
            revert InvalidEthAmount();
        }

        uint256 amountOfTokens = msg.value * tokensPerEth;
        uint256 vendorBalance = yourToken.balanceOf(address(this));
        if (vendorBalance < amountOfTokens) {
            revert InsufficientVendorTokenBalance(vendorBalance, amountOfTokens);
        }

        bool sent = yourToken.transfer(msg.sender, amountOfTokens);
        require(sent, "Failed to transfer tokens to user");

        emit BuyTokens(msg.sender, msg.value, amountOfTokens);
    }

    // 2. Rút ETH doanh thu
    function withdraw() public onlyOwner {
        uint256 ownerBalance = address(this).balance;
        require(ownerBalance > 0, "No ETH to withdraw");

        (bool sent, ) = msg.sender.call{value: ownerBalance}("");
        if (!sent) {
            revert EthTransferFailed(msg.sender, ownerBalance);
        }
    }

    // 3. Bán lại Token cho máy
    function sellTokens(uint256 amountOfTokensToSell) public {
        if (amountOfTokensToSell == 0) {
            revert InvalidTokenAmount();
        }

        uint256 userTokenBalance = yourToken.balanceOf(msg.sender);
        require(userTokenBalance >= amountOfTokensToSell, "Your balance is lower than the amount of tokens you want to sell");

        uint256 amountOfETHToTransfer = amountOfTokensToSell / tokensPerEth;
        uint256 vendorETHBalance = address(this).balance;
        if (vendorETHBalance < amountOfETHToTransfer) {
            revert InsufficientVendorEthBalance(vendorETHBalance, amountOfETHToTransfer);
        }

        bool sent = yourToken.transferFrom(msg.sender, address(this), amountOfTokensToSell);
        require(sent, "Failed to transfer tokens from user to vendor");

        (bool success, ) = msg.sender.call{value: amountOfETHToTransfer}("");
        if (!success) {
            revert EthTransferFailed(msg.sender, amountOfETHToTransfer);
        }

        emit SellTokens(msg.sender, amountOfTokensToSell, amountOfETHToTransfer);
    }
}