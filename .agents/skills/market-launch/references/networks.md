# Networks

Only what the repo doesn't record. Addresses come from the repo and the chain, never from here:
- the protocol's contracts: `getDeployment()` of `script/deploy/<network>/DeployCore<Network>.s.sol`, and `script/lib/RecordedProtocol.sol` for the chain in use;
- the activation factory: `ACTIVATE_MARKET_FACTORY` in `script/deploy/<network>/EasyTrack<Network>.sol`;
- the activation Safe: `trustedCaller()` of that factory. The Preseeder: its `lidoLendPreseeder()`.

## hoodi
- Names: `Hoodi` in prose, `Hoodi` as the script suffix (`Deploy<Pair>Hoodi`), `hoodi` as the folder.
- Chain id 560048. RPC: `HOODI_RPC_URL` of `.env`, an archive node.
- Explorer: https://hoodi.etherscan.io
- Safe UI: https://app.safe.protofire.io, address prefix `hoe:`. Transaction Builder: Apps → Transaction Builder.
- Easy Track UI: https://easytrack-hoodi.testnet.fi
- Docs: `lend/deployed-contracts/hoodi.md` of `lidofinance/docs`, published at https://docs.lido.fi/lend/deployed-contracts/hoodi; a market section goes before `## Committees and multisigs`. Easy Track: https://docs.lido.fi/deployed-contracts/hoodi#easy-track.
- Examples: a recorded market script `DeployUsdcUsdyHoodi`; a market with Diffyscan configs `usdt-usdy`.
- Activation: in one sitting with the deploy.

## mainnet
- Names: `mainnet` in prose, `Mainnet` as the script suffix (`Deploy<Pair>Mainnet`), `mainnet` as the folder.
- Chain id 1. RPC: `RPC_URL` of `.env`, an archive node.
- Explorer: https://etherscan.io
- Safe UI: https://app.safe.global, address prefix `eth:`. Transaction Builder: Apps → Transaction Builder.
- Easy Track UI: https://easytrack.lido.fi
- Docs: `lend/deployed-contracts/index.md` of `lidofinance/docs`, published at https://docs.lido.fi/lend/deployed-contracts/; a market section goes after the last market section. Easy Track: https://docs.lido.fi/deployed-contracts/#easy-track.
- Examples: a recorded market script `DeployWethWstethMainnet`; a market with Diffyscan configs `weth-wsteth`.

## Both
- A new market's script is `Deploy`, then each token's mainnet symbol with only its first letter capital, loan token first, then the suffix: ABC/xyDEF → `DeployAbcXydefMainnet`.
- A market's vault is named «Lido Lend <loan> (<collateral>)», its symbol `lend<loan><collateral>`, by the tokens' mainnet symbols, on every network: ABC/xyDEF → «Lido Lend ABC (xyDEF)», `lendABCxyDEF`.
- A market's slug is the kebab-case name between `Deploy` and the suffix of its script: `DeployAbcXydefMainnet` → `abc-xydef`. Its pair is the camel-case of the same part: `abcXydef`. In prose a market is named by its tokens' mainnet symbols: `ABC/xyDEF`.
- `.env` lines: copy `.env.example`; add `GITHUB_API_TOKEN=` if it lacks one. That token is fine-grained and reads Contents, Checks and Actions of `lidofinance/lend-markets` and `lidofinance/docs`.
