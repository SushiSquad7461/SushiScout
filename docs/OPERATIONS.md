# Operations

## New game

Follow [NEW_GAME.md](NEW_GAME.md). It needs no release.

## Release all apps

1. Set the new version in `frontend/pubspec.yaml`, and merge it into `master`.
2. Open **Actions**, select **release**, and select **Run workflow**.
3. Keep **all apps**. Enter the tag, for example `v1.0.1`. It must match the version.
4. Open the run, and select **Review deployments**. Approve `release`. You can do
   this as soon as the run starts. Approve only a run that you started or
   understand.
5. Wait for the run to end. It deploys the web app, and drafts the release.
6. Examine the draft release, and publish it.

The approval is for this run only. If a test or a build fails, no job signs or
deploys. You can then select **Re-run failed jobs**. The jobs that read a secret ask
for a new approval.

The web app goes live before you publish the draft. A pre-release tag, for example
`v1.3.0-rc.1`, does not change the live web app.

A newer run cancels an older run. Do not start one while a release runs.

For a local build on Windows:

```bat
set SENTRY_DSN=<the DSN from your Sentry project>
scripts\flutter\build_android.bat
scripts\flutter\build_windows.bat
```

Without `SENTRY_DSN`, the app sends no crash reports.

The `debug-build` workflow makes test builds, and GitHub deletes them after
7 days. They use the live Firebase project, so use a test team. Do not give them
to scouts. The iOS and macOS builds have no signature. An iPhone cannot install
the iOS build.

### Google Play

Google Play accepts an app bundle (`.aab`), and a phone cannot install one. So the
bundle is not in the GitHub release.

1. Open the release run, and download the artifact `google-play-bundle`. GitHub
   deletes it after 30 days.
2. Unzip it. Upload `app-release.aab` in the Play Console.

Google Play refuses a build number that it already has. Increase the number after
the `+` in `frontend/pubspec.yaml` for each release.

**Before the first public release on Google Play**, select the existing Android key
as the app signing key. Google makes a new key if you do not. An app from GitHub
then cannot update from Google Play, and Google sign-in fails in the app from
Google Play.

## Signing keys

The `release` environment holds the secrets. It accepts only `master`, and it
waits for an approval.

Keep a backup of the keystore and its passwords in a password manager. GitHub
does not show a secret again. If you lose the Android key, each person must
remove the app before they install a new version. Reports that did not upload
are lost.

To upload the Android key again, restore the keystore and `key.properties` into
one folder. Then run:

```bash
scripts/release/set_signing_secrets.sh path/to/key.properties
```

A new Android key needs these steps:

1. Put its SHA-256 fingerprint in `release.yml` and in the script.
2. Add its SHA-1 and SHA-256 fingerprints to the Android app in Firebase.
3. Download `google-services.json` again.

The Windows key is a self-signed certificate with the name "Sushi Squad 7461".
Its secrets are `WINDOWS_CERTIFICATE_BASE64` (the PFX file) and
`WINDOWS_CERTIFICATE_PASSWORD`. For a new certificate, put its SHA-256
fingerprint in `release.yml`.

The workflow also uses the secret `SENTRY_AUTH_TOKEN` and the repository
variable `SENTRY_DSN`.

## Deploy the web app only

A push to `master` does not update the live app.

1. Open **Actions**, select **release**, and select **Run workflow** on `master`.
2. Select **web app only**. Leave the tag empty.
3. Open the run, and examine the commit.
4. Select **Review deployments**, and approve `release`.

To deploy from your computer, run `flutter analyze` and `flutter test` first.
Then run `firebase deploy --only hosting`.

### One-time setup

The workflow uses Workload Identity Federation, so it needs no Google key. Do
these steps once, after the workflow is on `master`:

1. In Google Cloud Shell, clone this repository.
2. Run `bash scripts/deploy/setup_web_deploy.sh google` in Cloud Shell.
3. Run `bash scripts/deploy/setup_web_deploy.sh github` on your computer. It
   protects the `release` environment, and asks for a Sentry auth token.

