# Temporary UI migration copies

These packages preserve their existing implementation while switching from
Flutter's deprecated Material/Cupertino libraries to `material_ui` and
`cupertino_ui`. They are private path dependencies, not new upstream releases.
Examples, tests and generated build files are not included. Original licenses
are retained in each directory.

| Package | Source |
| --- | --- |
| `filter_list` 1.0.3 | [TheAlphamerc/filterlist](https://github.com/TheAlphamerc/filterlist), commit `4a7510a8cc183c7a72973f6bc7b1ba8fda3717fb` |
| `flutter_widget_from_html_core` 0.15.2 | [pub.dev release](https://pub.dev/packages/flutter_widget_from_html_core/versions/0.15.2), archive SHA-256 `b1048fd119a14762e2361bd057da608148a895477846d6149109b2151d2f7abf` |
| `media_kit_video` 2.0.1 | [jellyflix-app/media-kit](https://github.com/jellyflix-app/media-kit), commit `a156b8187f4d030357dfebb2f036f1c3e80e8b8b`, directory `media_kit_video` |

Local changes are limited to UI imports, package dependencies/SDK requirements,
deprecated UI API replacements, and required Dart 3.14 syntax compatibility
fixes. Native plugin sources are unchanged.
`media_kit` and all Full native library packages still use the pinned Jellyflix
fork; do not replace them with upstream Lite libraries.

Remove a copy when a compatible upstream release (or a migrated Jellyflix fork
commit) is available. Review it against the source above before carrying local
changes forward; do not edit the global Pub cache.
