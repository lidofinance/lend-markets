# Reports and person steps

## Report
One per run: `prepare-<network>.md`, `stage-<n>-<network>.md`; «deploy» writes stage 1's for its item 1 and stage 2's from its item 2; «enact and close» writes stage 5's, with stage 4 item 6's checks first. An earlier run's report is renamed `<name>-<its start, UTC, YYYYMMDDTHHMMZ>.md` first.

Never in it: person-step blocks and replies, Set up (launch.md) but a resumed stage 2's stash, prepare's step 1, `.env`, clones, builds, commits and pushes and their checks, how the run went. Of the step's preconditions, only stage 3's go in: they are its checks. A failure in what stays out stops the run with «FAIL — <what>» in the session.

```
# <Network> launch · <markets> · <prepare | stage <n> of 5: <name>>

- <Fork: <network>, block <n> | Network: <network>, block <n>>, one bullet per fork, its block from its log (`fork.log`, `phase-a-enact.log`, `phase-b-enact.log`), and per network read, its block the latest when the report is written
- Started: <UTC time>
- Branch: `<branch>` at `<commit>`
- Deployer: `<address>`

## Addresses
## Result
## Decide before <the next person step>
## Checks
## Parameters
## Roles and proxies
## On the network
## Guardians
## Activation input
## Not checked
## Skill differences
## Names
```

Leave out a section the stage doesn't have. Headings go no deeper than `###`; a group inside a section is a bold line. A market is named by its tokens' mainnet symbols, `ABC/xyDEF`.

### Rows
`- [ ] <mark> <label>: <value>`
- Marks: ✅ as expected; ❌ differs; ⚠️ a person decides, where named below; 🧪 on Hoodi, a testnet row (parameters.md) whose value differs from mainnet's. Such a row is 🧪, never ⚠️: its value is Hoodi's own.
- Sub-lines, one fact each:
  - under ⚠️: its reason, such as the export's status in words or the shortfall;
  - under ❌: `export: <value>` for a parameter, else `expected: <value>`; where the value is as expected but the row fails anyway, such as an unconfirmed parameter on mainnet, its reason instead;
  - under 🧪: `mainnet: <value>`, the export's mainnet column, as the last sub-line, a list's items nested under it;
  - under a balance: `needs: <value>`, with how it is computed; when short, `funding: <the difference>` too;
  - a list: one sub-line per item.
- Values readable, by Formats. A ❌ row whose value reads the same as its `export:` or `expected:` shows both raw.
- A label says in words what the row checks, such as «IRM config»; a call with its arguments stays in the log, and no `<…>` of this skill is left in it.
- Addresses in full, but in Roles and proxies: there an address the state test's log names, `0x… (<name>)`, shows as `` `<name>` ``, and Names gives its address.
- Every row comes from a log of the run (SKILL.md, Logs), or from the script for the values only a script holds, such as the APR's source. A check with neither has no row: it goes under Not checked, `- <check>: <why>`; a parameter as `ABC/xyDEF · <label>: <why>`.

### Sections
- **Addresses** (P, 1, 2). P and 1: «The deploy on the fork from nonce `<n>`; the deploy on the network from that nonce gives the same addresses, but a new IRM config's, which the factory creates from its own nonce.» 2: «From the broadcasts on the network.» Then per market `**ABC/xyDEF**` and a list, values in full: Market id, Oracle, Oracle implementation, Controller, Vault, IRM config, and Guardian registry when the launch creates one.
- **Result**: three bullets, then one per thing the next stage waits for:
  - `**<status>**` and what it allows or waits for. Prepare and stage 1: Go if no row is ❌ and Not checked is «None», else No-go. Later stages: Stopped on a FAIL; Waiting when stage 3's preconditions are unmet; Done when no row is ❌, else «Done, with problems», which holds the next person step; each with the next step;
  - «Problems:» none, or one sub-line per ❌ row, `ABC/xyDEF · <label>: <value>` for a market's row, else `<group> · <label>: <value>`, with its `export:` or `expected:`;
  - «Not checked:» none, or their count.

  A resumed stage 2 names its stash (launch.md) in the status bullet.
- **Decide before <the next person step>**, in any stage with ⚠️ rows or a prose requirement of the export: the deploy (P, 1), the signing (2, 3), the enactment (4), the merge (5). One box per group of ⚠️ rows that share a reason, then one box per requirement the export states in prose (parameters.md). A shortfall is a box «Fund <whom> with <amount>», even when a later step funds it; any other ⚠️ row that waits for a later step, such as a delegate set after the deploy, or a stage 3 «waiting» row, which the Result lists, gets no box:
  ```markdown
  - [ ] <the reason>:
    - `<field>`:
      - ABC/xyDEF: <value>
      - ABC/xyGHI: <value>
    - `<field>`: <value> in each market
  ```
  A value goes once with «in each market» when every market has it, else one sub-line per market.
