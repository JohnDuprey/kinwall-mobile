# John's VM checklist (phase 0 gate)

Use a snapshot and separate grown-up/admin and Maya/standard test accounts. Installing this PoC
locks **all** local standard accounts, with only File Explorer allowed. Do not install on a daily-use
PC yet. No phone/tablet access is involved. Leave UAC, Defender and Smart App Control enabled.

First confirm **Settings → System → About → System type**: is this Windows 11 ARM64 or x64?
Choose its native installer. Record Windows edition/build, architecture, VM product/version,
CPU/GPU, monitor count/resolutions/scales, refresh rate and snapshot name in the results below.
ARM64 emulating x64 does not prove native x64 gaming/service behavior.

1. **Accounts.** As admin, install and run Start → Kinwall Preview; exit with Escape. Run
   `Service/Kinwall.Service.exe --account` from Program Files both elevated and unelevated: `Kind:1`
   means Admin, `Kind:0` Standard, `Kind:2` Unknown. No managed agent should run for admin. Sign in
   as Maya and check its SID/classification in `%ProgramData%/KinwallPoC/service.jsonl` and its own
   `%LOCALAPPDATA%/KinwallPoC/agent-*.jsonl`. As admin, promote the disposable Maya account; switch
   back without logging off: the managed agent should exit within about 1 second. Revert the test
   account only after testing, sign out/in and verify its standard classification again.
2. **SYSTEM launch and restart.** In Maya's session, open a blocked app; expect it minimized and
   shields visible. From Explorer run `windows/measure-recovery.ps1` from this branch in ordinary
   PowerShell (`-ExecutionPolicy Bypass -File ...` for this downloaded QA script if needed).
   The script ends only the installed helper agent, five trials, and records kill-to-agent-ready
   milliseconds in `%LOCALAPPDATA%/KinwallPoC/recovery-*.json`. **Target: every trial ≤5000 ms.**
   Also screen-record visible recovery, since ready does not prove coverage. Test Task Manager
   End task manually, fast switching with a second standard account, logoff/reconnect and a
   service restart from admin. Standard users must be denied service stop, binary changes and
   ProgramData writes. Suspended/hung-agent recovery is a known unimplemented gap; do not leave
   an agent suspended. No service/session launch measurement is claimed from build CI.
3. **Foreground and identity.** Activate a classic Win32 app, packaged Win32/Store app and a real
   ApplicationFrameHost-hosted UWP app if available. In foreground log entries check full path,
   package family and AUMID. A hosted UWP must resolve its unique packaged child, not just trust
   ApplicationFrameHost. Record app names, versions and identities. If your Windows build has no
   hosted UWP installed, write **not tested**, not pass. Restores must be minimized repeatedly;
   minimize-result entries should say `minimized:true`. An unresolvable identity remains blocked.
4. **Every monitor and steady updates.** Add two VM displays if supported; include different scales
   and a monitor left of the primary. Test resize/hot-plug, Alt+Tab, Win+D and repeated restores.
   Watch 60 seconds of shield updates; `shield-snapshot` handle arrays should stay unchanged on
   unchanged displays. Preview `--countdown` should change text without recreating HWNDs. Screen
   record for flicker; logs alone cannot prove it. Open File Explorer should dismiss shields until
   the next blocked app; minimizing must not close apps or stop their sound/downloads.
5. **Virtual desktops / Task View.** Screen record Win+Ctrl+Right/Left between populated and empty
   desktops, Win+Tab Task View, creating/deleting desktops, then a blocked restore on each monitor.
   Note frames/refresh rate and longest visible exposure. Compare `desktop-gap-start/end` and
   `desktop-move.result` (HRESULT) to the video. Logs start only at detection and undercount the
   actual switch interval. A missing gap-end means unresolved coverage. State whether empty
   desktops and Task View remain usable; do not infer pin-to-all-desktops from topmost.
6. **Full-screen.** Before sign-in as Maya, launch the installed Agent with `--test-target` via
   Explorer; this creates a separate borderless full-screen test window. In locked Maya it should
   minimize and stay covered even when restored. Repeat with a real borderless game, then an
   exclusive full-screen game if the VM supports it. Record game/version/render mode, all displays,
   minimize delay, restore behavior, sound continuing and any uncovered frames. VM success does
   not prove physical x64 GPU/anti-cheat support; that remains a separate gate.
