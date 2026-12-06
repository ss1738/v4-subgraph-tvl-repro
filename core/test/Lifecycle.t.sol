// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2, Vm} from "forge-std/Test.sol";
import {PoolManager} from "v4-core/src/PoolManager.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "v4-core/src/libraries/FullMath.sol";
import {FixedPoint128} from "v4-core/src/libraries/FixedPoint128.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {LifecycleRouter} from "../src/LifecycleRouter.sol";
import {ReservesLens} from "../src/periphery/lens/ReservesLens.sol";
import {IReservesLens} from "../src/periphery/interfaces/IReservesLens.sol";

/// No-hook pool lifecycle on pinned v4-core: add (in-range A, out-of-range B), one exact-in swap,
/// fee-only collect on A, remove A and B. Logs the raw events and independently derived quantities.
contract LifecycleTest is Test {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    bytes32 constant T_INIT =
        keccak256("Initialize(bytes32,address,address,uint24,int24,address,uint160,int24)");
    bytes32 constant T_ML = keccak256("ModifyLiquidity(bytes32,address,int24,int24,int256,bytes32)");
    bytes32 constant T_SWAP = keccak256("Swap(bytes32,address,int128,int128,uint160,uint128,int24,uint24)");

    IPoolManager pm;
    PoolManager pmImpl;
    LifecycleRouter router;
    ReservesLens lens;
    MockERC20 t0;
    MockERC20 t1;
    PoolKey key;
    PoolId id;

    int24 constant A_LO = -600;
    int24 constant A_HI = 600;
    int24 constant B_LO = 600;
    int24 constant B_HI = 1200;
    uint128 constant L_A = 1e18;
    uint128 constant L_B = 1e18;

    // cumulative fees actually paid out to LPs (from feesAccrued) and principal paid in/out
    int256 cumFeesOut0;
    int256 cumFeesOut1;
    string tag;

    function setUp() public {
        pmImpl = new PoolManager(address(this));
        pm = IPoolManager(address(pmImpl));
        router = new LifecycleRouter(pm);
        lens = new ReservesLens();
        MockERC20 a = new MockERC20("A", "A", 18);
        MockERC20 b = new MockERC20("B", "B", 18);
        (t0, t1) = address(a) < address(b) ? (a, b) : (b, a);
        t0.mint(address(router), 1e30);
        t1.mint(address(router), 1e30);
        key = PoolKey(Currency.wrap(address(t0)), Currency.wrap(address(t1)), 3000, 60, IHooks(address(0)));
        id = key.toId();
    }

    function test_lifecycle_protocolFee0() public {
        run("P0", 0);
    }

    /// protocol fee 1000 pips on zeroForOne (lower 12 bits), 0 on oneForZero
    function test_lifecycle_protocolFee1000() public {
        run("P1000", 1000);
    }

    function run(string memory _tag, uint24 protoFee) internal {
        tag = _tag;
        vm.recordLogs();
        pm.initialize(key, TickMath.getSqrtPriceAtTick(0));
        if (protoFee != 0) {
            pm.setProtocolFeeController(address(this));
            pm.setProtocolFee(key, protoFee);
        }
        dumpEvents("0_init");
        snapshot("0_init", 0, 0, 0, 0);

        (BalanceDelta cA, BalanceDelta fA) = router.modify(key, ModifyLiquidityParams(A_LO, A_HI, int256(uint256(L_A)), 0));
        dumpEvents("1a_addA");
        snapshot("1a_addA", cA.amount0(), cA.amount1(), fA.amount0(), fA.amount1());
        (BalanceDelta cB, BalanceDelta fB) = router.modify(key, ModifyLiquidityParams(B_LO, B_HI, int256(uint256(L_B)), 0));
        dumpEvents("1b_addB");
        snapshot("1b_addB", cB.amount0(), cB.amount1(), fB.amount0(), fB.amount1());

        BalanceDelta s = router.swap(key, SwapParams(true, -1e15, TickMath.MIN_SQRT_PRICE + 1));
        dumpEvents("2_swap");
        snapshot("2_swap", s.amount0(), s.amount1(), 0, 0);

        (BalanceDelta cC, BalanceDelta fC) = router.modify(key, ModifyLiquidityParams(A_LO, A_HI, 0, 0));
        dumpEvents("3_collectA");
        snapshot("3_collectA", cC.amount0(), cC.amount1(), fC.amount0(), fC.amount1());
        // a fee-only collect returns exactly the accrued fees and no principal
        assertEq(BalanceDelta.unwrap(cC), BalanceDelta.unwrap(fC), "collect = fees only");

        (BalanceDelta cR, BalanceDelta fR) = router.modify(key, ModifyLiquidityParams(A_LO, A_HI, -int256(uint256(L_A)), 0));
        dumpEvents("4a_removeA");
        snapshot("4a_removeA", cR.amount0(), cR.amount1(), fR.amount0(), fR.amount1());
        (BalanceDelta cR2, BalanceDelta fR2) =
            router.modify(key, ModifyLiquidityParams(B_LO, B_HI, -int256(uint256(L_B)), 0));
        dumpEvents("4b_removeB");
        snapshot("4b_removeB", cR2.amount0(), cR2.amount1(), fR2.amount0(), fR2.amount1());

        // after full removal: no principal, no active liquidity; the manager still holds rounding dust + protocol fees
        assertEq(pm.getLiquidity(id), 0);
    }

    // ---------------------------------------------------------------- observation

    function principal(int24 lo, int24 hi, uint128 L, uint160 sqrtP, int24 tick)
        internal
        pure
        returns (uint256 a0, uint256 a1)
    {
        // amounts a full burn would return now (core rounds burns down)
        uint160 pa = TickMath.getSqrtPriceAtTick(lo);
        uint160 pb = TickMath.getSqrtPriceAtTick(hi);
        if (tick < lo) {
            a0 = SqrtPriceMath.getAmount0Delta(pa, pb, L, false);
        } else if (tick < hi) {
            a0 = SqrtPriceMath.getAmount0Delta(sqrtP, pb, L, false);
            a1 = SqrtPriceMath.getAmount1Delta(pa, sqrtP, L, false);
        } else {
            a1 = SqrtPriceMath.getAmount1Delta(pa, pb, L, false);
        }
    }

    function owed(int24 lo, int24 hi) internal view returns (uint128 L, uint256 f0, uint256 f1) {
        (uint128 liq, uint256 last0, uint256 last1) = pm.getPositionInfo(id, address(router), lo, hi, bytes32(0));
        (uint256 in0, uint256 in1) = pm.getFeeGrowthInside(id, lo, hi);
        L = liq;
        unchecked {
            f0 = FullMath.mulDiv(in0 - last0, liq, FixedPoint128.Q128);
            f1 = FullMath.mulDiv(in1 - last1, liq, FixedPoint128.Q128);
        }
    }

    function totals(uint160 sqrtP, int24 tick) internal view returns (uint256 p0, uint256 p1, uint256 u0, uint256 u1) {
        (uint128 la, uint256 fa0, uint256 fa1) = owed(A_LO, A_HI);
        (uint128 lb, uint256 fb0, uint256 fb1) = owed(B_LO, B_HI);
        u0 = fa0 + fb0;
        u1 = fa1 + fb1;
        (uint256 x0, uint256 x1) = principal(A_LO, A_HI, la, sqrtP, tick);
        (uint256 y0, uint256 y1) = principal(B_LO, B_HI, lb, sqrtP, tick);
        p0 = x0 + y0;
        p1 = x1 + y1;
    }

    function snapshot(string memory step, int128 d0_, int128 d1_, int128 fee0_, int128 fee1_) internal {
        _snap(step, [int256(d0_), int256(d1_), int256(fee0_), int256(fee1_)]);
    }

    function _snap(string memory step, int256[4] memory d) internal {
        (uint160 sqrtP, int24 tick,,) = pm.getSlot0(id);
        uint256[4] memory q;
        (q[0], q[1], q[2], q[3]) = totals(sqrtP, tick);
        cumFeesOut0 += d[2];
        cumFeesOut1 += d[3];
        string memory s = string.concat(
            "STEP|", tag, "|", step,
            "|sqrtP=", vm.toString(uint256(sqrtP)),
            "|tick=", vm.toString(int256(tick)),
            "|activeL=", vm.toString(uint256(pm.getLiquidity(id))),
            "|principal0=", vm.toString(q[0]),
            "|principal1=", vm.toString(q[1])
        );
        s = string.concat(
            s,
            "|uncollected0=", vm.toString(q[2]),
            "|uncollected1=", vm.toString(q[3]),
            "|protocol0=", vm.toString(pm.protocolFeesAccrued(key.currency0)),
            "|protocol1=", vm.toString(pm.protocolFeesAccrued(key.currency1)),
            "|pmBal0=", vm.toString(t0.balanceOf(address(pm))),
            "|pmBal1=", vm.toString(t1.balanceOf(address(pm)))
        );
        s = string.concat(
            s,
            "|callerDelta0=", vm.toString(d[0]),
            "|callerDelta1=", vm.toString(d[1]),
            "|feesAccrued0=", vm.toString(d[2]),
            "|feesAccrued1=", vm.toString(d[3]),
            "|cumFeesPaid0=", vm.toString(cumFeesOut0),
            "|cumFeesPaid1=", vm.toString(cumFeesOut1)
        );
        IReservesLens.PoolTVL memory tv = lens.getPoolTVL(pm, key);
        s = string.concat(s, "|lensCore0=", vm.toString(tv.coreAmount0), "|lensCore1=", vm.toString(tv.coreAmount1));
        console2.log(s);
        vm.writeLine(string.concat("out-logs/steps-", tag, ".log"), s);
    }

    function dumpEvents(string memory step) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; i++) {
            Vm.Log memory l = logs[i];
            if (l.emitter != address(pmImpl)) continue;
            string memory s;
            if (l.topics[0] == T_INIT) {
                (uint24 fee, int24 ts, address hooks, uint160 sp, int24 tk) =
                    abi.decode(l.data, (uint24, int24, address, uint160, int24));
                s = string.concat(
                    "EVENT|", tag, "|", step, "|Initialize|id=", vm.toString(l.topics[1]),
                    "|currency0=", vm.toString(address(uint160(uint256(l.topics[2])))),
                    "|currency1=", vm.toString(address(uint160(uint256(l.topics[3])))),
                    "|fee=", vm.toString(uint256(fee)), "|tickSpacing=", vm.toString(int256(ts))
                );
                s = string.concat(
                    s, "|hooks=", vm.toString(hooks), "|sqrtPriceX96=", vm.toString(uint256(sp)),
                    "|tick=", vm.toString(int256(tk))
                );
            } else if (l.topics[0] == T_ML) {
                (int24 lo, int24 hi, int256 ld, bytes32 salt) = abi.decode(l.data, (int24, int24, int256, bytes32));
                s = string.concat(
                    "EVENT|", tag, "|", step, "|ModifyLiquidity|tickLower=", vm.toString(int256(lo)),
                    "|tickUpper=", vm.toString(int256(hi)), "|liquidityDelta=", vm.toString(ld),
                    "|salt=", vm.toString(salt)
                );
            } else if (l.topics[0] == T_SWAP) {
                (int128 a0, int128 a1, uint160 sp, uint128 liq, int24 tk, uint24 fee) =
                    abi.decode(l.data, (int128, int128, uint160, uint128, int24, uint24));
                s = string.concat(
                    "EVENT|", tag, "|", step, "|Swap|amount0=", vm.toString(int256(a0)),
                    "|amount1=", vm.toString(int256(a1)), "|sqrtPriceX96=", vm.toString(uint256(sp))
                );
                s = string.concat(
                    s, "|liquidity=", vm.toString(uint256(liq)), "|tick=", vm.toString(int256(tk)),
                    "|fee=", vm.toString(uint256(fee))
                );
            } else {
                s = string.concat("EVENT|", tag, "|", step, "|other|topic0=", vm.toString(l.topics[0]));
            }
            console2.log(s);
            vm.writeLine(string.concat("out-logs/events-", tag, ".log"), s);
        }
    }
}
