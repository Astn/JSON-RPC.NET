# Contributing

Questions and bugs go to [GitHub issues](https://github.com/Astn/JSON-RPC.NET/issues); vulnerabilities go through
[SECURITY.md](SECURITY.md). For anything larger than a fix, open an issue first: an addition to the public API or
to the wire behaviour is kept for the whole major version.

## Building and testing

You need the .NET 11 SDK pinned in `global.json`, and the .NET 8 and .NET 10 runtimes for the tests on those targets.

```
dotnet build AustinHarris.JsonRpc.sln -c Release
dotnet test AustinHarris.JsonRpcTestN -c Release
python3 .github/scripts/check_request_path_sync.py
```

## What a change has to keep

- **Compatibility.** A 2.x release does not break the public API or change documented wire behaviour. New
  behaviour goes behind an option that defaults to what 2.0.0 does. Patch releases carry fixes, dependency
  security updates and performance work, with no API change.
- **Target frameworks.** The existing targets stay through 2.x. A new one is added only in a minor release, when an
  API of that framework or a measured gain justifies it.
- **Throughput and allocation.** The request path has no process-wide lock or shared counter, and a warm
  synchronous call with numeric parameters does not allocate.

## Checks

### 1. On every pull request, in CI

- Release build and the test suite on Windows and Linux, on .NET 8, .NET 10 and .NET 11.
- `check_request_path_sync.py`: each lock, interlocked operation and writable static in a request-path file is
  listed in `.github/request-path-sync.allowlist` with a reason.
- `TestServer_Console --scale 3 4 2.0`, which reports whether `ProcessAsync` scales from one to four workers. It
  runs on a shared machine, so it informs and does not block.
- When charts or README figures change: the renderer tests and `python3 benchmarks/charts/render.py --check`.

Pull requests that change only Markdown skip the build.

### 2. Measured, when the request path or a serializer changes

Run the affected modes of `TestServer_Console` (`--sync`, `--async`, `--scale`, `--kestrel`, `--kestrel 3 async`,
`--compare`) on master and on the branch, in three alternating pairs on an idle machine, and put the medians in the
pull request. A regression counts when the branch is slower in all three pairs by more than the spread of the
master runs. A noisy spread means the run has to be repeated.

A release that changes the request path or a serializer also passes `--scale 3 32 4.0` on the Hugging Face
`cpu-performance` host that the published figures come from; [benchmarks/hf](benchmarks/hf/README.md) has the scripts.

### 3. Documentation and release text

- README, `docs/` and `SECURITY.md` change in the same pull request as the behaviour they describe, with an entry
  under `Unreleased` in [CHANGELOG.md](CHANGELOG.md).
- Version numbers change only in the release pull request: `VersionPrefix` and `PackageReleaseNotes` in the four
  package projects, the dated changelog heading, the package lines in the READMEs, and the
  [API surface file](docs/api-surface/README.md), compared with the previous release.
- Merging to `master` publishes any version that nuget.org does not have yet. After a release,
  `check_package_links.py <version>` checks the published packages, and the merge commit gets the tag.
