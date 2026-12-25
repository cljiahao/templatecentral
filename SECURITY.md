# Security Policy

## Supported Versions

| Version | Supported |
|---------|-----------|
| 9.x     | Yes — fixes ship in the next 9.x release (current: see `.claude-plugin/plugin.json`); there are no backport branches, so upgrade to the latest 9.x |
| < 9.0   | No        |

Versions here are **plugin** versions. The `<!-- protostar: <stack>@6.0.0 -->` marker in a scaffolded project's `AGENTS.md` is the harness *schema* version, not a plugin release: 9.x plugins write schema 6.0.0. 7.x and 8.x wrote the same schema under the older `<!-- templateCentral: ... -->` marker, which `protostar:migrate` renames.

## Reporting a Vulnerability

**Do not open a public GitHub issue for security vulnerabilities.**

Report privately via [GitHub Security Advisories](https://github.com/cljiahao/protostar/security/advisories/new).

Include:
- Description of the vulnerability
- Steps to reproduce
- Affected versions
- Suggested fix (if known)

**Response timeline:** acknowledgement within 48 hours; fix or mitigation within 14 days for confirmed issues.

## Scope

Protostar generates code. Insecure patterns in skill output (hardcoded secrets, missing auth, injection vectors) are in scope. Vulnerabilities in dependencies of a *scaffolded project* (not this plugin) should be reported to those dependencies' maintainers.
