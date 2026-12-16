# The launch on a fork

The markets of the launch are deployed and activated on an anvil fork of the network, from the launch's deployer, and checked. prepare runs it as its rehearsal, and launch as stage 1 and again at the start of stage 2. The caller names the checkout (`<repo>`), the network, the deployer, the markets in their order, its folder for the saved files (`<saved>`) and its folder for the logs (`<logs>`).

1. Save, into `<saved>`: `git status --short`, `ls broadcast/`, and a copy of the state test and of each market script. In prepare these files hold uncommitted work, so the cleanup puts them back from these copies, never with `git restore`.
2. Start `anvil --fork-url "$<RPC var>" --port <a free port> --silent` from `<repo>` with `.env` loaded, in the background. Keep its PID; stop only that PID. Save its block (`cast block-number`) into `<logs>/fork.log`.
3. Impersonate the deployer with `anvil_impersonateAccount`, and give it 100 ETH with `anvil_setBalance`. Its nonce on the fork must be 0: the addresses depend on it. Save its nonce and balance on the network at the fork's block into `<logs>/funds.log` → nonce 0, and each token's `symbol()` and `decimals()`, and the oracle source's views of its tokens where it has them, into `<logs>/tokens.log`.
4. For each market, in order:
   Each item's commands and output go into `<logs>/deploy-<slug>.log`.
   1. Run `forge script <its script> --rpc-url <the anvil> --sender <deployer> --unlocked --broadcast` → expect «ONCHAIN EXECUTION COMPLETE & SUCCESSFUL», and every transaction of its `run-latest.json` with a receipt of status 1 on the fork.
   2. The market params are the third field, a 5-tuple, of `returns.deployed.value` in `broadcast/<its script>/<chain id>/run-latest.json`. Hash them with `cast keccak $(cast abi-encode 'f((address,address,address,address,uint256))' '<the tuple>')`, and compare with `marketId()` of its controller → expect equal.
   3. Call `price()` on its oracle → expect a number, no revert.
   4. Call `previewPreseed(<its vault>)` on the Preseeder (networks.md) → its preseed is `coreAssets + vaultAssets`, in its loan token.
   5. Add up the `gasUsed` of its receipts → its gas. Count its transactions, and read the deployer's nonce before it with `cast nonce` at the block before its first transaction. Its IRM config and registry: created in its broadcast (`additionalContracts`) or an earlier market's broadcast of the launch, or existing: the script's `c.market.guardianSignals`, or the factory's `getAdaptiveCurveConfig(<the curve>)`.
   6. In `test/state/<Network>State.t.sol`, the state after the activation:
      - its addresses into its `Market`, in place of its `_testMarket` call, and the `_activateMarkets()` call out once no `_testMarket` call is left: the market id, oracle, oracle implementation (`proxy__getImplementation()` of the oracle), controller, vault and IRM config, and the guardian registry where the struct has that field;
      - a row for it wherever an activated market has one in the shared tests, with `getActivationMotionConfig()` of its script; prepare writes them, so add only a missing one. A view the suite skips stays skipped:
        - `test_core`: `idToMarketParams`, `isLltvEnabled`, `isSettlementEnabled`, `market` with the fee, `marketController`;
        - `test_circuitBreaker`: `getPausables` with each controller appended in order (an array built inline where `list()` takes too few), `getPausableCount` of the pauser raised by the number of markets, `getPauser(<controller>)`;
        - `test_dashboard`: `marketStewards`, `isMarketSteward`;
        - `test_irmRouter`: `marketIrm`; `test_adaptiveCurveIrm`: `marketCurveConfig`;
        - the exit books' tests: `isMarketAllowed` and `isVaultAllowed`, false.
   7. Write its record into its script: `getDeployment()` and the `MarketDeploymentRecord` import, as the network's recorded market script (networks.md) has them, with the block of its first transaction.
5. Add up the preseeds per loan token → the preseed totals. Add up the gas → the deploy gas.
6. Check the Preseeder's balance in each loan token on the fork, into `<logs>/funds.log` → the shortfall per loan token, as a decimal and in units, or 0.
   - If short, fund it on the fork: a `transfer` from an impersonated holder, or, for wrapped ETH, `deposit()` and `transfer` from an anvil account. The caller says whether a shortfall stops it.
   - The motions CI enacts the motion on a fork of the network, so a real shortfall must be funded before the records push.
7. Run `forge build && NO_COLOR=1 forge test --match-path test/state/<Network>State.t.sol --fork-url <the anvil> -vv` into `<logs>/state-test-fork-motion.log` → expect `0 failed`, and none of the launch's tests skipped. The suite's `setUp` enacts the pending motion in process, so this checks the state after the activation.
8. Run `forge script script/motions/PendingMotions.s.sol --sig "enactOnNode()" --rpc-url <the anvil>` into `<logs>/enact-on-node.log` → expect no revert. A failed `enactOnNode()` leaves the fork unusable: start a new one. Then run item 7's state test again, `NO_COLOR=1 … -vv`, into `<logs>/state-test-fork.log` → expect `0 failed`: with the markets on the core, it checks the fork as it is. The report's Roles and proxies come from this log.
9. For each market, read its values from the fork after item 8, never from the script or the test → its chain list, each read with its command and raw output saved in `<logs>/parameters-<slug>.log`. Use the views the state test reads, one value per mapped row of parameters.md, one per guardian and per delegate.

   Then the «Not in the export» values: the vault's name and symbol, the steward, the pauser, and where the script has a seed range, the oracle's `basePrice()` in it.
10. Compare the chain list with the parameter list (parameters.md) in the field's unit → the report's Parameters rows, marked as report.md says. On Hoodi a testnet row is 🧪 only where it differs from mainnet. A registry's delegates are set on chain after the deploy: on mainnet ⚠️ «set after the deploy», not a difference. Where the script derives rates from an APR, the APR rows: the APR, its source and date from the script, and each rate recomputed from it against the export.
11. Run the fork suites against the anvil:
    - `make -k test-fork RUN=<network> RPC_URL=<the anvil>` into `<logs>/fork-suites.log` → expect `0 failed` in every market, and no «records no deployment» line for a market of the launch;
    - for each market of the launch, `make test-fork-<network>-<slug> RUN=<network> RPC_URL=<the anvil>` into `<logs>/fork-suites-<slug>.log` → expect `0 failed`. This runs every suite on it, including those that `make -k test-fork` keeps to one market per kind.
12. Clean up:
    - stop the anvil by its PID;
    - copy back the state test and the market scripts from `<saved>`;
    - copy `broadcast/<each market script>/` into `<saved>/fork/`: a resumed stage 2 reads each market's addresses, gas and the deployer's nonce before it from them;
    - delete `broadcast/<each market script>/` and `cache/<each market script>/`, and `broadcast/` itself if item 1 found none.
13. Check `git status --short` and `ls broadcast/` against the listings saved in item 1, and each copied-back file against its saved copy, all into `<logs>/cleanup.log` → expect them equal.

A failure in items 4–9 or 11 stops the check. Run items 12 and 13 before anything else, then report. A ❌ Parameters row of item 10 is a finding, not a failure: go on to item 11.
