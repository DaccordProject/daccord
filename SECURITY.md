# Reporting a security problem

[Send a private report to the Daccord maintainers](https://github.com/DaccordProject/daccord/security/advisories/new). Sign in to GitHub, choose **Report a vulnerability**, and keep the details in the private report while we investigate. Use public issues only for ordinary bugs or general hardening suggestions.

We review reports against the latest published client and the current master branch, including the packages maintained in this repository. We normally deliver fixes in a new client release. If an older version is affected, include its version and platform so we can assess the impact on users who have yet to update.

Please include the affected platform, app version or commit, expected and observed behavior, likely impact and a minimal example using accounts and data you control. Redact tokens, invite links, personal messages, device identifiers, private keys and account details. If you suspect a credential is exposed, identify the affected integration privately and contact its owner for rotation. Never paste the credential or try to use it.

A maintainer will acknowledge the report in the private advisory, request clarification if needed and coordinate a fix and disclosure date with you. This is a volunteer project with no guaranteed turnaround. Follow up in the same report if you have new information or need an update. Wait for a coordinated release before publishing technical details.

Maintainers can find the [review and release checks](docs/security/repository-checks.md) in the security documentation.