- **Checks**: the steps the run ran, in their order (launch.md, prepare.md, fork-check.md). Each step with checks is a bold group: its bold name, else a few words for what it checks (`Fork suites`), with ` · ABC/xyDEF` for a market's. One row per result the step names after `→` and per condition it states, the value from the step's log. Only the rows a section below defines (Parameters, On the network, Guardians, Activation input) go there; the step's other results stay here. A step the run skipped has none. Marks: ✅ the step's expected result, or a value with none expected (gas, blocks, a time); ❌ another; ⚠️ where the step says the result doesn't stop the run, such as a Preseeder shortfall before stage 2 or a `ci` failure outside the launch, and the deployer's funding above 0 before stage 2; an unmet stage 3 precondition is ⚠️ «waiting for <whom>». A test's value: `<n> passed, <n> failed`, skipped where any; a failed test's name as a sub-line. A run over every market sums them, with each failed market as a sub-line. The audit commit check (launch.md stage 1 item 3) is one row per contract, «<Contract>: code = audited», with three sub-lines: `audited commit:` the commit in full, or none; `commit from:` what the Diffyscan config that pins it covers, such as «the Diffyscan config of the deployed ABC/xyDEF market», or «named by the person»; `changes since:` none, or each changed source. It is ❌ with no audited commit or with changes, these sub-lines in place of `expected:`.
- **Parameters** (P, 1, 5): one line on where the values were read, on the fork after the enactment or on the network, and on Hoodi what 🧪 and `mainnet:` mean. Then per market `### ABC/xyDEF`, in prepare a line «Analog: `<script>`», and the export's section headings as bold groups, nested headings joined by ` · `. One row per mapped row of the parameter list, in the export's order, never merged or dropped: its label is the export's, its value the chain's from `logs/parameters-<slug>.log`, its expected value the parameter list's from `logs/parameter-list.log` (Hoodi: the mainnet column). An unconfirmed row is ⚠️ in prepare and on Hoodi, ❌ on mainnet from stage 1; words that contradict the raw value give ⚠️; a mainnet delegate before stage 3 is ⚠️ «set after the deploy». Then:
  - **Not in the export**: vault name, symbol, steward, pauser and any other field from the analog: in prepare ✅ when equal to the analog's (the vault's name and symbol: to networks.md's pattern), at stages 1 and 5 when equal to the market script's. The seed range, `<low>–<high>` from the script, with `basePrice()` as a sub-line, ✅ when `basePrice()` is inside it;
  - **APR**, where rates are multiples of an APR: «APR in the script», ✅ when every rate agrees with it; «APR source» and «APR date», ✅ when the script names them, else ⚠️; and per rate «`<multiple>` × APR = `<field>`»;
  - mainnet, stage 1: «Deploy config = `Deploy<Pair>Hoodi`'s, testnet rows aside», the same for the activation config, from `logs/configs-<slug>.log`.
- **Roles and proxies** (P, 1, 2, 4, 5): from the state test's log (fork-check.md item 8; on the network at stages 2, 4, 5). One line first: every role's admin role, where they share one; else an `admin role:` sub-line per role. Then per market `### ABC/xyDEF`, per contract of the market (oracle, controller, vault; mainnet: IRM config, registry) a bold group: for a proxy «Proxy admin», «Implementation», «Ossified»; then one row per role with its holders, or «Roles: none». A shared registry goes under its first market. A ✘ line of the log is ❌ with its `expected:`; a `⚠ … skipped` line of a role is ⚠️ «skipped by the state test».
- **On the network** (2), from stage 2 items 6, 7, 9.2 and 13, per created contract: «address = stage 1 rehearsal», for a new IRM config «= the factory's config for its curve», «created by the deployer» or «by the deployer's call to `<factory>`» (the tx in full, linked to the explorer), «verified on the explorer», «Diffyscan: bytecode = audited `<commit>`». Per market: «transactions mined, status 1» `<n> of <n>`, «market id = hash of its params = `marketId()`», «`price()` answers», «preseed», «deployer nonce before it = stage 1's».
- **Guardians** (3, mainnet), per guardian of a new registry: «delegate» = the export's; «heartbeat after the deploy».
- **Activation input** (3): per `ActivationParams` field and source, `<field> (<source>)`: mainnet the forum post's raw text, else docs `main` for a field the post lacks; Hoodi the records and the values the deploy scripts set. Plus «factory».
- **Not checked**: `- <check>: <why>`; after a stop, each check the run didn't reach, its why «not reached», a market's Parameters as one line; or «None».
- **Skill differences**: where this skill and the repo's docs differ (SKILL.md, Repo rules), and where the run departs from the skill, each with its reason; or «None».
- **Names** (P, 1, 2, 4, 5): «Addresses of the names above, as the state test records them.», then `` - `<name>`: `<address>` `` per name, sorted.

### Formats
| Value | Format |
| --- | --- |
| address, id, hash, tx, commit | full, in backticks |
| WAD ratio, bps | 12.5% |
| WAD multiplier | ×7 |
| token amount, balance | 1,234,567.5 ABC, by the token's `decimals()` and `symbol()` from `tokens.log`; where the run has none, read them into it |
| duration | 45 s, 10 min, 25 h 30 min; above 48 h in days, 7 d 12 h |
| ETH, gas, gas price | 0.012 ETH; 1,234,567 gas; 1.5 gwei |
| nonce, count, other integer, boolean | as read: 8, true |
| per-second rate | 1% a year: × 365 days, not compounded |
| per-second multiplier, such as `adjustmentSpeed` | 20 a year |
| oracle price | 1.234567 ABC per xyDEF |
| timestamp | 2026-01-31 17:24 UTC |

