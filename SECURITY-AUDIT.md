# Security Audit

- **Last audit:** 2026-12-09 (AI-assisted, Claude, iterative loop)
- **Audited commit:** 11763fff2345082d0e415064ba20b5d3f71858ce
- **Result:** clean with accepted risks after 2 passes (Rust crates tested locally with cargo; Swift, Android and workflow changes are static review only, CI verifies them)
- **Method:** see AUDIT-PROMPT.md template (checklist + fix-until-clean loop)

## Findings fixed
| # | Severity | Area | Summary | Fix commit |
|---|----------|------|---------|------------|
| 1 | Medium | Supply chain | serde_json 1.0.154 (stack overflow on untrusted JSON, RUSTSEC-2026-0650, plus 0649 and 0659) parsed relay, remote-seat and mirror input; Cargo.lock now serde_json 1.0.157 and serde 1.0.230 (the pinned 1.0.229 was yanked). | 11763ff |
| 2 | Medium | DoS / crypto | parlor-mirror read Argon2 parameters from the synced-folder manifest unbounded, so anyone with write access to the folder could make a device allocate gigabytes or spin before the passphrase check. Parameters are now bounded (`KdfParams::within_limits`), with tests. | 11763ff |
| 3 | Low | Crypto | parlor-remote's STUN transaction id was derived from the pid, port and a zero timer (predictable). It now comes from OS-seeded randomness, with a test. | 11763ff |
| 4 | Low | Injection | ScreenScraper artwork URLs were accepted when the host merely ended in "screenscraper.fr" (`evilscreenscraper.fr`); now the host or a subdomain only, with a test. | 11763ff |
| 5 | Low | Supply chain / CI | r0adkll/upload-google-play, signpath submit action and softprops/action-gh-release (jobs holding the Play service account, signing token and release token) pinned to commit SHAs; the Gradle version name from the tag now goes through an env var rather than `${{ }}` in `run:`. | 11763ff |
| 6 | Low | Hardening | parlor-mirror's chunk-length check could overflow on 32-bit targets (`4 + len`); rewritten without addition. | 11763ff |

## Accepted risks (do not re-raise)
- `com.apple.security.cs.disable-library-validation` on the Mac app: required to load the libretro cores.
- Netplay and remote-seat peers inside one relay room are mutually trusted (the room code and, for seats, the 80-bit fragment secret are the gate); wire input is validated and size-capped.
- Unmaintained transitive crates zbus_names, zvariant, zvariant_derive (RUSTSEC-2026-0370/0371/0372, Linux desktop dependency tree): no vulnerability, no upgrade path until upstream moves.
- Remaining workflow actions are tag-pinned first-party or build-only (no secrets in those jobs); Dependabot keeps them current.

## Owner action required
- None. (Optional: branch protection; pin the remaining tag-pinned actions in desktop.yml/ci.yml to SHAs.)

## History
| Date | Commit | Passes | Result |
|------|--------|--------|--------|
| 2026-12-09 | 11763ff | 2 | clean with accepted risks |
