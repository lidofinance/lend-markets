# Signer guide

Stage 3 writes `signer-guide-<network>.md` in the launch folder in this format, and the operator sends it to the activation Safe's signers. Every value is in full, and every link opens a public page: the forum post, the docs, the explorer, GitHub at a commit, the CI run. Before writing it, check every row yourself against its source: a row that differs stops stage 3.

````
# Signing the <pair> activation motion

## 1. The Safe transaction

Open the transaction in the <Safe name> Safe queue and check its fields:
<Safe UI queue link>

| Field in Safe | Must be |
|---|---|
| Safe | <Safe name>, `<address>`, <network name> |
| To | Easy Track, `<address>` (<link source>) |
| Value | 0 ETH |
| Operation | 0 (Call) |
| `safeTxGas`, `baseGas`, `gasPrice` (Advanced details) | 0 |
| `gasToken`, `refundReceiver` (Advanced details) | `0x0000000000000000000000000000000000000000` |
| Method | `createMotion` |
| `_evmScriptFactory` | LidoLendActivateMarket, `<address>` (<link source>) |

## 2. The raw data

The raw data in Safe, the hex string that starts with `<its first 4 bytes>`, must be identical to the `data:` line of the step «the Safe transaction» in this CI job:
<CI job link>

The same job then created and enacted the motion on a <network name> fork and checked the result with the fork suites and the state test.

## 3. The 12 motion inputs

Paste `_evmScriptCallData`, with its leading `0x`, into `decodeEVMScriptCallData` on the activation factory and press Query:
<explorer link to decodeEVMScriptCallData>

Etherscan shows the first five values as one `marketParams` tuple. Compare each value with this table and with the forum post:
<forum post link>

| # | Output | Must be | Forum |
|---|---|---|---|
| 1 | `loanToken` | `<address>` | <source> |
| 2 | `collateralToken` | `<address>` | <source> |
| 3 | `oracle` | `<address>` | <source> |
| 4 | `irm` | `<address>` | <source> |
| 5 | `lltv` | `<WAD>` | <source> |
| 6 | `irmConfig` | `<address>` | <source> |
| 7 | `controller` | `<address>` | <source> |
| 8 | `enableSettlement` | `<bool>` | <source> |
| 9 | `steward` | `<address>` | <source> |
| 10 | `pauserCommittee` | `<address>` | <source> |
| 11 | `preseedVault` | `<address>` | <source> |
| 12 | `fee` | `<WAD>` | <source> |

`lltv` and `fee` are scaled by 10^18: `1000000000000000000` is 100%.

## 4. The preseeder balance

On enactment, the preseeder supplies <loan token> to the market and the vault. If it holds less than that, enactment reverts.

1. The preseeder is `<address>`, shown as `lidoLendPreseeder` on the factory:
<explorer link to lidoLendPreseeder>
2. `previewPreseed` with the vault `<address>` must return `<core assets>` and `<vault assets>`, the <loan token> amounts in units for the market and the vault:
<explorer link to previewPreseed>
3. The preseeder's <loan token> balance must be at least `<sum>` units (<sum as a decimal> <loan token>), the sum of the two:
<explorer link to the preseeder's token balance>
````

- `<source>`: the forum post's name for the value and its section (`<name>, §<n>`), where the post's raw text holds it; else the docs entry with its link. `<link source>`: `forum §<n>`, else the docs link. A value in neither stops stage 3.
- `<pair>` is the market as the forum post writes it. `<Safe name>` is the Safe's name on the network's docs page. `<network name>` is «Ethereum mainnet» or «Hoodi».
- Several markets: the title names each pair, and «motion» becomes «motions» throughout.
  - Section 1: To is MultiSendCallOnly 1.4.1, `<address>` (Safe's canonical deployment, https://github.com/safe-global/safe-deployments), Operation 1 (DelegateCall), Method `multiSend`. Then «The Safe UI lists one call per market. Check each, in this order:», and per market a `### <pair>` table with the rows To, Value, Method and `_evmScriptFactory`.
  - Section 3 repeats per market under `### <pair>`, with the `_evmScriptCallData` of its call.
  - Section 4: step 2 per market, and step 3 per loan token with the sum of its markets.
- Hoodi: there is no forum post. Section 1's sources are docs links. In section 3, the sentence before the table says «with this table» and the forum link goes; the last column is «Script»: a GitHub link, at the branch's head, to the line of the deploy scripts that sets the value, or «not set, default» where none does.
- `<CI job link>` is the job of the check run «enact the pending motion on a fork + regression» on the branch's head at stage 3.
- `<Safe UI queue link>` is `<Safe UI>/transactions/queue?safe=<prefix>:<Safe address>`, with the network's Safe UI and prefix (networks.md).
- Explorer links open the function on the contract's Read Contract tab, by the anchor the explorer gives it (`#readContract#F<n>`).
- The guide holds no RPC URLs, no keys and no internal links.