Round half up: percent to 4 decimals, prices to 6.

## Person steps
In the session only. One block, printed as Markdown outside a code block, then wait. A block uses only bold, lists, inline code and `bash` blocks: no headings, no tables.

````markdown
**Step <n> · <Action | Check> · <who>**

<the catalog's sentence>

1. <what the command does>:
   ```bash
   <command, absolute paths>
   ```
   - `<option>`: <what it does here>

- **Open:** <link>
- **Send:** <amount> <token> (<units>) to <address>
- **Expect:** <one value, in full>

**Reply:** <the catalog's reply>
````

- Only the parts needed. Values in full. Ask nothing else.
- Commands are a numbered list, in the order to run. Each item: one line on what the command does; the command in its own `bash` block, one block even over several lines; one sub-line per option it passes (`-a`, `--broadcast`), what it does here. A later command with the same options says «the same options as <n>» instead.
- A block whose commands read a `.env` variable starts with two items: `cd <the clone>`, and `set -a && . ./.env && set +a`, whose line says that it loads `.env` into this terminal without printing it, and that the values stay there until the terminal is closed.
- After «done», check as the catalog says. A CHECK answered otherwise stops the run.

| Step id | Who | Stage | Do | Reply | Then check |
| --- | --- | --- | --- | --- | --- |
| `fill-env` | operator | setup | Fill in `.env`. | «done» | each key set, one line |
| `parameters` | operator | setup | Give the parameters export, a Markdown file. | the file | the file parses |
| `seed-range` | operator | P | Approve the seed range. | «ok», or the range | — |
| `apr-source` | operator | P | Give the APR's source and date (export names none). | source and date | — |
| `go` | operator | 2 | Read the stage 1 report. | «go» | — |
| `keystore-import` | operator | 2 | Import the deployer's key into the keystore. | «done» | the file exists |
| `keystore` | operator | 2 | Check the keystore's address. | «ok» | nonce 0 |
| `fund-deployer` | operator | 2, resume | Send ETH to the deployer. | «done» | balance |
| `deploy` | operator | 2 | Deploy the markets, one command each, in order; if one stops, run nothing more: a new session resumes. | «done» | receipts |
| `deploy-resume` | operator | resume | Resume, or deploy alone, the markets left. | «done» | receipts |
| `fund-preseeder` | a person | 2, 3 | Send the shortfall to the Preseeder. | «done» | balance |
| `push-records` | push rights | 2 | Push the records commit. | «done» | `git ls-remote` |
| `funder` | operator | 2 | Give the wallet that funded the deployer. | the address | — |
| `refund` | operator | 2 | Send the deployer's ETH back to the funder. | «done» | balance |
| `explorer` | a person | 2 | Check each address in the report's Addresses and each row of On the network on the explorer. | «ok», or the rows | — |
| `forum-post` | operator | 3, mainnet | Give the forum post. | the link | — |
| `guardian-delegate` | guardians | 3, mainnet | Set the delegate, send a heartbeat. | «done» | Guardians rows |
| `keeper` | operator | 3, mainnet | Give the keeper's address. | the address | — |
| `keeper-anchor` | keeper's owner | 3, mainnet | Run the keeper. | «done» | `AnchorUpdated` |
| `safe-queue` | operator | 3 | Check the Safe's queue is empty. | «ok», or «queued: `<nonce>`» | — |
| `share-signing` | operator | 3 | Send the signer guide and the batch to the Safe signers. | «done» | — |
| `sign` | Safe signer | 3 | Import the batch, check it by the signer guide, sign. | «done» | — |
| `execute` | Safe signers | 3 | Sign to the threshold, execute. | «done» | motions in flight |
| `push-pin` | push rights | 4 | Push the pin commit. | «done» | `git ls-remote` |
| `motions-workflow` | a person | 4 | Run `motions` by hand. | «done» | the run |
| `enact` | wallet with ETH | 4 | Enact each motion. | «done» | markets on the core |
| `push-close` | push rights | 5 | Push the close commit. | «done» | `git ls-remote` |
| `ci-workflow` | a person | 5 | Run `ci` by hand. | «done» | the run |
| `merge` | merger | 5 | Replace the PR description, squash-merge. | «done» | merge commit |

## PR description
prepare's `pr.md`, by the repo's PR notes (AGENTS.md):

```
## Summary
- <one bullet per part: scripts, registry, pending motion, state tests, fork targets, deployment tests>

<CI jobs expected red, and those that end with a notice until the records>

Deployer: <address>

## Tests
- <each command, its result>
```

Stage 5's `pr-<network>.md`: the same for the launched state, no expected-red paragraph, stages 4–5's tests.
