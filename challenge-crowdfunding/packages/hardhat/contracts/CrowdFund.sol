// SPDX-License-Identifier: MIT
pragma solidity 0.8.20; // Do not change the solidity version as it negatively impacts submission grading

import "hardhat/console.sol";
import "./FundingRecipient.sol";

contract CrowdFund {
    /////////////////
    /// Errors //////
    /////////////////

    error TooEarly();
    error AlreadyCompleted();
    error NotOpenToWithdraw();
    error WithdrawTransferFailed();

    //////////////////////
    /// State Variables //
    //////////////////////

    FundingRecipient public fundingRecipient;
    
    // Sổ ghi chép: địa chỉ ví -> số tiền ETH đã nộp
    mapping(address => uint256) public balances;

    // Ngưỡng mục tiêu: 1 ETH (hoặc theo yêu cầu bài toán)
    uint256 public constant threshold = 1 ether;

    // Mốc thời gian hết hạn gọi vốn (timestamp dạng giây)
    uint256 public deadline = block.timestamp + 72 hours; // Hoặc khoảng thời gian theo yêu cầu bài

    // Cờ đánh dấu cho phép rút tiền nếu chiến dịch thất bại
    bool public openToWithdraw = false;

    ////////////////
    /// Events /////
    ////////////////

    // Events go here...
    // Giống signals trong Qt: bắn ra ai nộp và nộp bao nhiêu
    event Contribution(address indexed contributor, uint256 amount);

    ///////////////////
    /// Modifiers /////
    ///////////////////

    modifier notCompleted() {
        // Kiểm tra xem fundingRecipient đã hoàn thành chưa
        if (fundingRecipient.completed()) {
            revert AlreadyCompleted();
        }
        _; // Tiếp tục chạy phần code của hàm chính
    }

    ///////////////////
    /// Constructor ///
    ///////////////////

    constructor(address fundingRecipientAddress) {
        fundingRecipient = FundingRecipient(fundingRecipientAddress);
    }

    ///////////////////
    /// Functions /////
    ///////////////////

    function contribute() public payable {
        // Cộng dồn số tiền người dùng vừa gửi (msg.value) vào sổ ghi nợ của họ
        balances[msg.sender] += msg.value;

        // Bắn tín hiệu để Frontend (Next.js) nhận được thông tin
        emit Contribution(msg.sender, msg.value);
    }

    function withdraw() public {
        // 1. Kiểm tra: Đã được phép rút tiền chưa?
        if (!openToWithdraw) {
            revert NotOpenToWithdraw();
        }

        // 2. Tra cứu số tiền của người đang gọi lệnh
        uint256 userBalance = balances[msg.sender];

        // 3. Quy tắc Checks-Effects-Interactions: Đặt số dư về 0 TRƯỚC KHI gửi tiền
        balances[msg.sender] = 0;

        // 4. Gửi trả native ETH về địa chỉ của người gọi
        (bool success, ) = msg.sender.call{value: userBalance}("");
        if (!success) {
            revert WithdrawTransferFailed();
        }
    }

    function execute() public notCompleted {
        // 1. Chỉ được chốt sổ khi đã hết hạn
        if (block.timestamp < deadline) {
            revert TooEarly();
        }

        // 2. Kiểm tra tổng số tiền ETH hiện có trong hợp đồng
        uint256 contractBalance = address(this).balance;

        if (contractBalance >= threshold) {
            // Thành công: chuyển toàn bộ tiền sang fundingRecipient và kích hoạt complete()
            fundingRecipient.complete{value: contractBalance}();
        } else {
            // Thất bại: cho phép người đóng góp tự rút lại tiền
            openToWithdraw = true;
        }
    }

    // Tự động kích hoạt khi có ai đó gửi ETH trực tiếp vào địa chỉ contract
    receive() external payable {
        contribute();
    }

    ////////////////////////
    /// View Functions /////
    ////////////////////////

    function timeLeft() public view returns (uint256) {
        // Nếu thời gian khối hiện tại đã vượt qua hoặc bằng deadline -> hết giờ
        if (block.timestamp >= deadline) {
            return 0;
        }
        // Nếu chưa hết hạn -> lấy deadline trừ đi thời gian hiện tại
        return deadline - block.timestamp;
    }
}
