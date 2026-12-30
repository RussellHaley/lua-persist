= Lua delivery profiles

In 0.8.0 the full inventory has 40 Lua modules. Runtime includes 30, maintenance 37 and sensitive 17. Preserve the entire generated directory tree, including `persist/query/`. The optional query components load as needed in normal Lua deployments. A host that preloads all modules must budget for them at startup. LP Tuner is in the full profile.

From the SDK root, create a new delivery directory. Its parent must already
exist. The packager refuses to replace an existing directory.

```sh
python3 scripts/package07.py --profile runtime --output /tmp/lp-runtime
python3 scripts/package07.py --profile maintenance --output /tmp/lp-maintenance
python3 scripts/package07.py --profile full --output /tmp/lp-full
python3 scripts/package07.py --profile sensitive --output /tmp/lp-sensitive
```

The full profile follows the rockspec module list. Runtime includes the
native provider and everyday SDK APIs. Maintenance adds offline index and
generation operations. Full also includes the tuner and alternate providers.
The sensitive profile uses the trusted module list in
`scripts/sensitive_bundle.py`. Each delivery contains an inventory with
module names, paths, source and output byte counts, and SHA-256 hashes.

Source is the default. To emit stripped Lua bytecode, supply the compiler
for the target Lua build. The emitted files retain their `.lua` names for
normal module lookup. Lua bytecode depends on the Lua version and build
configuration. Check compatibility on the target before deployment.

```sh
python3 scripts/package07.py --profile runtime --luac /path/to/target/luac \
  --output /tmp/lp-runtime-bytecode
```

Select `provider="tree"` explicitly in runtime and maintenance deployments.
The default file and memory providers require the full profile. Configure the
host's Lua module search path to the delivery root, and provide
the matching native module separately. Do not include the development tree
in the search path. The sensitive delivery is an input to a trusted host
integration. The host must enforce its module allowlist and session isolation,
provide the bounded native arena and authorization callbacks, and retire the
session on revocation. A directory of Lua files alone does not establish the
Sensitive security boundary. Use the existing sensitive runtime fixture to
qualify the host integration.

Run the isolated smoke test with a disposable database path and a native
module directory. The sensitive case checks the module inventory and import
only. Host qualification remains separate.

```sh
lua spec/sdk/package07.lua /tmp/lp-runtime /path/to/native-dir /tmp/lp-smoke.db runtime
```
