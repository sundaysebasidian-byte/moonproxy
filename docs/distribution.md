# Source distribution checks

The Mooncakes release is source-only. Run `moon package` from a clean checkout,
then run `python3 scripts/check_source_archive.py <zip-from-moon-package>` from
the same Git revision. The check compares every packaged file with Git, requires
the license and notice, refuses unexpected files or compiled binaries, and
prints the archive SHA-256. It is a release check, not a legal opinion.

See [NOTICE](../NOTICE) for the boundary between this source distribution and
the SDK, Cargo dependencies, and Envoy used to build or test it. Do not attach
standalone compiled plugins to a release without checking the licenses and
notices that apply to that specific build.
