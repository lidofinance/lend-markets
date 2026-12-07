# launch

Runs a prepared launch on one network in five stages. Each run runs the one step the person names, after checking its preconditions on the branch and the chain, and stops with its report ([references/report.md](references/report.md)). The person at the terminal is the operator. Stages 3 and 4 also need a Safe signer, and stage 5 a person who can merge.

Inputs; ask for any that is missing:
- the network, `hoodi` or `mainnet`;
- the launch branch; at stage 2 also its commit;
- the deployer's address, and at stage 2 the name of its Foundry keystore;
- the parameters export, a file path, for stages 1–3 and 5;
- the audit commit of each contract the launch deploys that no Diffyscan config of the network pins yet (a new oracle kind): the person names it;
- on mainnet at stage 3: the forum post.

The person clones lend-markets on the launch branch and starts you in the clone. The launch folder is `launch/<network>-<slugs>/` in it, which the repo ignores. The reports, logs, the batch, the signer guide and the diffyscan clone go there. In commit subjects, `<Network>` is the network's prose name (networks.md): `Hoodi` or `mainnet`.

## Set up
Do this once per folder; check it on every run.
1. Check that `forge`, `cast`, `anvil`, `uv` and `git` run; install a missing one yourself (Foundry's `foundryup`, uv's installer). Check that the current folder is a clone of `lidofinance/lend-markets` on the branch, and run `git submodule update --init --recursive --jobs 8`. It takes a while; go on meanwhile.
2. Copy `.env.example` to `.env` (networks.md). ACTION, operator: fill in, in an editor, the network's RPC variable with an archive RPC, `ETHERSCAN_API_KEY` and `GITHUB_API_TOKEN`.
3. Check each key: set, on one line only (a key missing or on two lines stops the run until the operator fixes `.env`); `cast chain-id` on the RPC is the network's; `cast balance <deployer> --block 1` answers; the GitHub API answers 200 with the token.
4. Run `git fetch origin` and check that the clone is clean and at `origin/<branch>`; at stage 2 that is the commit the operator gave. A dirty or diverged clone stops the run, except at «resume the deploy» in the clone of a stage 2 that stopped after its deploy (a market of the launch has a folder in `broadcast/` whose first transaction has a receipt on the network; a fork check's leftover has none). Its uncommitted records are redone from the broadcasts, so set them aside with `git stash push --include-untracked -m "stage 2 records, redone on resume"` and name the stash in the report. After the records commit, compare each stashed file with HEAD: equal, or with later additions only. Then drop the stash yourself.
5. Find the network's script in `script/motions/<network>/pending/` → the markets, in its order. If there is none, look in `enacted/` for this launch's script: that means stage 5 is done.
6. Run `forge build`.


## The step
The person's request names one step. Run that step only, never another in its place:
- «check»: stage 1;
- «deploy»: stage 2, which runs stage 1's check first;
- «resume the deploy»: stage 2's item 5, in the clone that deployed;
- «prepare the activation»: stage 3;
- «pin the motion ids»: stage 4's pin;
- «enact and close»: stage 4's pre-enact check, then stage 5.

A request that names none of them stops: ask for one. Before the step, read, never from the reports:
- `isRecorded()` of each market script (`forge script <script> --sig "isRecorded()"`);
- the deployer's nonce on the network;
- `motionIds()` and `findOnChain()` of the motion script. Before every market is recorded, `findOnChain()` reverts `NothingToActivate()`: no motion is in flight. After, it gives 0 for a market whose motion is not in flight;
- `market(<id>)` on the core for each recorded market.

| Step | Preconditions |
|---|---|
| check, deploy | no records; deployer nonce 0 |
| resume the deploy | no records; deployer nonce above 0; this clone's `broadcast/` holds transactions from the deployer that are on the network |
| prepare the activation | records committed; no market on the core; no motion in flight; no ids pinned |
| pin the motion ids | motions in flight; no ids pinned |
| enact and close | the script in `pending/`; ids pinned and their motions in flight, or every market on the core |

An unmet precondition stops the run: report what you read and the step it fits. Ids pinned, no motion in flight and no market on the core mean the motion was objected or cancelled: report it; if the person says so, unpin the ids in a commit, and the next step is «prepare the activation». The script in `enacted/` means the launch is done: report the state.

Say the step before you start it; the report's title names the stage (report.md).

## Stage 1: check
1. Parse the export (parameters.md).
2. Run [references/fork-check.md](references/fork-check.md) in the clone, saving into the launch folder's `saved/` and into `logs/` (SKILL.md, Logs). A Preseeder shortfall doesn't stop it: fund it on the fork. Its parameter comparison:
   - on mainnet: an unconfirmed row is ❌; also compare each market with the Hoodi script of the same market: `getDeployConfig()` and `getActivationMotionConfig()` of both (`forge script <script> --sig <function>`), into `logs/configs-<slug>.log`, must be equal except in testnet rows;
   - on Hoodi: compare with the mainnet column; testnet rows that differ are 🧪, unconfirmed rows are ⚠️.
3. **Audit commit.** For each contract the launch deploys (the proxies, the oracle implementation, an IRM config), the audited commit: the one the example market's Diffyscan configs (networks.md) pin for it, else another config of the network that pins it (`diffyscan/<network>/*.yaml`), else the one the person named. Run `git diff --stat <commit> HEAD -- <its sources>` into `logs/sources.log` → expect empty. Its sources are the paths of `.metadata.sources` in `out/<Contract>.sol/<Contract>.json`, each `lib/<x>/…` path given as its gitlink `lib/<x>`. A difference, or a contract with no audited commit, is ❌: Diffyscan at stage 2 could not record it.
4. Read the gas price, into `logs/funds.log` → the funding: deploy gas × gas price × 2, less the deployer's balance, in ETH rounded up to 3 decimals.
5. Report by report.md, which says Go or No-go. A resumed stage 2 reads the audit commits and the funding from it, and each market's addresses, gas and nonce before it from `saved/fork/`.

## Stage 2: deploy
1. **Check again.** In the background, clone into the launch folder `lidofinance/diffyscan` at its latest release tag (`uv sync --locked --group dev`), for item 9.2; a clone already there is checked out at that tag. Run stage 1 in this session, unless this session ran it within the hour at the same branch head; it writes `stage-1-<network>.md`, replaces `saved/` and logs as the step «check» does, into `launch/<network>-<slugs>/logs/check/` (SKILL.md, Logs). A no-go stops the run here with its ❌ rows and Not checked lines. On Go, CHECK, operator (`go`): the block names `stage-1-<network>.md` and its ⚠️ rows, gives the funding and the shortfall, and asks for «go». Anything else stops the run.
2. **Keystore.** If `~/.foundry/keystores/<keystore>` is missing, ACTION, operator: `cast wallet import <keystore> --interactive`, with the deployer's private key and a password. Then CHECK, operator: `cast wallet address --account <keystore>` prints the deployer; the reply is «ok» if it does. Read the deployer's nonce → expect 0.
3. **Funding.** If the funding is above 0, ACTION, operator: send it to the deployer. Then check the balance → expect at least deploy gas × gas price × 2.
4. **Deploy.** ACTION, operator: one line in a subshell that does three things:
   - goes to the clone by its absolute path;
   - loads `.env`;
   - runs `forge script <script> --rpc-url "$<RPC var>" --sender <deployer> --account <keystore> --broadcast --slow` for each market in order, joined by `&&`.

   The operator enters the password at each prompt and sees «ONCHAIN EXECUTION COMPLETE & SUCCESSFUL» once per market. The block also says: «If the line stops, or this session ends, don't run the line again: start a new session, which resumes from `broadcast/`.» Until the records are committed, a second run deploys the markets again.
5. **Resume**, the step «resume the deploy», when a deploy stopped. Skip items 1–4: the fork check needs nonce 0. In order:
   1. Ask item 1's CHECK again from `stage-1-<network>.md`, without a fork, then item 2's CHECK.
   2. Funding: the gas of the markets left, from `saved/fork/`; item 3's ACTION if the balance is short.
   3. The audit commits from `stage-1-<network>.md`; if it lacks them, run stage 1's item 3 alone.
   4. For each market in order:
      - a broadcast whose every transaction has a receipt with status 1 on the network (`cast receipt <hash> --rpc-url "$<RPC var>"`, not the file's own) → deployed; record it, never deploy it again;
      - a broadcast with transactions missing a receipt → ACTION, operator: its command again with `--resume`;
      - no broadcast → ACTION, operator: its command alone, only if the deployer's nonce equals the nonce before it in `saved/fork/`. Otherwise stop for a person.
6. **Per market.** Each item's commands and output go into `logs/network-<slug>.log`.
   1. Every transaction in `broadcast/<script>/<chain id>/run-latest.json` has a receipt with status 1 (`cast receipt --async`) → the first and last blocks.
   2. The market params hash to `marketId()` of the controller, as in fork-check.md → the market id and the addresses.
   3. They equal the addresses of its broadcast in `saved/fork/`, but a new IRM config's, which the factory creates from its own nonce: that one is the factory's `getAdaptiveCurveConfig(<the curve>)`. Its first transaction's nonce equals the nonce before it there.
   4. `price()` of the oracle answers.
   5. `previewPreseed(<vault>)` on the Preseeder → its preseed, read on the network.
7. **Verification.** Each contract the broadcasts created (each receipt's `contractAddress`, each transaction's `additionalContracts`) is verified on the explorer, by its `getsourcecode` API. Verify any that isn't with `forge verify-contract`, its constructor arguments read from its creation transaction.
8. **No roles left.** The deployer holds no role in any contract of the launch: `hasRole(<each role>, <deployer>)` is false on each contract of the launch that answers `supportsInterface(0x7965db0b)` (AccessControl). A trailing anchor oracle's deployer renounces its admin at the deploy (`DeployTrailingAnchorMarketBase`). Each proxy's admin (`proxy__getAdmin()`) is the protocol's Agent.
9. **Records**, in the clone on the branch:
   1. For each market: its addresses into the state test in place of its `_testMarket` call (and `_activateMarkets()` out once none is left), its activated rows checked there, and its record into its script (fork-check.md 4.6–4.7); the test's NatSpec and its `TEST_PLAN.md` line say «deployed, activated by the pending motion»; its broadcast copied to `broadcasts/<network>/<slug>.json`. Once the markets are recorded, the suite's `setUp` enacts the pending motion in process, so the state test passes on the network with the activated values. A new registry's delegates stay skipped until stage 5 (prepare.md, step 7): replace an expectation of zero delegates with that skip.
   2. Diffyscan, pinned to each contract's audit commit from stage 1. A config takes the newest audit commit of its contracts when the others' sources are equal there; else split it.
      - Hoodi: `diffyscan/hoodi/<slug>.yaml` as the example market's has it: the contracts its broadcast created, an IRM config it created as `AdaptiveCurveConfig`, the example's `dependencies` at the audit commit's submodule pins.
      - mainnet: the example market's split: `<slug>.yaml` with the proxies, `<slug>-price-feed.yaml` with the oracle proxy and implementation, and `<slug>-irm-config.yaml` if its broadcast created a config. Each takes its counterpart's `dependencies`, plus each pin that the new contracts' imports resolve to.
      - A registry the launch created goes into the configs of the market that created it.
      - Run `uv run diffyscan --yes <absolute path>` for each from the diffyscan clone (item 1). Set `REMOTE_RPC_URL` to the RPC, `ETHERSCAN_EXPLORER_TOKEN` to `ETHERSCAN_API_KEY`, and `GITHUB_API_TOKEN` → expect «Bytecodes fully match» for each contract. Copy each run's `digest/<time>/` folder to `logs/diffyscan-<config>/<time>/`; the report reads the newest.
      - A code diff stops the run. Never change the commit to make it pass.
   3. Run `forge build && NO_COLOR=1 forge test --match-path test/state/<Network>State.t.sol --fork-url "$<RPC var>" -vv` into `logs/state-test-network.log` → `0 failed`, none of the launch's tests skipped. Check in `git diff` that each shared test fork-check.md 4.6 lists has a row per market: a missing row of a per-market view passes too.
   4. Run `make -k test-fork RUN=<network> RPC_URL="$<RPC var>"` into `logs/fork-suites-network.log` → `0 failed` in every market.
   5. On a fresh anvil fork, its block (`cast block-number`) first in `logs/phase-a-enact.log`, with a Preseeder shortfall funded on it as fork-check.md item 6 does: `enactOnNode()` of the motion script, then `make -k test-fork RUN=<network>` and the state test against it, into `logs/phase-a-enact.log`, `logs/phase-a-fork-suites.log` and `logs/phase-a-state-test.log` → `0 failed`. This is the motions CI's phase A, before the Safe signs.
   6. `forge fmt` on the Solidity files you edited, then `make test-plan && make test-plan-check` and the format check of `AGENTS.md` into `logs/fmt-test-plan.log` → exit 0.
   7. `git status --short` → only the scripts, broadcasts, Diffyscan configs, the state test and `TEST_PLAN.md`.
10. **Preseeder.** Its balance in each loan token is at least the preseed total. If less, ACTION, a person: send the difference, given as a decimal and in units. Then check again. The push below starts the motions CI, which enacts on a fork.
11. **Commit and push.** Commit `chore(deploy): record <the markets> on <Network>`. ACTION, a person with push rights: `git -C <the clone> push origin <branch>`. Check `git ls-remote` → the commit.
12. **Refund.** CHECK, operator (`funder`): the wallet that funded the deployer; the reply is its address. The block lists, as a cross-check, the senders of the incoming ETH transfers to the deployer from the explorer's API (`module=account&action=txlist`); a reply that is none of them is said in the next block. Then ACTION, operator (`refund`): one line in a subshell that loads `.env` and runs `cast send <that address> --value <the balance − 21000 × 2 × gas price> --gas-limit 21000 --gas-price <2 × gas price> --account <keystore> --rpc-url "$<RPC var>"`. Then check the balance → below 21000 × 2 × the gas price of the block.
13. **Report and explorer.** Write `stage-2-<network>.md` by report.md, each creation transaction linked to the explorer. Check its «created by» rows yourself first:
    - the oracle proxy and implementation were created by the deployer;
    - the controller, vault, a new IRM config and a new registry were created in a transaction from the deployer to the market factory or the IRM config factory;
    - all in the blocks of the launch's broadcasts;
    - a contract an earlier market of the launch created comes from that market's broadcast;
    - a contract from before the launch was created before the launch's first block (`cast code <address> --block <first − 1>` is not empty), and matches an earlier market in the state test.

    Then CHECK, a person (`explorer`): each address in the report's Addresses and each row of On the network, on the explorer. The reply is «ok» or the rows that differ.
14. Print the block of stage 5 item 11 with the addresses, the motion line empty. Stop: the next step is «prepare the activation».

## Stage 3: activation prep
1. **Preconditions.** Check them all, then stop once with every one unmet: the result is «waiting — <the preconditions>», with an ACTION per precondition to the people it names and its values in full. A new session resumes. This is the exception to «Stop at the first failed check».
   - The latest check run «enact the pending motion on a fork + regression» of the branch's head is `success`.
   - The Preseeder holds at least the preseed total per loan token: `previewPreseed(<vault>)` of each market on the network, summed per loan token.
   - Mainnet, per registry a market's broadcast created: `getGuardians()` and `getHeartbeats()` → each guardian's delegate is the export's, and its heartbeat's timestamp is after that of the deploy's first block. The ACTION goes to the guardians.
   - A trailing anchor oracle (mainnet): CHECK, operator: the keeper's address. Then an `AnchorUpdated` log of the oracle since the deploy, from a transaction the keeper sent. The ACTION goes to the keeper's owner.
2. **Safe queue.** Read `getOwners()` and `getThreshold()` of the activation Safe. CHECK, operator: its queue in the Safe UI is empty. The reply is «ok» or «queued: <next free nonce>», which gives `NONCE`.
3. **Safe transaction.** Run `make motion-safe-tx MOTION=<the motion script> [NONCE=<n>]` → the Safe, nonce, to, operation, data, domain hash, message hash and safeTxHash. Expect the activation Safe. Write the Transaction Builder batch, the log line that starts with `{"version"`, to `activation-batch-<network>.json` in the launch folder.
4. **Decode.**
   - The Safe's `getTransactionHash(<to>, 0, <data>, <operation>, 0, 0, 0, 0x0, 0x0, <nonce>)` equals the safeTxHash.
   - The `data:` line of the step «the Safe transaction» in the CI job of the preconditions equals the data.
   - For several markets, `to` is MultiSendCallOnly 1.4.1, Safe's canonical deployment (`safe-global/safe-deployments`), by delegatecall (operation 1), and its `multiSend` data packs exactly the batch's calls; for one market, `to` is Easy Track by call (operation 0).
   - Decode each call: `cast calldata-decode "createMotion(address,bytes)"`, then `cast abi-decode` of the motion calldata as `ActivationParams` (`script/lib/MarketDeployer.sol`). Check each field on mainnet against the forum post's raw text (`<forum>/raw/<topic id>`), and a field the post lacks against `main` of `lidofinance/docs`, saving both reads into `logs/activation-input.log`. On Hoodi, check it against the records and the values the deploy scripts set.

   A field that differs stops the stage.
5. **Signer guide.** Write it ([references/signer-guide.md](references/signer-guide.md)).
6. **Report** by report.md.
7. **Sign.** ACTION, operator: send `signer-guide-<network>.md` and `activation-batch-<network>.json` to the Safe signers. Then ACTION, a Safe signer: open the Safe UI's Transaction Builder for the Safe, import the batch from the launch folder, check the transaction by the signer guide, then sign, or propose. The block names the signers and the threshold. Its «done» is not checked here: stage 4 checks the execution.
   - ACTION, the other Safe signers: open the queued transaction, check it by the signer guide, and sign until the threshold; the last one executes. The report's Result names this step.
   - Stop: the next step, after the execution, is «pin the motion ids».

## Stage 4: motion ids
1. Run `findOnChain()` → each market's motion id, none 0. `getMotion(<id>)` on Easy Track → its `creator` is the activation Safe. The transaction of its `MotionCreated` log, in its `snapshotBlock`, is the Safe's execution.
2. Pin them in `motionIds()` of the motion script, still in `pending/`. End its contract's NatSpec with «: motion <id>.», or «: motions <id>, <id>.», as the enacted scripts do.
3. Run `forge fmt`, and the state test on the network (`NO_COLOR=1 … -vv`, into `logs/state-test-network.log`) → `0 failed`: its `setUp` enacts the pinned motions in process. Then, on a fresh anvil fork, its block first in `logs/phase-b-enact.log`, run `enactOnNode()` → it enacts the real motions in flight. Then `make -k test-fork RUN=<network>` and the state test against that fork, into `logs/phase-b-enact.log`, `logs/phase-b-fork-suites.log` and `logs/phase-b-state-test.log`. This is phase B.
4. Commit `chore(motions): pin the <markets> activation motion on <Network>`, or «motions» for several. ACTION, a person: push. The motions CI runs phase B on the real motions; wait for it → `success`.
5. Read `getMotion(<id>)` → the latest `startDate + duration`, in UTC: the end of the objection period. Report by report.md. Stop: the next step, after that time, is «enact and close».
6. **Pre-enact check**, on a run after the objection period ends:
   - `getMotions()` still has every motion: none was objected;
   - ACTION, a person: run the `motions` workflow by hand (Actions → motions → Run workflow, on the branch, with the script's path); wait for it → `success`. A `StalePrice` revert on its fork means the price source is late: wait for its next update and run the workflow again;
   - ACTION, a person: enact each motion by its id in the Easy Track UI, from a wallet with ETH. After «done», go on to stage 5.

## Stage 5: close
1. On chain:
   - `getMotions()` holds none of the launch's motion ids;
   - each market is on the core, with `lastUpdate` non-zero and `fee` the activation's;
   - `getPauser(<controller>)` is the pauser, and `isPauserLive(<pauser>)` is true.

   If the ids were never pinned, take them from Easy Track's `MotionCreated` logs since the records' first block: the activation factory's, created by the activation Safe, with each market's motion calldata. Pin them as stage 4 does.
2. Move the motion script to `script/motions/<network>/enacted/`.
3. In the state test:
   - mainnet: each new registry's test checks its delegates, read now on the network (`getGuardians()`) and equal to the export's, in place of their skips;
   - the test's NatSpec and the `TEST_PLAN.md` lines: activated, with the motion ids.
4. Parse the export (parameters.md). Read each market's values from the network and compare them with the parameter list, as fork-check.md items 9–10 do on the fork → the report's Parameters rows.
5. Run the state test on the network (`NO_COLOR=1 … -vv`, into `logs/state-test-network.log`) → `0 failed`: with no pending script, it checks the chain as it is. This is phase C.
6. Run `forge fmt`, then `make test-plan && make test-plan-check` and the format check into `logs/fmt-test-plan.log` → exit 0. `git status --short` should list only the motion script, the state test and `TEST_PLAN.md`.
7. Commit `chore(motions): <the markets> activated on <Network>`. ACTION, a person: push. Wait, up to an hour, for the `motions` workflow's check runs of the commit → the motion job `skipped` (no pending script) and «merge gate, no pending motions» `success`. List the other workflows' runs of the commit as report rows; they don't hold the close.
8. ACTION, a person: run the `ci` workflow by hand on the branch (Actions → ci → Run workflow). Its fork suites run on the activated markets at the latest block. Wait → `success`. A failure in a market of the launch or in its deployment tests stops the close; one elsewhere is a ⚠️ row.
9. Write the report by report.md, and `pr-<network>.md` by its format for the launched state.
10. ACTION, a person who can merge: replace the PR description with `pr-<network>.md`, then merge the PR with «Squash and merge» in the GitHub UI, which signs the squash commit.
11. Write `result-<network>.md` and print it as Markdown outside a code block:
    ```markdown
    **Result**

    **ABC/xyDEF**
    - Market id: `<id>`
    - Oracle: `<address>`
    - Controller: `<address>`
    - Vault: `<address>`
    - IRM config: `<address>`
    - Guardian registry: `<address>`
    - Activation motion: <id>
    ```

    One `**ABC/xyDEF**` and its list per market, values in full.
12. Print «LAUNCH DONE».

## If something goes wrong
- Before the deploy: fix the branch, and run stage 1 again.
- After the deploy, before the Safe signs: a wrong value means a new deploy and a new launch. The deployed contracts stay inert.
- A motion in flight: the activation Safe calls `cancelMotion(<id>)` on Easy Track.
- After the activation: the steward freezes the market, and the pauser committee pauses its controller.
