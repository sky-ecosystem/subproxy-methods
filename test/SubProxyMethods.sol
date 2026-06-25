// SPDX-FileCopyrightText: © 2026 Sky Ecosystem
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.
pragma solidity ^0.8.34;

import {Test} from "forge-std/Test.sol";
import {SubProxy} from "lib/endgame-toolkit/src/SubProxy.sol";
import {SubProxyMethods} from "../src/SubProxyMethods.sol";

interface UsdsLike {
    function balanceOf(address) external view returns (uint256);
    function transfer(address, uint256) external returns (bool);
}

contract SubProxyMethodsTest is Test {
    /// @dev USDS on Ethereum mainnet.
    UsdsLike internal constant usds = UsdsLike(0xdC035D45d973E3EC169d2276DDab16f1e407384F);
    /// @dev Pinned mainnet block (post USDS launch) for deterministic forking.
    uint256 internal constant FORK_BLOCK = 25383500;

    uint256 internal constant WAD = 10 ** 18;

    SubProxy internal subProxy;
    SubProxyMethods internal methods;

    address internal constant DESTINATION = address(0xDE57);

    function setUp() public {
        vm.createSelectFork("mainnet", FORK_BLOCK);
        subProxy = new SubProxy();
        methods = new SubProxyMethods();
    }

    /// @dev Encodes a `SubProxyMethods.transfer(token, to, amount)` call as `exec` would receive it.
    function _transferCalldata(address token_, address to_, uint256 amount_) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(SubProxyMethods.transfer.selector, token_, to_, amount_);
    }

    function testTransferMovesFundsFromSubProxy() public {
        uint256 amount = 1_000 * WAD;
        deal(address(usds), address(subProxy), amount);
        assertEq(usds.balanceOf(address(methods)), 0, "methods contract must hold no funds");

        subProxy.exec(address(methods), _transferCalldata(address(usds), DESTINATION, amount));

        assertEq(usds.balanceOf(address(subProxy)), 0, "SubProxy balance not debited");
        assertEq(usds.balanceOf(DESTINATION), amount, "destination not credited");
    }

    function testTransferPartialBalance() public {
        deal(address(usds), address(subProxy), 1_000 * WAD);

        subProxy.exec(address(methods), _transferCalldata(address(usds), DESTINATION, 400 * WAD));

        assertEq(usds.balanceOf(address(subProxy)), 600 * WAD, "remainder wrong");
        assertEq(usds.balanceOf(DESTINATION), 400 * WAD, "destination wrong");
    }

    function testRevertWhenSubProxyBalanceInsufficient() public {
        deal(address(usds), address(subProxy), 1 * WAD);

        vm.expectRevert("SubProxy/delegatecall-error");
        subProxy.exec(address(methods), _transferCalldata(address(usds), DESTINATION, 2 * WAD));
    }

    function testRevertWhenCallerNotAuthorized() public {
        deal(address(usds), address(subProxy), 1 * WAD);

        vm.prank(address(0xBAD));
        vm.expectRevert("SubProxy/not-authorized");
        subProxy.exec(address(methods), _transferCalldata(address(usds), DESTINATION, 1 * WAD));
    }

    function testExecDoesNotCorruptSubProxyStorage() public {
        deal(address(usds), address(subProxy), 1 * WAD);
        assertEq(subProxy.wards(address(this)), 1, "precondition: deployer is ward");

        subProxy.exec(address(methods), _transferCalldata(address(usds), DESTINATION, 1 * WAD));

        assertEq(subProxy.wards(address(this)), 1, "ward bit clobbered");
        assertEq(subProxy.wards(address(methods)), 0, "unexpected ward granted");
    }

    function testFuzzTransfer(address to, uint96 amount) public {
        vm.assume(to != address(0) && to != address(subProxy) && to != address(methods) && to != address(usds));
        vm.assume(usds.balanceOf(to) == 0);

        deal(address(usds), address(subProxy), amount);
        subProxy.exec(address(methods), _transferCalldata(address(usds), to, amount));

        assertEq(usds.balanceOf(to), amount, "fuzz: destination not credited");
        assertEq(usds.balanceOf(address(subProxy)), 0, "fuzz: SubProxy not fully debited");
    }
}
