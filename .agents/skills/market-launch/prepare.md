# prepare

Writes the launch commit of one network and rehearses the whole launch on a fork. The person reviews the scripts and the report, then commits, pushes and opens the PR. The stages that follow are launch's ([launch.md](launch.md)).

Inputs; ask for any that is missing before step 1:
- the network, `hoodi` or `mainnet`;
- the parameters export, a file path;
- the markets, in the order their motions go;
- the launch branch, checked out;
- the deployer's address. It is new for this launch: the addresses depend on its nonce;
- the audit commit of each contract the launch deploys that no Diffyscan config of the network pins yet (a new oracle kind): the person names it.

Output:
- the branch, uncommitted;
- the report `launch/<network>-<slugs>/prepare-<network>.md`, with the slugs joined by `-`;
- the PR description `launch/<network>-<slugs>/pr.md`;
- the archive of the reports and logs (SKILL.md, Archive);
- the Next steps block, last.

## Steps
1. **Read.** Check first that `forge`, `cast`, `anvil` and `git` run; install a missing one yourself. Run `git submodule update --init --recursive --jobs 8`. If `.env` is missing, copy `.env.example` to it; ACTION, the person: fill in the network's RPC variable with an archive RPC (networks.md).
   - `AGENTS.md`, its «Adding a market» above all;
   - the Motions and State test sections of `script/DEPLOYMENT.md`;
   - [references/parameters.md](references/parameters.md) and [references/networks.md](references/networks.md);
   - the network's market scripts and their bases, `test/state/<Network>State.t.sol`, and the newest motion script of any network.

   Stop if:
   - a `script/motions/*/pending/*.s.sol` exists that is not this launch's, since the motions workflow takes one pending script per PR. This launch's script activates exactly its markets, in order: keep it and check it by step 8 instead of writing it;
   - a market of the launch already has a script with a `getDeployment()` record, since it is deployed;
   - the network's state test already names a market of the same pair that is not this launch's script, such as a recorded one. Ask the person for the new market's slug.

   A market that has a script without a record keeps it and its state test entries: check them against the export instead of writing them.
2. **Markets.** For each market:
   - its script name, slug and pair (networks.md);
   - its kind, as «Adding a market» defines it: oracle, decimals pair, collateral restriction, loan token. The collateral restriction is whether an account outside any allowlist can receive the collateral, as `ForkStack._collateralAdmits` decides, not whether the token has a hook;
   - its analog, the first that exists:
     1. a script of the same kind on the network;
     2. a script of the same kind on the other network. Write the script in the structure of this network's script on the nearest shared deploy base (`DeployTrailingAnchorMarketBase`, else `DeployMarketBase`). Take from the other network's script only the oracle, the units and the form of the values;
     3. else stop: no script has the kind;
   - its tokens: from this network's scripts, else from `Tokens` in its state test, else from the oracle's constructor arguments in the export. Check `symbol()` and `decimals()` on chain, and, where the oracle's source has views of its tokens, that they name them, into `logs/tokens.log`;
   - its guardian registry: new from `guardianGroup`, an existing one, or shared within the launch (step 6);
   - its IRM config: `getAdaptiveCurveConfig(<the curve>)` on the IRM config factory → «IRM config: new» for zero, else «IRM config: existing `<address>`», which the factory reuses.

   Stop if the kind needs code the tree lacks: a deploy base, an oracle contract or a `ForkCollateralIssuer<Issuer>`. That is code to write first, not a launch.
3. **Parse the export** into the parameter list per market (parameters.md).
   - On Hoodi, the values come from the mainnet column of the same market, and the testnet rows from the analog. In analog case 2, they come from the script whose structure the new one takes. Name that script in the report.
   - List the unconfirmed rows and the warnings; they don't stop prepare.
