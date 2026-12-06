pragma solidity 0.8.20; //Do not change the solidity version as it negatively impacts submission grading
// SPDX-License-Identifier: MIT

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

// learn more: https://docs.openzeppelin.com/contracts/5.x/erc20

contract YourToken is ERC20 {
    // Khởi tạo tên Token là "Gold" và ký hiệu (Symbol) là "GLD"
    constructor() ERC20("Gold", "GLD") {
        // Đúc 1000 token (kèm 18 số 0 thập phân) chuyển vào ví của người deploy contract
        _mint(msg.sender, 1000 * 10 ** 18);
    }
}
