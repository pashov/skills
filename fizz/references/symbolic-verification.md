# Symbolic Verification (Echidna Verification Mode)

Step 10.5 uses `bitwuzla` and an Echidna build containing the
[verification fixes in #1681](https://github.com/crytic/echidna/pull/1681).
These instructions were tested at [`b1ec118b`](https://github.com/crytic/echidna/commit/b1ec118b948d4d92cfe4602547d97486f6bd8d89).
They cover a single symbolic call. Keep the Step 10 fuzz campaign for stateful behaviour.

## 1. Choosing properties

After a clean campaign, start with the `CONVERSION_FUNCTIONS` from Step 9a and the properties
in `PROPERTIES.md`. Choose at most ten identities, rounding bounds, monotonicity or round-trip
checks over stateless math. Prefer `view` or `pure` functions with value-typed arguments.
Leave dynamic inputs, unbounded loops and multi-transaction properties to the campaign.

**The starting state is fixed.** Only the inputs to the selected method vary in these examples.
A proof for an empty vault at its initial rate tells you nothing about a different supply or
exchange rate. Pick an intentional, representative state and record its concrete values.

## 2. Why a separate harness

`FuzzTester` splits actions and checks between handlers and parameterless `property_*` functions.
A single call to one half cannot check the relationship between the two. Put the inputs, calls
and assertion together in each `prove_*` function in `{SUITE_DIR}/symbolic/ProveMath.sol`.
Keep the harness temporary. Forge can discover inherited tests even in a `.sol` file.

## 3. Harness patterns

### Pattern A — reuse an existing Foundry test

Prefer a public, stateless `testFuzz_*` that checks the intended relationship. Inherit the
project's `forge-std/Test.sol`-based test contract so that `IS_TEST()` is present and Echidna
runs its `setUp()`. Keep the original assertion and restrict the wrapper's domain with
`vm.assume`. Check the original test for additional assumptions, early returns or input remapping.

```solidity
contract ProveMath is ExistingConversionTests {
    function prove_convertToShares(uint256 amount) public {
        vm.assume(amount <= type(uint128).max);
        testFuzz_convertToShares(amount);
    }
}
```

Echidna reports a failing inherited `forge-std` `assertEq` as `failed!` even though it does
not emit `Panic(0x01)`. Check the project's assertion library with the negative control below.
An unexpected revert in a named Foundry test can also fail the wrapper. If `vm.assume`
discards every input, the result is `could not evaluate`.

### Pattern B — write a standalone property

A plain contract has no `IS_TEST()`. Echidna warns and skips its `setUp()`, which can leave
the target at address zero. Deploy and initialize dependencies in the constructor, as in
[ProveMath.sol](../templates/symbolic/ProveMath.sol).

```solidity
constructor() {
    target = new Target();
}

function prove_example_monotonic(uint256 a, uint256 b) public view {
    require(a <= b && b <= type(uint128).max);
    assert(target.convertToShares(a) <= target.convertToShares(b));
}

function prove_example_roundtrip(uint256 v) public view {
    require(v <= type(uint128).max);
    assert(target.convertToAssets(target.convertToShares(v)) <= v);
}

function prove_example_rounding_tight(uint256 x) public view {
    require(x <= type(uint128).max);
    uint256 up = target.previewRoundUp(x);
    uint256 down = target.previewRoundDown(x);
    assert(up >= down && up - down <= 1);
}
```

These check the ordering of two quotes, the result of a round trip, and the difference
between two rounding directions in the chosen state. Splitting orders or changing the state
between deposits is outside these claims.

**Reverts matter.** A plain harness can use `require` to restrict the domain. If no input
completes successfully and no failure is found, Echidna reports `could not evaluate`.
Checked overflow or underflow (`0x11`) and division or modulo by zero (`0x12`) produce
`failed!` even when they occur before an assertion. Guarding the subtraction makes
`up < down` fail the intended assertion (`0x01`). Investigate a panic in verification code
as a possible harness error. Check separately that calls return across the intended domain.

### Modelling balances

A mapping read inside non-linear arithmetic can be expensive. A single-slot balance model
can simplify a read-only check if the property observes exactly one fixed holder per token,
the model returns the same balance, and the calls never move tokens. Record that assumption.
Keep the original implementation for transfers or multiple holders, even if the solver times out.

## 4. Building and running

Copy [echidna-verify.yaml](../templates/symbolic/echidna-verify.yaml) alongside the temporary
harness. Keep the Foundry flag so Crytic Compile includes the test directory. Set
`symExecTargets` explicitly to the wrappers you wrote. An empty list can include unbounded
inherited tests. The template starts with these settings.

```yaml
testMode: verification
cryticArgs: ["--foundry-compile-all"]
symExecSMTSolver: bitwuzla
symExecMaxExplore: 5000
symExecMaxIters: 5000
symExecTimeout: 30
symExecSolverMemory: 16384
testMaxGas: 1000000000
symExecTargets:
  - prove_example_monotonic
  - prove_example_roundtrip
  - prove_example_rounding_tight
```

Run `{FUZZ_BUILD_CMD}` after each source change. Invoke Echidna from `{PROJECT_ROOT}` so
Foundry uses the project's compiler, remappings and settings. Use the same `FOUNDRY_PROFILE`
as the build for every invocation, including the negative control. If the build uses
`FOUNDRY_PROFILE=fuzz`, prefix this command with it. Otherwise leave the profile unchanged.

```bash
echidna . --contract ProveMath \
        --config {SUITE_DIR}/symbolic/echidna-verify.yaml --format text
```

### Build check for an unidentified binary

The original 2.4.0 release and the #1681 build both print `Echidna 2.4.0`. If the build's
revision is known to include the fixes, skip this check. Otherwise, after opt-in, temporarily
use the following `ProveMath.sol` with only `prove_bounded`, `prove_overflow` and `prove_empty`
in `symExecTargets`. Build and run the same command above.

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;
contract ProveMath {
    function prove_bounded(uint8 x) public pure { require(x < 255); assert(x + 1 > x); }
    function prove_overflow(uint8 x) public pure { assert(x + 1 > x); }
    function prove_empty(uint256 n) public pure { require(n < 1 && n > 3); assert(n < 8); }
}
```

Expect exit 1. The bounded check must verify for one transaction, the overflow must
fail at `255`, and the empty domain must produce `could not evaluate` because no call
completed. A build that verifies all three lacks the required behaviour. Restore the
original template and target list. Record the build check with the tool version and keep
the three diagnostic methods out of the property report.

### Required negative control (canary)

1. Save the clean harness. In a disposable copy at the same path, keep each method's name,
   bounds, setup, target calls and real assertion. Append a deliberate failure immediately
   after the check on its success path. Use `assert(false);` for Pattern B. For Pattern A
   with `assertEq`, add `assertEq(uint256(0), uint256(1));` after the delegated test returns.
   Never change the project's original tests. Check that no early return bypasses the real check.
2. Build and run the command above. For **each** selected method, require `failed!` and an
   in-domain counterexample. Inspect the trace or replay the input to confirm the expected
   calls and the deliberate failure. An earlier failure, a skipped target, `verified` or a
   process exit code alone cannot establish reachability. If the original assertion fails,
   investigate it on the clean harness.
3. Restore the exact clean source, drop or repair any unconfirmed targets, rebuild and rerun.
   Never run with an empty target list. Repeat controls after setup, harness or build changes.
   A successful control establishes at least one reachable check. It cannot rule out reverts on
   other paths. Keep control output separate from the results.

### Reading the clean run

Check every selected method's final result line after exit. Exit code 0 also includes `passed`.
A nonzero code can indicate a counterexample, an evaluation error or a build failure.

| Method result | Interpretation |
|---|---|
| `verified up to 1 transaction ✅` | With a confirmed control, the assertion holds within the stated domain on paths reaching it. Preserve the transaction bound. |
| `passed! 🎉` | No counterexample found, but the proof did not complete. Record solver or exploration warnings and keep fuzzing. |
| `failed!💥` | Check the concrete replay and the failing operation against the assumptions. A harness error needs a harness fix. |
| `could not evaluate ☣` | Check the diagnostic, deployment, setup and assumptions. An empty input domain gives no proof. |
| Missing, skipped or `passing` | No proof. Check the target name, signature and config. |

Echidna can print a concrete coverage warning that an assertion “was never reached”
even after a symbolic check. Inspect the control's trace for that method before accepting
the result. Leave it inconclusive if you cannot confirm the assertion was reached.

On all exit paths, including a failed build, remove the staged files created by this run
and the now-empty staging directory. Save the clean source as `ProveMath.sol.txt` with
the config and logs under `{META_DIR}/symbolic/`. Record the original import path and profile
so it can be restored. Rebuild without the harness before Step 11.

## 5. Arithmetic and input bounds

This build uses hevm's [arithmetic abstraction](https://github.com/argotorg/hevm/pull/1075)
for symbolic arithmetic. The solver can use facts about products and quotients to reason about
expressions such as `a * b / c`. Some queries still time out. There is no configuration switch
for this abstraction in the tested build.

Keep the `uint128` bound explicit on each symbolic amount. Two `uint128` factors multiply
without overflowing `uint256`. This does not bound derived sums, rate multipliers or balances.
Check those separately and record any additional restrictions. Use `vm.assume` in a Foundry
wrapper and `require` for the input domain in the plain contract. Do not mask an unexpected
panic by silently narrowing the domain.

## 6. Tuning, by warning

Use the warning for the affected method to choose what to adjust.

| Warning | Fix |
|---|---|
| `Branches too deep` | Raise `symExecMaxExplore` in steps. |
| `Max iterations reached` | Check loops and repeated calls, then raise `symExecMaxIters`. |
| `Result unknown by SMT solver` | Raise `symExecTimeout` from 30 to 120 and then 300 seconds per query. |
| `std::bad_alloc` or out of memory | Keep `symExecSolverMemory × symExecNSolvers` below free RAM. Lower solver count first. The memory cap is enforced on Linux only. |
| `could not evaluate` or setup never finishes | Simplify deployment or setup and repeat the control. |

Leave `symExecAskSMTIters` at its default of 1.

## 7. Cost and scope

Writing the harness and modelling setup can take longer than running the solver. Individual
checks can finish in seconds or take hours. On a previous Echidna 2.4.0 run over an audited
DeFi protocol, 56 of 60 properties verified in about half an hour in total. The four that
ended `passed` took another five hours between them. Allow at most two tuning rounds per
property, then report any unresolved checks.

## 8. Reporting

Write `{META_DIR}/verification-results.md` only for the current clean run. Record the version,
build, Foundry profile, Spec ID, property, result, time, warnings and control outcome. Include
the input bounds, additional assumptions, modelled contracts and **concrete initial state**
after the constructor or `setUp()`, including relevant balances, supply and rates.

Describe each proven assertion in that domain. Call out excluded reverting paths, checks
that remain inconclusive and stateful behaviour left to the campaign. Only a confirmed
`verified` line counts as a proof. Avoid protocol-wide claims. Changes to the target, setup,
dependencies, harness or build settings invalidate the result.
