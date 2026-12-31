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

## Turn on Sign in with Apple

The code is in the app, but the switch is off, and nobody tested it with Apple. Do
these steps in this order. An Apple Developer account is necessary.

Turn on the switch before the first release in the Mac App Store. Without it, the Mac
app has only an email address and a password. A new person must then first sign in with
Google on a phone or the web. With it, they can make an account on the Mac.

Two things need a decision before you start. Read "Two sign-ins with one email
address" and "The risk on Windows" below.

1. In the Apple Developer account, open **Identifiers**. Register the App ID
   `com.sushiscout.frontend`. Turn on **Sign in with Apple** as a primary App ID.
2. Register the Services ID `com.sushiscout.frontend.signin`. Use the description
   `SushiScout`, because people see it. If you must use a different identifier,
   change `appleServicesId` in `frontend/lib/core/auth/apple_sign_in_config.dart`.
3. Turn on **Sign in with Apple** for the Services ID, and select **Configure**.
   Select the App ID from step 1. Enter these values:

   | Domains | Return URLs |
   | --- | --- |
   | `sushiscout26-a8f5d.firebaseapp.com` | `https://sushiscout26-a8f5d.firebaseapp.com/__/auth/handler` |
   | `sushiscout26-a8f5d.web.app` | `https://sushiscout26-a8f5d.web.app/__/auth/handler` |
   | `us-central1-sushiscout26-a8f5d.cloudfunctions.net` | `https://us-central1-sushiscout26-a8f5d.cloudfunctions.net/apple_sign_in_callback` |

4. Open **Keys**. Make a key with **Sign in with Apple** for the App ID. Download
   the `.p8` file. Apple lets you download it only one time. Keep it in a password
   manager, and never commit it.
5. In the Firebase console, open **Authentication** and **Sign-in method**. Turn on
   **Apple**. Enter the Services ID, the Apple Team ID, the Key ID, and the private
   key. Firebase needs the key to remove the access of a deleted account.
6. In **Settings** of **Authentication**, make sure of two things:
   - **Link accounts that use the same email** is selected.
   - **Authorized domains** has the `firebaseapp.com` and the `web.app` domain.
7. In the project settings, make sure that the Android app has the SHA-1 and SHA-256
   fingerprints of the release key. If you use Google Play, add the ones of the Play
   signing key.
8. In the Apple Developer account, open **Services**, and configure **Sign in with
   Apple for Email Communication**. Register the sender
   `noreply@sushiscout26-a8f5d.firebaseapp.com`. Without it, Apple does not send a
   password reset to a hidden email address.
9. Deploy the function for Windows. Do not deploy it before this step, because
   nothing else uses it. Note that `firebase deploy --only functions` also deploys
   it.

   ```bash
   firebase deploy --only functions:apple_sign_in_callback
   curl -i -X POST -A 'Mozilla/5.0 (Windows NT 10.0)' \
     https://us-central1-sushiscout26-a8f5d.cloudfunctions.net/apple_sign_in_callback
   ```

   The answer must be `400`. A `403` means that the function is not public.
10. In Xcode, open the iOS project and the macOS project. Do these steps in both:
    1. Under **Signing & Capabilities**, select your team.
    2. Add the capability **Sign in with Apple**, for all configurations.
    3. Make sure that Xcode put `com.apple.developer.applesignin` in the entitlements
       files, and commit them. From then on, a signed build needs the team.

    The capability works for the macOS app in the Mac App Store. A macOS app outside
    the App Store (Developer ID) cannot use it. Such an app would need the browser
    flow of Windows, `AppleFlow.browser`.
11. Add Apple to the privacy policy as a way to sign in.
12. Build each app with `--dart-define=APPLE_SIGN_IN=true`, and do the checks below.
13. Change `defaultValue` of `appleSignInEnabled` to `true`, in
    `apple_sign_in_config.dart`. Change the test that expects `false`. Release all
    apps.

Do these two checks first. They can change the design:

- **The return to the app on Windows.** Apple's page can have a `form-action` policy
  that stops the redirect to `127.0.0.1`. The browser then stays on Apple's page, and
  its console shows the policy. To correct this, let the function answer with a small
  page on our own address that sends the form to the port.
- **Old sessions.** Make an account with an email address and a password. Sign in on
  one device. On another device, sign in with Apple and the same address. Find out if
  the first device stays signed in, and if its reports still upload.

Then do these checks on Android, iOS, macOS, Windows, the web app in Safari and Chrome,
and the web app on the home screen of an iPhone:

- Sign in with a new Apple account. Make sure that the name is in the member list.
- Sign in again after a sign-out.
- Cancel the sign-in. The app must show no error.
- Hide the email address, and sign in.
- Use an Apple account with the email address of a Google account in the app, one time
  with a Gmail address and one time with a school address. See "Two sign-ins with one
  email address" below.
- Delete the account. On Android, iOS, and macOS, SushiScout must go away from
  **Sign in with Apple** at `account.apple.com`.

Limits:

- Windows and the web app cannot remove the access to the Apple account. The person
  can delete the account anyway, and the app tells them how to remove the access.
- The web app must run on one of the two project domains. On `localhost` and on a
  preview channel, the sign-in does not work.

**Two sign-ins with one email address.** Firebase decides, and the app joins nothing.
Apple checks each address, so Firebase trusts it.

| The account in the app | The person signs in with Apple |
| --- | --- |
| Google, with a `@gmail.com` address | The person gets the same account. Both ways work. |
| Google, with another address, or a password that Firebase did not check by email | The person gets the same account. Apple takes the place of the old way, and the old way stops. |
| Any, but the person hides the email address | The person gets a new account with no team. They can sign out, and sign in as before. |

**Decide if the second case is acceptable before you turn on the switch.** Many
scouts have a school address. After one sign-in with Apple, this occurs:

- Google sends the code `account-exists-with-different-credential`.
- A new app then says "Sign in with Apple".
- The apps 1.0.0 to 1.2.0 say only "Authentication failed". They have no Apple button,
  so the person cannot sign in on that device before an update.
- With a password, the app says that the email or the password is wrong.

**The risk on Windows.** The app gets the answer of Apple through a port of the
computer. An answer to a sign-in that SushiScout started is of no use to another
program. But a program on the same computer can start its own sign-in with the name of
SushiScout. If the person then agrees on Apple's page, that program gets into their
SushiScout account. Each sign-in through a port has this risk, and the code cannot
remove it. The function accepts only a browser on Windows, but a program can pretend to
be one. A program that already runs on the computer can often do worse.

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