Do not start the workflow before step 3. GitHub creates a missing environment with no
approval.

## Deploy the backend

```bash
firebase deploy --only functions
firebase deploy --only firestore:rules
firebase deploy --only firestore:indexes
```

The functions need these secrets in Firebase: `GOOGLE_SHEETS_CREDENTIALS`,
`TBA_API_KEY`, `FTC_API_USERNAME`, and `FTC_API_KEY`. One missing secret stops
the whole deploy.

Deploy the functions and the rules before you release an app that needs them. For
example, "delete account" in the app needs the function `delete_account`.

## Delete an account

A person deletes their own account in the app, with **delete account** in the
settings or on the team screen. An owner must transfer or delete their team first.

This data stays:

- The reports and the rows in a Google Sheet. "Deleted scout" replaces the name.
- The user id in `deletedAccounts`, in `removedMembers` of each team, and in
  `createdBy` of a team that the person made and then transferred. These hold no
  name and no email address.
- The user id in the function logs, until Google deletes the logs.

The app cannot find these names. If the person asks, change `scouterName` or
`comments` of the report in the Firebase console. The app cannot change the scouter
name of a stored report.

- A name with a different spelling, if it is not the name in the settings of the
  device.
- A name in the comments of a report.
- A name on a report that a teammate edited with version 1.2.0 or older, at the time
  of the delete or without a network before it. The edit writes the old name again
  when it arrives.
- A name on a report from after the person left the team, or after the team
  removed the person.
- A name in a sheet that the team disconnected, in the version history of a sheet,
  or in an exported file.

The sheet changes a few minutes after the delete. If a row still shows the name,
an admin can export the event again in the settings.

The export adds a changed report that the sheet does not have. So an old event tab
that the team deleted can come back with only the reports of this person. The team
can delete the tab again.

Do not delete an account only in the Firebase console. The person then stays in
the member lists, and a team can lose its owner.

If a person cannot sign in, they can ask by email. Do these steps by hand:

1. Make sure that the request comes from the email address of the account.
2. If the person owns a team, ask them for a new owner. Set `ownerId` of the team
   to the uid of an admin.
3. Remove the person from each team, in the settings of the app.
4. Delete the account in the Firebase console, under **Authentication**.
5. Wait for one hour. Then delete the document `users/{uid}`.
6. Set `scouterName` to `Deleted scout` in each report of the person, in the
   Firebase console. The sheet then changes too.

## Crash reports

The Sentry organization is `sushi-squad-7461`.

| Project | Source | Where to set the DSN |
| --- | --- | --- |
| `sushiscout` | The app | `SENTRY_DSN` in your shell at build time |
| `sushiscout-functions` | Cloud Functions | `functions/.env.sushiscout26-a8f5d` |

To find a DSN, open the project settings, and select **Client Keys (DSN)**.

For readable web stack traces, set `SENTRY_AUTH_TOKEN` in your shell before you
build. Do not commit the token. `build_web.sh`, `build_windows.bat`, and
`build_android.bat` upload the debug files. The other build scripts do not.

A report contains no server error text and no scouting data. Read server errors
in the Firebase logs.

## App versions

An app older than 1.0.0 cannot join or create a team, or upload a report.

All apps with the same major number must work together. So raise the minimum sync
version only for a new major version. Do these steps between events:

1. Increase `syncVersion`, and release the app on every platform.
2. Ask the scouts to open the app with a connection, and to upload all reports.
3. Set `minSyncVersion` in the `config/app` document to the new number.

The server refuses a report that an old app saved offline, and the scout loses
it. An older app shows an "Update SushiScout" screen.

## Web app limits

- **No background sync on iOS.** Queued reports upload only while the app is
  open in the foreground.
- **No offline shell.** The app can open offline only for about 5 minutes after
  it last loaded. A fix needs a hand-written service worker, and Flutter's
  bootstrap code removes such workers.
- **Safari deletes site data after 7 days without use.** This includes reports
  that did not upload.
- **Traffic cost is small.** A cold load is 3.6 MB. The first 360 MB per day are
  free, and more costs $0.15 per GB.
