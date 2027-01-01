# Releasing

`scripts/release.sh` makes `dist/release/Boardglass.dmg`, signed and notarized, and the `appcast.xml` installed copies read. It publishes nothing; its
last line says the command that does.

## Once per Mac that releases

1. A "Developer ID Application" certificate in the login keychain. With more than one, set `SIGN` to the one to use.
2. The notary login, stored by the person who owns it: `xcrun notarytool store-credentials boardglass`.
3. The update key, in the keychain under `boardglass`. Bring the existing one over with `generate_keys --account boardglass -f FILE`. The tools are in
   `.build/artifacts/sparkle/Sparkle/bin` after `swift package resolve`.

## The update key never changes

Every installed copy holds its public half and refuses an update signed with another. Keep a private copy somewhere safe that is not this repository
(`generate_keys --account boardglass -x FILE`, mode 0600). Never make a second one.

That key is also what lets the signing team change later: sign the next release with the new team's certificate and the **same** update key, and installed
copies accept it. Don't change the team and the key in the same release.

## Each release

1. Raise the version in `Sources/BoardglassKit/Boardglass.swift` and commit.
2. Run the tests (see AGENTS.md).
3. `scripts/release.sh`. macOS may ask whether `codesign` may use the key; that is answered at the Mac.
4. Try the DMG: install it, and update to it from the release before.
5. Publish with the command the script printed, and put `appcast.xml` at `https://horstai.com/boardglass/appcast.xml`. That address never changes.
