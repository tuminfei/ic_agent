# Counter integration (ICP-014)

Compiled from counter.mo using dfx 0.30.1 bundled moc with
`moc -c --idl counter.mo -o counter.wasm`. Verify SHA256SUMS after rebuilding.
Use the [PocketIC 16.0.0 release](https://github.com/dfinity/pocketic/releases/tag/16.0.0).
Check the compressed archive SHA-256 against GitHub before extracting it.
On macOS ARM64 the digest is
`41cf77e24effc381e21f5e07e908ed078783646e6de05ed52fd6973221f07e64`.
Set POCKET_IC_BIN to its absolute executable path.
Run `npm ci --ignore-scripts --prefix test/pocketic` followed by
`bundle exec rake test:integration` from the checkout. Only the harness
reads a loopback root. Both instances and their servers are disposed in
finally blocks. Network proxies must not handle localhost connections.

Each instance also creates a disposable managed canister. A second identity
must be rejected when trying to stop it. The controller confirms the running
state before stopping and deleting the canister. These writes are local only.
