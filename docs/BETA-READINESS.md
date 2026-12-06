# Beta readiness

## Scope

- Daily Training remains owned by the other developer. Its screens, data selection and server delivery are unchanged.
- Normal installs use `https://team13.swpp-2026-a.snu.ac.kr/api/v1/`.
  Saved demo/local addresses are migrated without copying credentials or handwriting between server origins.
  Internal Debug builds can opt into development tools with `--sori-development-tools`.
- Existing question sources are retained. This change makes no representation that third-party rights have been cleared.
- Only the fixed Minigames course is installed: 40 Memory excerpts / 29 source XMLs,
  50 Rhythm rounds and 106 notation tiles, approximately 1.04 MiB total.
  Practice, Exam and Daily Training keep their existing server content paths.
- No full question-bank asset has been replaced or overwritten.

## Server deployment order

1. Back up the database using the team's existing procedure.
2. Deploy the backend and run `python manage.py migrate` (migration 0012).
3. Keep `AI_ENFORCE_CONSENT=true` (default) on both API and worker.
4. Restart the API and worker together before distributing the matching app.

The app asks for explicit AI sharing consent on first Exam use. It is scoped to
the account and policy version, not a Settings toggle. Each queued job freezes
the receipt. A worker refuses jobs without a valid receipt before reading or
transmitting the answer. Old completed grades remain available; old queued jobs
without a receipt fail locally and can be retried after consent, without an
automatic paid request.

## Policy details required from the team

Operator/contact, 2026-12-07 effective date, age 14+, 12/7–12/13 free beta,
account/learning retention until deletion or 90 days after beta (whichever comes
first), maximum 30-day optional recovery backups and separate permission for
public original examples are approved. The policy describes actual school
infrastructure and external AI processing without making unverified guarantees
about provider training/retention or school-managed security logs.
See `BETA-POLICY-REVIEW.txt` for the agreed scope.

Keep **both** copies of `service-information.json` in sync:

- `frontend/IPadApp/IPadApp/Resources/service-information.json`
- `backend/policies/service-information.json`

The no-placeholder documents in `backend/policies/privacy.txt` and `terms.txt`
are enabled with `policies_ready=true`. Public, login-free URLs are
`/legal/privacy/` and `/legal/terms/`. They become reachable when this backend is
deployed; the setting does not deploy or upload anything automatically.
`python scripts/check_beta_release.py` checks metadata and actual bundle contents.
Matching small text copies are included in the app, so Settings and the consent
sheet can display the policy without a network request. Keep
`privacy-policy-ko-v1.txt` / `terms-of-use-ko-v1.txt` in Resources equal to the
server texts; the release check rejects drift. Automatic beta expiry excludes
accounts enrolled after this beta ended and preserves staff/admin accounts.

## Build and TestFlight

The paid Team ID and registered Bundle ID must be confirmed. No certificate,
password or private key belongs in Git. On the team's signed-in Mac, after CI,
policy approval, and fetching the pinned instrument resources:

```sh
python3 scripts/archive_testflight.py --team-id YOURTEAMID --build-number NEW_INTEGER --bundle-id org.snuhcs.team13.ipadapp
```

Signing uses whichever Apple ID of the paid team is added under Xcode > Settings >
Accounts on that Mac; the script passes `-allowProvisioningUpdates`, so Xcode can
fetch the team's certificates and profiles there on first use.

The build number must exceed prior uploads. Build 1 of 0.1.0 (archived 2026-12-03) is the
one on TestFlight, so the next archive is `--build-number 2`; the project default matches it. The script archives and exports,
checks the slim bundle, and **does not upload**. Check public policy URLs and
account deletion on the real server. Final upload and App Store Connect privacy
answers remain team actions.

The manifest declares UserDefaults CA92.1 (app preferences), boot time 35F9.1
(audio/elapsed intervals), file timestamps C617.1 (app-owned cache files), account
identifiers/name, user content and linked game interaction records. No photo,
microphone, location or ad tracking collection is added. If SDKs or actual data
use change, reassess this file and the App Store Connect answers together.

Reference: [Apple privacy manifests](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files)
and [required-reason APIs](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api).

## Verification and unresolved reports

CI now starts independent device/package, full iPad and slim iPad jobs alongside
the backend. The full iPad job runs the previously failing authentication
regression first, reports its result immediately, and then runs the unchanged
complete simulator suite. The slim job no longer waits behind that long suite.
The existing required `frontend` check is an aggregate and fails unless all
three frontend jobs succeed; no simulator or audio checks are optional.
SDK module caches include the actual toolchain fingerprint, while the Swift
package cache also includes package, core source and core test hashes. Tests
still execute on every run. The IPA remains available independently of later
test results. In the full iPad job a failed test is run once more, because a hosted
simulator's audio server can time out while an output unit starts and abort the
test that was playing. A test that fails twice still fails the job.

Local verification on 2026-12-01: the 26 applicable stdlib content suites plus
installed-pack (5 tests, including Windows checkout attributes) and slim-delivery (4 tests) checks passed. The practice
bank suite initially exceeded the batch runner's 60-second cap, then passed all
15 tests when run directly. Python AST / plist parsing, gallery JavaScript and
`git diff --check` passed. No Django runtime is installed in this Windows
environment, and Xcode/Swift native tests were not run locally. CI coverage is
prepared, not a claim that CI has passed.

Automated coverage includes pack dependency closure and immutable conflicts,
slim delivery, consent account isolation and worker enforcement, monthly/weekly
completion boundaries, stage preparation with zero HTTP, and successive-stroke
button protection. Simulator tests export the selected account screen layouts.
Windows cannot execute Xcode or confirm physical iPad audio/palm behavior.

- TLS: certificate validation remains enabled; certificate failures are not
  automatically retried. Connection logs contain host, operation category and
  numeric error codes only. Existing idempotency keys preserve interrupted
  uploads/submissions. The original report still requires its error code/time
  and proxy/server trace to identify the cause.
- Misgrading: still requires the reported attempt ID or username + approximate
  time. Do not claim improved accuracy without replay evidence. Existing jobs
  already freeze prompt/model, reference version, answer image, recognized XML,
  raw response and grading/coaching results for targeted analysis.
- Count-in: the first-beat fix schedules a 150 ms audio lead for both piano and
  clicks; native tap tests check audible attack count on start/replay for 4/4,
  3/4 and 6/8. Real-device confirmation is still required.
