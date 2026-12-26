# RyukSign fix applicability audit

Pinned upstream: `83709dd9fad8bddd3eaf5cb796dd61bca1e7b850` (2026-11-26).

## Scope and evidence limits

Fetched the first 100 commit summaries reachable from that revision and inspected selected relevant patches against BatSign implementations. This is not an exhaustive review of every historical commit, not proof that upstream builds work, and not scheduled future monitoring. Preserve BatSign's user-selected Fully Local install, Activity-only download status, native search/scopes and icon-only Activity/Apps/Settings navigation. Features absent from BatSign are not introduced merely to match an upstream fix.

## Applicable fixes integrated

| Upstream reference | BatSign disposition | Verification |
| --- | --- | --- |
| 49ccb3040ad6: scalar BOOL install-progress invocation | Replaced object-style perform argument with typed IMP invocation and selector guard | ABI regression plus full Release build |
| 389bc99e3120 / 83709dd9: IPA Vault source endpoint | New repo.ipavault.app definition, old URL identity alias and saved subscription migration | Inventory/idempotence/opt-out tests and Release build |
| 45c01bdeb6fa: bounds-checked dependency reader | Adapted reader and read-only UI/analysis call sites; additional FAT/command/string bounds checks | Actual Foundation reader fixtures and clang-built dylib |
| 45c01bdeb6fa: filesystem keys must not be localized | Raw executable/icon keys; executable existence and executableURL fallback | Real Bundle fixture reproduces localized wrong filename before fix and passes afterward |

## Already present or semantically different

- `3b5a4447fc46`: cancellable BackgroundTaskManager loop, stop guard and expiration end are present. This does not certify every local keepalive class or real iOS scheduling.
- `fc365a31fb09`: upstream provision-embedding Swift change accompanied an engine change. BatSign's current Swift and C++ inverse semantics cancel; changing Swift alone would introduce a regression. Do not mechanically cherry-pick.
- `82e54b6bbb52`: direct framework/dylib injection already creates destination parent directories. No blanket assertion about all extracted-package paths.
- Reusable tweak copies, stable review presentation, matched source metadata and per-job recovery have separate local tests; they are not evidence that every upstream implementation is copied 1:1.

## Excluded or not fully ported

Pairing, Web Manager, iPhone Duo additions and absent self-update remote signing are outside BatSign's chosen feature set. No automatic third-party signing-credential uploads. Upstream payload-progress/completion heuristic and SSL refresh history require further semantic review: do not label package delivery alone a successful installation. Daily provider TLS refresh is not yet implemented in the current bundled-identity path; the certificate has finite validity and can be revoked. Installed-app visibility remains restricted by iOS; idle exact signed offerings use an Open action with real launch-refusal fallback, not fabricated install truth.

## Release status

Integrated Release build 51 compiled. Device deployment and verification must be recorded separately after signing; no statement here proves every option works on a physical device or every historical fix was applied. Preserve upstream attribution and license for adapted source.
