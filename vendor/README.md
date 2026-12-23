# Temporary UI migration copy

`filter_list` preserves its existing implementation while switching from
Flutter's deprecated Material library to `material_ui`. It is a private path
dependency, not a new upstream release. Examples, tests and generated build
files are not included. The original license is retained.

| Package | Source |
| --- | --- |
| `filter_list` 1.0.3 | [TheAlphamerc/filterlist](https://github.com/TheAlphamerc/filterlist), commit `4a7510a8cc183c7a72973f6bc7b1ba8fda3717fb` |

Local changes are limited to UI imports, package dependencies/SDK requirements,
and deprecated UI API replacements.

Remove the copy when a compatible upstream release is available. Review it
against the source above before carrying local changes forward; do not edit
the global Pub cache.