7. **Open Kinwall stays disabled.** On the managed shield, check the visible explanation and disabled
   Open Kinwall button. Normal Edge, `msedge --app=https://app.kinwall.family`, an installed Kinwall
   PWA, and another site's app/PWA must all remain blocked. Never add a blanket Edge exception.
   In the admin session, inspect the 64-bit `HKLM\SOFTWARE\Kinwall\FreeTimePoC\ServerUrl` setting;
   confirm default HTTPS, preservation on reinstall and removal on uninstall. In Maya's session,
   reading must work and writing must be denied. Using admin Registry Editor, temporarily set an
   `http://kinwall.example` address, restart the agent and verify it reports missing valid HTTPS
   configuration; restore the intended HTTPS setting afterward. Do not use real credentials in URLs.
8. **Backdrop QA (synthetic window only).** Use the admin session so the managed agent does not
   interfere. Close other Previews. Open two disposable apps and Explorer; leave one app already
   minimized. Run `Agent/Kinwall.Agent.exe --preview --backdrop-test` from Program Files, then
   select **Test backdrop (minimizes other windows)**. Other visible apps should minimize without
   closing; sound/downloads should continue. The labeled test window should sit above a desktop-
   covering backdrop on each monitor. It is not Kinwall or Edge. Clicking the backdrop must return
   focus to that test window. Click desktop/taskbar or restore Explorer indirectly: the backdrop must
   remain and Explorer windows must re-minimize. Click **Open File Explorer** on the backdrop or test
   window: overlays must disappear and Explorer must remain usable. Click **Test backdrop again**,
   then restore a blocked app: it must minimize and the shield must return Topmost. Use the shield's
   test button again and select **Unlock test**: all overlays must hide. Repeat across multiple
   monitors/DPI and virtual desktops. Close Preview with Escape, its exit button, or **End preview
   and restore windows**: only still-minimized windows minimized by this run should restore; the
   initially minimized app must stay minimized. Check `minimize-result`, `restore-request`,
   `kinwall-focus` and `shield-snapshot.BehindKinwall` against a recording, including focus denial.
9. **Edge identity spike (admin session).** Close the backdrop test and run ordinary Preview to
   collect foreground diagnostics without minimizing anything. With the same Edge profile, open
   ordinary tabs (Kinwall and a different site), `--app=<HTTPS URL>`, installed Kinwall PWA and another
   PWA. Activate each and record `Identity.Aumid`, `windowAumid`, `windowAumidResult`, HWND and PID.
   Try external links, redirects, another origin in the app window and concurrent normal Edge.
   Record exact Edge version/profile, installed app identity and current visible URL with video.
   Distinct AUMIDs alone do not prove current-origin enforcement; there is no automatic enablement.
   Missing/ambiguous IDs and any unrelated page sharing an identity must remain a blocked finding.

Finish by closing Preview, signing out test accounts if needed, and uninstalling from admin
Installed apps. Verify `Get-Service KinwallPoC -ErrorAction SilentlyContinue` returns nothing and
no managed agents remain. Check reinstall/update while locked before uninstalling if time allows.
If update/removal refuses a hung agent, sign out that test session; do not terminate other apps.

## Results to fill in (attach logs/video to the draft PR)

Date/commit/artifact SHA-256: _pending_

Windows/VM/architecture/displays/scales/GPU/snapshot: _pending_

| Gate | Measured result / max latency | Pass, fail or not tested | Log/video reference |
| --- | --- | --- | --- |
| Standard, admin/UAC and live promotion | | | |
| SYSTEM launch + 5 restart trials (≤5 s each) | | | |
| Win32, Store and hosted UWP identity | | | |
| Two monitors, stable HWNDs, flicker and allowed transition | | | |
| Populated/empty desktops and Task View gap | | | |
| Borderless and exclusive game | | | |
| Install/update/uninstall and standard-user denial paths | | | |
| Disabled Open Kinwall, HTTPS registry and Edge/PWA identities | | | |
| Synthetic backdrop, stray/explicit Explorer, blocked, unlock and restore | | | |

Decision: _phase 0 pending; accept named gaps, narrow support, or stop_. Never convert an unrun
case into a pass. Keep logs local unless you choose to share them; they include account SIDs and paths.
