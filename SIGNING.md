# RakkoDock Android signing

For a development install, run `flutter pub get` and `flutter run`. Debug builds use Android's local debug key. A new local debug key cannot update an installation signed with a different key. Use a separate test device or back up your data before uninstalling a test build.

## Release builds

Keep the keystore outside the repository. Select the correct upload key for this app. Use the registered key for updates. Store the keystore and credentials in a private backup.

Copy `android/key.properties.example` to `android/key.properties` locally and fill in all four fields. You can also supply them as environment variables through your CI secret store. Each environment value takes precedence over the corresponding local property. The file path can be absolute or relative to the `android` directory. Use forward slashes in Windows paths.

| Local property | Environment variable |
| --- | --- |
| `storeFile` | `ANDROID_SIGNING_STORE_FILE` |
| `storePassword` | `ANDROID_SIGNING_STORE_PASSWORD` |
| `keyAlias` | `ANDROID_SIGNING_KEY_ALIAS` |
| `keyPassword` | `ANDROID_SIGNING_KEY_PASSWORD` |

Run `flutter build appbundle --release` for a Play upload or `flutter build apk --release` for a release APK. Release builds stop if any value is missing. When using Play App Signing, Google signs delivered APKs with the app signing key.

Only the blank example belongs in Git. Keep local properties, keys, private build bundles and CI secrets out of commits, logs and shared archives. Check the staged file list before pushing.
