// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title MockOracle
/// @notice Controllable external oracle for price reference testing
contract MockOracle {
    uint256 public price;
    uint256 public lastUpdated;
    bool public stale;

    function setPrice(uint256 _price) external {
        price = _price;
        lastUpdated = block.timestamp;
        stale = false;
    }

    function setStale(bool _stale) external {
        stale = _stale;
    }

    function getPrice() external view returns (uint256) {
        return price;
    }

    function isStale() external view returns (bool) {
        if (stale) return true;
        return block.timestamp - lastUpdated > 1 hours;
    }

    function getLatestRound() external view returns (uint256 roundPrice, uint256 timestamp, bool isValid) {
        return (price, lastUpdated, !stale && block.timestamp - lastUpdated <= 1 hours);
    }
}