4. **Scripts.** Write `script/deploy/<network>/markets/<script name>.s.sol` by its analog:
   - the same structure, imports and comment density, without draft or review notes;
   - all of its own values in its own file, as the analog has them: no base that holds the values of several markets;
   - each value from the parameter list, in Solidity units: durations in time units, 1e18 values in `ether` or `e18`, other scales with digit separators, as the analog writes them;
   - the vault's name and symbol by networks.md;
   - every other field the export lacks from the analog, listed in the report under «Not in the export»;
   - no `getDeployment()` and no `MarketDeploymentRecord` import;
   - rates the export gives as a multiple of an APR: the APR as an `int256` local with its source and date in a comment, and each rate as its multiple of it, as `DeployWethWstethMainnet` writes `stethAPRma90`. The APR is each row's value over its multiple, and the rows must agree. Its source and date come from the export. When the export gives none, or a source that isn't public, ask the person in a CHECK block for a public one, such as a public URL or the on-chain read, and its date, before writing it: the script is public, so never write an internal page's link or name into it.

   A trailing anchor oracle's seed range is set from today's source price:
   - read the price as the oracle reads it, for example `convertToAssets` of a vault source, scaled to the price's decimals, into `logs/seed-range.log`;
   - propose ±1% around it, each bound rounded to the nearest 0.001, as the analogs have it, with the days until the price leaves the range at the source's rate over the last 90 days (the same read 90 days back);
   - ask the person in a CHECK block, whose reply is «ok» or the range to use, before writing it.
5. **Adding a market.** Make the edits «Adding a market» lists, by reference to that section:
   - the import in `test/fork/helpers/ForkNetworks.sol`;
   - the `test-fork-<network>-<slug>` target and its `FORK_TARGETS` entry in the Makefile, written as the analog's. Check it with `make -n test-fork-<network>-<slug>`;
   - an entry in `_onlyOnOneMarketPerKind` when no listed market has its kind, the four together, as «Adding a market» says;
   - a test in `test/deployment/` where the analog, or this network's script on the same base, has a test of its own there (`TrailingAnchorMarketScripts.t.sol`), written as that one.
6. **Shared registry.** Markets of the launch that share a new registry get the same `guardianGroup` and committee: the first market's deploy creates the registry, and each later one from the same deployer takes it. A registry that exists already is shared by its address in `c.market.guardianSignals`, as the Hoodi scripts have it.
7. **State tests.** In `test/state/<Network>State.t.sol`, per market:
   - a `Market` variable, assigned in `setUp` by `_testMarket(new <script>(), "<pair>")`, in the motion's order, under the comment "Deployed and activated in the test until their records.", with one `_activateMarkets()` after the last: until the records, the suite deploys the markets from their scripts from one address, as the deployer sends them, and activates them by their motions in one objection window. A suite without `_testMarket` gets it as `HoodiState.t.sol` has it;
   - `test_<pair>_oracle`, `test_<pair>_controller` and `test_<pair>_vault`;
   - where the suite tests each registry (mainnet), a new registry's test: named by the first market's pair, or by its group when shared (`test_<group>_guardianSignals`), on the registry of that market's struct. Its delegates are skipped (`getGuardians` and `getDelegate`, with the guardians checked by `isGuardian`): the guardians set them after the deploy, and stage 5 checks those that stage 3 found;
   - where the suite tests each IRM config (mainnet), a new config's `test_<pair>_irmConfig` with the script's curve, on the market's `irmConfig`;
   - expected values from the script, in Solidity units, with helper arguments by name, for the state after the activation: before the records `setUp` activates the markets by their motions, after them it enacts the pending motion;
   - an oracle of a kind with no helper gets one beside the others, and an existing inline check of that kind switches to it. A helper checks or skips every view, since `checks` fails on a view it neither checks nor skips. A view that moves by itself is checked by the relations that its contract's spec states between views read in the same block, as `_centrifugeNavOracle` does, and skipped only where no relation bounds it. A suspension or pause state is checked idle;
   - a suite without the `Feeds` struct, a token or a helper that the new tests need gets it: `Feeds`, tokens and the controller, vault and oracle helpers as `HoodiState.t.sol` has them; registry and IRM config helpers from the suite's own checks of an activated market, with the registry from the market's struct where it has that field. Activated markets keep their inline checks;
   - a price source the oracle reads goes into `Feeds`, unless the suite names it already;
   - the contract's NatSpec names the new markets and says that `setUp` deploys and activates them until their records.

   In the shared tests, add each new market's rows after its activation, by its `Market` variable, as [references/fork-check.md](references/fork-check.md) item 4.6 lists them.
