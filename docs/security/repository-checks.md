# Maintaining repository security

Report sensitive findings through [the private reporting form](../../SECURITY.md).
Repository administrators own report triage, the security alert inbox and release
signing. Check new reports promptly and review the following controls at each
release. Never post credentials or unredacted reports in a public issue.

## Credential handling

Keep GitHub secret scanning and push protection enabled. Ask the owner of each
retired integration to verify revocation in the provider console. If the owner
cannot establish revocation, rotate the credential, check provider audit logs
and remove obsolete access. Record the outcome privately. Removing a string from
the current tree does not revoke it.

Firebase client identifiers can be public. Check their project, service and
application restrictions with the project owner before resolving an alert.
Review test fixture matches individually. Avoid excluding entire test trees.

## Dependency review

Dependabot monitors security alerts and proposes weekly updates to Gradle,
Bundler, GitHub Actions and Pub. The Dependency advisories workflow also runs
on dependency changes and weekly. It uses OSV to check the two committed Pub
lockfiles, the Ruby bundle, the GitHub and Play runtime configurations and the
app and LiveKit build classpaths.

To reproduce the check with the pinned Flutter SDK, JDK 21, the Gradle version
from the app wrapper and OSV-Scanner 2.7.1 on your path, run from the repo root.

```bash
flutter pub get --enforce-lockfile
gradle -I "$PWD/scripts/android-advisory-inputs.gradle" -p android :app:exportAdvisoryInputs
osv-scanner scan source -L pubspec.lock -L packages/experience_runtime/pubspec.lock \
  -L Gemfile.lock -L build/advisories/gradle.lockfile
```

For each match, identify the owning dependency and whether it runs on a device
or a build host. Confirm the affected range in the upstream advisory. Update
and rescan, or record why the feature is absent and when to revisit the finding.
Review any exceptions with a maintainer and give them an expiry date.

The release maintainer separately reviews [Dart and Flutter SDK advisories](https://github.com/dart-lang/sdk/security/advisories),
[Gradle advisories](https://github.com/gradle/gradle/security/advisories), native
binary provenance, Apple pods, Git pins and local forks. Verify wrapper digests
against [Gradle's checksums](https://gradle.org/release-checksums/) and review
the OSV binary checksum when updating the scanner. Rebuild affected artifacts
when shipping an SDK fix.

## Analysis and release checks

GitHub's default CodeQL setup covers Actions, C/C++, Python and Ruby. Check
the Security tab for successful analyses. The native workflow uses explicit
Flutter builds for Kotlin and Swift because the default builders lack Flutter
setup. It checks the local results on the runner, reporting rule counts without
publishing source snippets. Review failed jobs privately. Run the same build
under CodeQL locally to investigate a reported rule. Dart remains covered by
Flutter analysis and regression tests. Treat a failed build as missing coverage.

The master ruleset requires the stable Flutter tests, release tooling, both
browser widget variants, WASM host, vendored packages, LiveKit Android,
protocol integration and Linux rendering. Keep the job names synchronized
with the [rulesets](https://github.com/DaccordProject/daccord/settings/rules).
For an urgent fix, use a pull request. An administrator can use the emergency
bypass on that request and should record the reason and rerun any missed checks.

Only repository administrators may create version tags. Tag a reviewed master
commit after the required checks pass. The separate rule against moving or
deleting version tags applies even to administrators. Use a new version for a
corrected release. The rolling web-latest channel is outside these rules.
For partial publication, use the recovery workflow with the original tag and
completed run ID. Verify the source commit, artifact list and signatures
before publishing.
