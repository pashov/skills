// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

// Step 10.5 template. Adapt the import, deployment, properties and symExecTargets.
// Each prove_* makes its calls and checks the result in one symbolic transaction.
// Before accepting a proof, run the negative control in symbolic-verification.md
// section 4 for each property. The deliberate failure must be reachable after the calls.

import {Target} from "../../../src/Target.sol";

contract ProveMath {
    Target target;

    // Echidna 2.4.0 only calls setUp() on contracts exposing IS_TEST().
    // Record the actual initial state (rates, balances, supply) with each proof.
    constructor() {
        target = new Target();
    }

    // Pattern A. To reuse an existing forge-std test, replace this contract
    // with a wrapper that inherits its setup and delegates to the original test.
    //
    //   contract ProveMath is ExistingConversionTests {
    //       function prove_convertToShares(uint256 amount) public {
    //           vm.assume(amount <= type(uint128).max);
    //           testFuzz_convertToShares(amount);   // unmodified
    //       }
    //   }

    // Pattern B. In this plain harness, Echidna 2.4.0 can exclude paths that
    // revert before assert. Check that the calls return for the intended domain.

    /// At the initial rate, a larger input yields at least as many shares.
    function prove_example_monotonic(uint256 a, uint256 b) public view {
        require(a <= b && b <= type(uint128).max);
        assert(target.convertToShares(a) <= target.convertToShares(b));
    }

    /// Converting to shares and back at the initial state cannot increase assets.
    function prove_example_roundtrip(uint256 v) public view {
        require(v <= type(uint128).max);
        assert(target.convertToAssets(target.convertToShares(v)) <= v);
    }

    /// Rounding up gives the same result or one more unit than rounding down.
    function prove_example_rounding_tight(uint256 x) public view {
        require(x <= type(uint128).max);
        uint256 up = target.previewRoundUp(x);
        uint256 down = target.previewRoundDown(x);
        assert(up >= down && up - down <= 1);
    }
}
