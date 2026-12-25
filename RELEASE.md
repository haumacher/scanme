# Releasing ScanMe

The workflow [`release.yml`](.github/workflows/release.yml) analyzes, tests and builds every push to
`main` and every pull request. A tag `v*` makes a release.

## Making a release

1. Raise `version` in `pubspec.yaml`, for example `1.1.0+2`. The number behind the `+` is the
   version code; Google Play takes each one only once, and it has to grow.
2. Describe what is new in `fastlane/metadata/android/en-US/changelogs/<version code>.txt`, in at
   most 500 characters. The text goes to the GitHub release and to Google Play.
3. Commit, push, and tag the commit:

       git tag v1.1.0
       git push origin v1.1.0

The workflow stops if the tag does not match `pubspec.yaml` or the changelog is missing or too
long. Otherwise it runs the tests, builds and signs the app, makes a GitHub release with the APK,
keeps the app bundle as the artifact `app-release-bundle` of the run, and uploads the bundle to the
open testing track of Google Play. From there it is promoted to production by hand in the Play
Console.

A tag `v1.1.0-rc1` is a preview of 1.1.0: a GitHub pre-release only, nothing goes to Google Play.

## Setting it up once

### Signing key

Make a key, and keep the file and its passwords in a safe place outside of the repository:

    keytool -genkeypair -v -keystore ~/scanme-upload.jks -storetype PKCS12 \
      -keyalg RSA -keysize 4096 -validity 10000 -alias scanme

A PKCS12 store has one password, so `KEY_PASSWORD` and `KEYSTORE_PASSWORD` are the same. Store
everything as secrets of the repository; without a value on the command line `gh` asks for it:

    base64 -w0 ~/scanme-upload.jks | gh secret set KEYSTORE_BASE64
    gh secret set KEY_ALIAS --body scanme
    gh secret set KEYSTORE_PASSWORD
    gh secret set KEY_PASSWORD

To sign on your own machine, write `android/key.properties` (ignored by git) with `storeFile`,
`storePassword`, `keyAlias` and `keyPassword`. Without that file a release build is signed with
the debug key.

With Play App Signing, Google signs what it delivers with a key of its own, and the key above is
only the upload key. The APK of the GitHub release is signed with the upload key, so that one
cannot be updated by the other, unless you give Google the same key when you set up the app.
That can be chosen only before the first release.

### The app in the Play Console

1. Create the app "ScanMe" with the package `de.haumacher.scanme`.
2. Fill in the store listing from `fastlane/metadata/android/en-US`: title, descriptions,
   `images/icon.png`, `images/featureGraphic.png` and the screenshots in
   `images/phoneScreenshots`. The workflow does not upload the listing.
3. Fill in the declarations under "App content". The privacy policy is
   <https://github.com/haumacher/scanme/blob/main/PRIVACY.md>. For the data safety form: the
   library that reads QR codes (ML Kit) collects device information, an ID of the installation
   and diagnostics, encrypted on the way and not shared; see
   [its disclosure](https://developers.google.com/ml-kit/android-data-disclosure).
4. Push the first tag, `v1.0.0`. Download the artifact `app-release-bundle` of the run and
   upload the bundle by hand: Google Play takes the first one only this way.

A personal developer account made after November 13, 2023 has to run a closed test with at least
12 testers for 14 days before an app may go to production, and gets open testing only then. Until
then, change `tracks: beta` in the workflow to `alpha`, the closed test.

### Automatic upload

1. Create a service account of its own for ScanMe, so that its key reaches no other app. In the
   Google Cloud Console, "IAM & Admin", "Service Accounts", create `scanme-release` without any
   role, and make a JSON key for it. Its project needs the "Google Play Android Developer API"
   enabled. Then invite the address of the account in the Play Console, "Users and permissions",
   with access to ScanMe only: "View app information (read-only)" and "Release apps to testing
   tracks".
2. Store the JSON key as a secret of this repository, and delete the file or keep it in a safe
   place.

       gh secret set PLAY_SERVICE_ACCOUNT_JSON < service-account.json

3. Once the first release is published, switch the upload on:

       gh variable set PLAY_UPLOAD --body true
