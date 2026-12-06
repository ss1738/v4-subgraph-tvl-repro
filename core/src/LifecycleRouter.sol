// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {BalanceDelta, BalanceDeltaLibrary} from "v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

/// Minimal router that returns both callerDelta and feesAccrued from modifyLiquidity.
contract LifecycleRouter is IUnlockCallback {
    IPoolManager public immutable pm;

    constructor(IPoolManager _pm) {
        pm = _pm;
    }

    struct Action {
        bool isSwap;
        PoolKey key;
        ModifyLiquidityParams mp;
        SwapParams sp;
    }

    function modify(PoolKey memory key, ModifyLiquidityParams memory p)
        external
        returns (BalanceDelta callerDelta, BalanceDelta feesAccrued)
    {
        bytes memory r = pm.unlock(abi.encode(Action(false, key, p, SwapParams(false, 0, 0))));
        (callerDelta, feesAccrued) = abi.decode(r, (BalanceDelta, BalanceDelta));
    }

    function swap(PoolKey memory key, SwapParams memory p) external returns (BalanceDelta delta) {
        bytes memory r = pm.unlock(abi.encode(Action(true, key, ModifyLiquidityParams(0, 0, 0, 0), p)));
        (delta,) = abi.decode(r, (BalanceDelta, BalanceDelta));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(pm), "pm");
        Action memory a = abi.decode(data, (Action));
        BalanceDelta d;
        BalanceDelta f;
        if (a.isSwap) {
            d = pm.swap(a.key, a.sp, "");
        } else {
            (d, f) = pm.modifyLiquidity(a.key, a.mp, "");
        }
        _resolve(a.key.currency0, d.amount0());
        _resolve(a.key.currency1, d.amount1());
        return abi.encode(d, f);
    }

    function _resolve(Currency c, int128 amt) internal {
        if (amt < 0) {
            pm.sync(c);
            MockERC20(Currency.unwrap(c)).transfer(address(pm), uint128(-amt));
            pm.settle();
        } else if (amt > 0) {
            pm.take(c, address(this), uint128(amt));
        }
    }
}
