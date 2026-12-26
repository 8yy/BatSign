# BatSign Settings option audit

Audit date: 2026-11-27. Latest installed build at audit start: 51. Source reference: RyukSign 83709dd9fad8bddd3eaf5cb796dd61bca1e7b850. This is static UI → persistence → consumer tracing plus named executable tests, not exhaustive physical-device verification.

## Results by option group

| Option | Trace / verification | Status |
| --- | --- | --- |
| Launch tab | AppStorage → BSTabSelection migration → native tabs | Wired; next-launch device check pending |
| Keep Downloaded Apps | inverse real post_deleteAppAfterSigned → manual/automatic imported cleanup | Wired; backup signing-envelope omission remains |
| Theme | AppStorage → root preferredColorScheme + UIKit override | Wired; light/dark device checks pending |
| Glass level (five choices) | persistent preset → surface material/fill | Found missing observation; source now observes AppStorage in picker and root; build52 passed |
| Accent | hex AppStorage → BS.accent | Wired; fresh-install default mismatch merits check |
| Island skin (four choices) | setting → ActivityKit content state → renderer | Consumer tests pass; extension profile blocks device delivery |
| App Lock | canEvaluatePolicy preflight → root lock → LAContext auth | Wired; no destructive lock-device tests performed |
| Notifications | setting → normal notify gate + iOS authorization | Expiration helper bypass found; unresolved |
| iOS permission status | async one-shot query | Stale after Settings return/authorization; unresolved |
| Icon badge | setting onChange → badge recomputation | Wired; permission-dependent device visibility unverified |
| Automatic updates / interval | persisted manager → timer/check pipeline | Policy tests36; schedule remains iOS opportunistic |
| Wi-Fi / night | actual interface + satisfied connectivity + time policy before/after awaits | Compiled assertions pass |
| Auto-sign / arrival mode | persisted queue and collect mode | Wired; certificate availability/runtime required |
| Keep Apps Signed / self-heal | renewal policy, certificate expiration/revocation | Self-heal nested under renew; not independent |
| Replace old versions | signed library retirement | Wired; no destructive device test |
| Remove Watch Placeholder | default-on key → handler guard | Contract tests pass |
| Remove Supported Devices | default-off key → plist mutation | Contract tests pass |
| Ad-hoc / default / modify | options envelope → signer branching | Wired; provisioning semantics intentionally preserved |
| Force Localize | flag → localized custom-name rewriting | Found ignored flag; now guarded in source build52; write-error handling remains |
| PPQ / maps | options resolver exists, unused shared boundary | Defect; manual appearance-only resolution and auto bypass; unresolved |
| Entitlements | validated file/dictionary/DER types → signer | Wired; existing regression coverage |
| Injection path/folder/extensions/per-file | effective configuration → TweakHandler | Wired; malformed input/runtime target checks needed |
| Existing dylib inspection | bounds-checked MachOReader → UI/analyzer | 491 fixture checks final suite; not mutating engine hardening |
| Files to remove | options paths → removal | Containment validation not established; pending safety review |
| Dynamic Protection | explicit unavailable implementation label | Unsupported; not counted as working |
| Enable Liquid Glass | plist + SDK patch | Defect wrong executable path + discarded diagnostics; unresolved |
| Disable Liquid Glass / promotion / game mode / fullscreen/sharing | plist flags | Wired metadata; cannot guarantee target-app compatibility |
| Remove provisioning | Swift+engine inverted semantics cancel | Verified source; do not port only half of upstream change |
| Install after signing | notification loses result identity; newest library row chosen | Race defect unresolved |
| Compression | persisted Int mode→Zip; migration | Wired; global automatic speed override can affect concurrent export |
| Share export | stored preference→archive/share or Files | Wired |
| Profiles CRUD / Save / Reset options | options snapshot/store | Wired; newer-schema refusal can still show optimistic saved UI |
| Certificate selection/import/delete | UUID snapshots→positional compatibility; commit-before-file removal | Compiled tests pass; key/profile matching is not proven by PKCS12 MAC alone |
| Certificate Health renew/reinstall | enqueue Boolean and explicit manual force | Found ignored enqueue failures; source now force/manual counts accepted only; build52 passed |
| Revocation check | async engine callback updates revoked flag | UI now says requested rather than completed; full error aggregation unresolved |
| Cleanup sweeps | exact IDs/date ties/confirmations/path checks | Pure tests pass; filesystem/DB coordinated app cleanup still needs review |
| Offline cache/cadence/manual/clear | persisted prefs→loader/policy | Tests pass; in-flight clear race/legacy-cache retirement gap identified |
| Manage Sources | embedded nav + revision invalidation | Contracts pass; exact reported device freeze not confirmed resolved |
| Backup/restore | bounded validated JSON + keys, foreign cert index skipped | Tests pass; signing envelope/profiles omitted; not all preferences preserved |
| Reset | existing reset consumers | Application Support feed cache may survive source/network reset; unresolved |
| BatSign Updates | bounded manual official release GET + ignore/resume |44 compiled assertions; no auto install/credential upload |
| Tweak Vault import/sort/search/review/reuse/export | managed store + safe copy + stable presenter | Targeted tests pass; not all upstream bulk/component UI parity implemented |

## Immediate fixes in source after audit

1. Certificate Health explicit renew/reinstall requests force manual enqueue and count only accepted jobs.
2. Revocation UI no longer claims asynchronous checks already completed.
3. Glass preference has observed state in picker/root.
4. Force Localize gate now controls localization rewriting.

Release build52 passed; these audit fixes are not yet signed/deployed. Preserve build51 on device until integrated verification.

## Remaining verification

Do not report 100% success: source tracing found unresolved defects above. Behavioral fixtures do not replace physical device tests, and platform/signing restrictions remain. Next fixes should address shared signing-request resolution, identified destructive/cache races and per-control stale UI; retain user's existing appearance, Activity-only downloads and Fully Local path.