8. **Motion script.**
   - Path: `script/motions/<network>/pending/<YYYY_MM_DD>_Activate<Pairs><Network>.s.sol`, dated today. `<Pairs>` joins the script names' pair parts in order, writing a shared loan token once: `Abc<Coll1>` and `Abc<Coll2>` give `Abc<Coll1><Coll2>`.
   - Shape: the newest motion script's, as a pending one has it: `chainId()` and `_motions()` only, with one `ActivateMarketMotions.motion(new <Script>().recordedActivationParams())` per market, in order.
   - NatSpec: "Activates the <Network> <markets> markets with the choices of their deploy scripts.", or "the <Network> <market> market with the choices of its deploy script." for one market. `<Network>` is `Hoodi` or `mainnet`; markets are named by their tokens' mainnet symbols (`ABC/xyDEF`), joined by «and».
9. **Format and test plan.**
   - Run `forge fmt` on the Solidity files you edited.
   - Add the new markets to the network's state line of `TEST_PLAN.md` as deployed and activated in the test until their records, and add the lines of new tests.
   - Run `make test-plan && make test-plan-check` into `logs/fmt-test-plan.log` → exit 0.
10. **Rehearse.**
    - Run `forge build` and the format check of `AGENTS.md`, appending the format check to `logs/fmt-test-plan.log` → exit 0.
    - Check each audit commit as launch.md stage 1 item 3 does, into `logs/sources.log`.
    - Run `NO_COLOR=1 forge test --match-path test/state/<Network>State.t.sol --fork-url "$<RPC var>" -vv` into `logs/state-test-network.log` → expect 0 failed, and none of the new tests skipped.
    - Run the `test/deployment/` file you added tests to, into `logs/deployment-test.log` → expect 0 failed.
    - Run [references/fork-check.md](references/fork-check.md) with the deployer, saving into `launch/<network>-<slugs>/saved/` and `logs/`, and fund a Preseeder shortfall on the fork.
    - After the fork check, read the gas price into `logs/funds.log` → the funding, as launch.md stage 1 item 4 computes it.
11. **Report and PR description.** Write both by [references/report.md](references/report.md); the report has the sections of stage `P`. A Preseeder shortfall is its ⚠️ row: a person funds it before stage 2's records push. The PR description says that «merge gate, no pending motions» stays red until stage 5, and that until the records commit «enact the pending motion on a fork + regression» skips the Safe transaction with a notice and leaves the script out of the enactment, while its state test deploys and activates the markets.
12. **Hand off.** Pack the archive (SKILL.md, Archive). Then print, last, as Markdown outside a code block, and wait for nothing:
    ````markdown
    **Next steps**

    Commit and push:
    ```bash
    git add <each path>
    ```
    ```bash
    git commit -F - <<'EOF'
    <the message>
    EOF
    ```
    ```bash
    git push origin <branch>
    ```

    - Open a PR `<branch>` → `develop`, its description `<pr.md, absolute path>`.
    - Keep the launch commit `<the HEAD, in full>`, the report `<prepare-<network>.md, absolute path>` and the archive `<its absolute path>`.
    - Then run launch's «check».
    ````

    - The message is `feat(deploy): <the markets> on <Network> before their launch`, or `… before its launch` for one market.
    - With nothing to commit and the branch pushed at HEAD, the commit-and-push part goes.
    - With a commit to make, the launch commit is «the commit you push».
    - On No-go, the block lists the report's ❌ rows and Not checked lines in place of the commit-and-push part and the last line.
