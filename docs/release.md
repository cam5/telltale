# Make a public download

`scripts/release.sh` builds the committed HEAD, signs it with a Developer ID Application identity and the hardened
runtime, has Apple notarize it, staples the ticket and writes `Telltale-<version>-arm64.zip` and its `.sha256` to
`~/Library/Caches/telltale/release`. It publishes nothing and installs nothing. It needs `git`, `cmake` and the
Command Line Tools, and uses the network.

Once per Mac:

1. A "Developer ID Application" certificate (G2 Sub-CA) and its private key in the login keychain, with Apple's
   [Developer ID G2 intermediate](https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer) installed.
2. A notarytool profile: `xcrun notarytool store-credentials telltale --apple-id <email> --team-id <team>`. It asks for
   an app-specific password. Never put that password in the repository or on a task.

`scripts/release.sh --local-test` runs the same build and signing with the local identity, without notarization.
`scripts/test-release.sh` tests the script's failures with stand-ins for Apple's tools.

Do not install a release build over the one `scripts/build-app.sh` installs: the two have different signing
identities, so macOS would ask for the permissions again.
