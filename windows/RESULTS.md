# Phase 0 evidence

The interactive gate is **pending John's Windows VM**. No timings or desktop/game outcomes have
been invented. Record VM results in [POC-TEST.md](POC-TEST.md) and attach the timing logs/video to the draft PR.

| Required proof | Runnable evidence | Current result |
| --- | --- | --- |
| Standard vs admin by SID/groups | `Service --account`, policy tests, Windows real-token tests | Policy tests pass locally; live token/UAC/promotion requires Windows CI/VM. |
| SYSTEM per-session launch and restart ≤5 s | Installed service, `measure-recovery.ps1`, launch/ready logs | One-second reconciliation by design; measured child-session recovery pending VM. CI can verify SYSTEM service lifecycle only. |
| Foreground hook and Win32/Store/hosted identity | Agent foreground/event logs and minimize result | Implemented with out-of-context hooks and packaged-child resolution; app matrix pending VM. |
| Minimize + steady all-display shield | Persistent HWND snapshots, Preview/render, two-display checklist | Local Windows cross-compile possible; visual/flicker/minimize timing pending Windows. |
| Virtual desktop / Task View gap | Public IVirtualDesktopManager move/query and gap logs | No pin-all/switch event API. Empty desktop/Task View can leave indefinite gap; measurement pending VM. |
| Borderless/full-screen game | `Agent --test-target`, game checklist | Borderless harness implemented; runtime and exclusive game pending VM/physical x64 GPU. |
| Kinwall-only Edge window | Process/window AUMID diagnostic logs; Edge/PWA matrix in POC-TEST | **Not established. Open Kinwall stays disabled; Edge remains blocked.** |
| Backdrop transitions and restore | Policy tests; `--preview --backdrop-test` using our own known HWND | Policy tests and cross-build pass locally; focus, Z order, desktop coverage, minimize/restore pending VM. |
| HTTPS PoC configuration | Installer HKLM default, upgrade preservation/ACL/uninstall CI checks; URL validation tests | Implemented without pairing; native installer checks run in Windows CI. |

## Edge identity investigation

The existing `GetApplicationUserModelId` call reads process identity. Normal Edge and app windows
can share a browser process, so no process-wide Edge exception is safe. The public
[window property store](https://learn.microsoft.com/en-us/windows/win32/api/shellapi/nf-shellapi-shgetpropertystoreforwindow)
exposes [System.AppUserModel.ID](https://learn.microsoft.com/en-us/windows/win32/properties/props-system-appusermodel-id),
but Microsoft documents it as explicit application/taskbar grouping metadata. It neither reports
the current URL nor authenticates that URL. Our probe logs the explicit window value separately;
an absent value stays absent rather than falling back to a process ID for authorization.
[PWA link handling](https://learn.microsoft.com/en-us/microsoft-edge/progressive-web-apps/how-to/handle-urls)
also supports scope extensions, so an app identity alone is not an origin allowlist.

This Mac cannot run the required Windows/Edge comparison. No empirical claim is made that all Edge
PWAs lack distinct AUMIDs, or that Windows inherently requires extra privileges to distinguish them.
What is missing is a verified, documented mapping from the configured HTTPS origin to a specific
window, including redirects and later navigation, ordinary Edge and another PWA in the same profile.
Therefore the coordinator-authorized fallback is implemented: Open Kinwall is visibly disabled,
there is no browser launch or allowance, and the backdrop/minimize/restore code runs only against
our known synthetic window in opt-in Preview. A VM identity log is evidence for further work, not
permission to enable an AUMID-only exception. The service/agent privilege split stays unchanged.

Tool: **Inno Setup 6**, as requested. No WiX, WixSharp, driver, injection, signing, server changes,
release publication or mobile device access. Build artifacts are explicitly unsigned.

Known no-go for a stronger promise: continuous all-virtual-desktop/exclusive-game protection and
resistance to same-user agent suspension are not established and cannot be claimed. This PoC
also lacks secure pairing/IPC/storage and production identity trust; it must not become a beta by
merely removing the Preview label. Service generation state is protected on disk; local agent logs
and same-user process/mutex controls are diagnostic, not trusted health attestations.
