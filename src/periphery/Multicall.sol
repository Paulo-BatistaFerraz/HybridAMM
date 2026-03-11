// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title Multicall
/// @notice Enables calling multiple contract functions in a single transaction
/// @dev Each call is a delegatecall, so msg.sender and msg.value are preserved.
///      If any subcall reverts, the revert reason is propagated.
abstract contract Multicall {
    error MulticallFailed(uint256 index, bytes reason);

    /// @notice Call multiple functions in the current contract
    /// @param data An array of encoded function calls
    /// @return results An array of encoded return values
    function multicall(bytes[] calldata data) external payable returns (bytes[] memory results) {
        results = new bytes[](data.length);

        for (uint256 i = 0; i < data.length; i++) {
            (bool success, bytes memory result) = address(this).delegatecall(data[i]);

            if (!success) {
                // Propagate the revert reason
                if (result.length > 0) {
                    // Bubble up the revert reason
                    assembly {
                        let resultSize := mload(result)
                        revert(add(32, result), resultSize)
                    }
                } else {
                    revert MulticallFailed(i, result);
                }
            }

            results[i] = result;
        }
    }

    /// @notice Call multiple functions, allowing some to fail
    /// @param data An array of encoded function calls
    /// @return successes Whether each call succeeded
    /// @return results The encoded return values (empty for failed calls)
    function tryMulticall(bytes[] calldata data)
        external
        payable
        returns (bool[] memory successes, bytes[] memory results)
    {
        successes = new bool[](data.length);
        results = new bytes[](data.length);

        for (uint256 i = 0; i < data.length; i++) {
            (bool success, bytes memory result) = address(this).delegatecall(data[i]);
            successes[i] = success;
            results[i] = result;
        }
    }
}
