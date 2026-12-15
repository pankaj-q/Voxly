# Security Policy

## Supported Versions

| Version | Supported          |
| ------- | ------------------ |
| 1.1.x   | :white_check_mark: |
| < 1.1.0 | :x:                |

## Built-In Protections

- **Cryptographically Signed Releases:** Binary downloads (`Voxly-macos-arm64.tar.gz`, `Voxly-windows-x64.zip`, `Voxly-windows-arm64.zip`) are verified against an Ed25519-signed `manifest.json` (`voxly-ed25519-v1`) pinned to the exact GitHub release tag, plus `SHA-256` checksum and zip-slip/symlink path rejection.
- **OS Secret Storage:** API keys (Groq, OpenAI, Cloud LLM) are encrypted with **macOS Keychain** on macOS and **Windows DPAPI (`CryptProtectData`)** on Windows.

## Reporting a Vulnerability

Please **do not** report security vulnerabilities through public GitHub issues.

Instead, report them privately using GitHub's built-in **Private Vulnerability Reporting**:

1. Open the **Security** tab of [`pankaj-q/Voxly`](https://github.com/pankaj-q/Voxly/security).
2. Click **Report a vulnerability** (or open **Advisories → New draft security advisory**).
3. Include steps to reproduce, affected OS (`macOS` or `Windows x64 / ARM64`), Voxly version, and impact.

You will receive an acknowledgment within **48 hours** and status updates as a fix is prepared and released.
