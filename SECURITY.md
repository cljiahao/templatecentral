# Security Policy

## Supported Versions

| Version | Supported |
|---------|-----------|
| 8.x     | Yes — fixes ship in the next 8.x release (current: see `.claude-plugin/plugin.json`); there are no backport branches, so upgrade to the latest 8.x |
| 7.x     | Yes — fixes ship in the next 7.x release; there are no backport branches, so upgrade to the latest 7.x |
| < 7.0   | No        |

Versions here are **plugin** versions. The `<!-- templateCentral: <stack>@6.0.0 -->` marker in a scaffolded project's `AGENTS.md` is the harness *schema* version, not a plugin release: 7.x and 8.x plugins still write schema 6.0.0.

## Reporting a Vulnerability

**Do not open a public GitHub issue for security vulnerabilities.**

Report privately via [GitHub Security Advisories](https://github.com/cljiahao/templatecentral/security/advisories/new).

Include:
- Description of the vulnerability
- Steps to reproduce
- Affected versions
- Suggested fix (if known)

**Response timeline:** acknowledgement within 48 hours; fix or mitigation within 14 days for confirmed issues.

## Scope

templateCentral generates code. Insecure patterns in skill output (hardcoded secrets, missing auth, injection vectors) are in scope. Vulnerabilities in dependencies of a *scaffolded project* (not this plugin) should be reported to those dependencies' maintainers.
