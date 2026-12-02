# Beta feedback update — 2 December 2026

## Visible changes

- Settings uses the iPad width, exposes real-account logout/delete, removes the Profile shortcut and legacy Demo switch, and adds a confirmed reset of the current account's minigame stairs. Exam/Practice records and tutorial completion remain intact.
- Contact opens a native form like the Exam feedback sheet. Title/body can be submitted before login; the email link remains available. Success is displayed only after server acknowledgement.
- History hides unsubmitted attempts. Submitted Practice awaiting self-assessment remains available even after a new Practice replaces the single unsubmitted draft. Completed results are read-only, return to History, and have no completion/next-exam action. Pending self-assessment can still be completed from History.
- History's filter toolbar has a stable width. Profile restores its page heading and Exam action, uses the available width, and retains the weekly summary. Practice's resume-card background hugs its contents.
- Writing keeps the segment description but removes the purple score overlay and local autosave caption. Exiting an active attempt asks for confirmation and saves before navigation. Practice resumes from its single draft slot. Exam keeps the same reservation/attempt; this change adds no forfeit or rating penalty.
- Shared sequenced playback reduces mixer gain over a bounded 12 ms before pausing I/O, then restores the configured instrument gain before restarting. The existing engine-before-sequence shutdown order is preserved. This addresses abrupt waveform cuts without delayed stop tasks that could interrupt newer playback; listening on the physical iPad is still required to confirm the reported noise is eliminated.
- Tutorial notes scale with the staff spacing (3.5-space stems); B4 has a downward stem. Consent actions stay outside the scrolling body so both buttons remain visible. Echo Dragon animates lost hearts and says “한 번 더 도전해 볼까요?” after three mistakes.

## Server update required

Run the usual application update and migrations, including `0013_supportmessage`, and restart API/worker. No operating database or credentials are included in Git. The production server has not been deployed by this change.

`POST /api/v1/support/messages/` accepts exactly `{ "title": "…", "body": "…" }` with a UUID `Idempotency-Key`. It accepts anonymous requests or valid bearer authentication. Limits: title 120 Unicode scalars, body 4,000, raw JSON 32 KiB, 30 new messages per IP-derived throttle key per five minutes. Identical retries return the same receipt; conflicting key reuse returns 409. No list/read endpoint exposes messages to clients. Staff review messages in Django admin; free text is redacted from Django exception reports. The worker purges messages older than 90 days; account deletion cascades to that account's messages. App and public privacy policies describe this processing.

Public `/legal/privacy/` and `/legal/terms/` now pass the trusted-proxy path gate; `/admin/` remains blocked through that proxy.

## Verification

The Windows workspace cannot run Xcode or access the Docker engine. GitHub performs the actual arm64 device build, Core tests, server contracts and native simulator checks. Download the artifact from the workflow matching this commit, not an older successful run. IPA availability is independent of the longer simulator job; remaining failures must be reported as such.

Daily Training implementation and the full server-owned Practice/Exam bank are unchanged.
