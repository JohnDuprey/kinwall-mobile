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

Tool: **Inno Setup 6**, as requested. No WiX, WixSharp, driver, injection, signing, server changes,
release publication or mobile device access. Build artifacts are explicitly unsigned.

Known no-go for a stronger promise: continuous all-virtual-desktop/exclusive-game protection and
resistance to same-user agent suspension are not established and cannot be claimed. This PoC
also lacks secure pairing/IPC/storage and production identity trust; it must not become a beta by
merely removing the Preview label. Service generation state is protected on disk; local agent logs
and same-user process/mutex controls are diagnostic, not trusted health attestations.
