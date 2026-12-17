# Windows Free time proof of concept

Phase 0 only: an unsigned .NET 10/WPF agent, a LocalSystem service and separate native x64/ARM64
Inno Setup installers. **Not a finished parental control or a measured Windows feasibility pass.**
There is no pairing, server connection, credential storage, app picker, website filtering or update
service. It never closes, kills or suspends a blocked app. See [POC-TEST.md](POC-TEST.md) before installing.

The installer deliberately starts a fake **locked** policy for **every local standard session**,
including other signed-in standard accounts. Use a disposable VM snapshot and test accounts.
Administrator accounts remain excluded, including unelevated UAC administrators and accounts
promoted into the local Administrators group. Unclassifiable/domain/Entra users are excluded and
logged, not represented as managed. Direct promotion is rechecked every second; nested group
changes beyond the live local Administrators list/token need a new logon and are unsupported.

## Build

On Windows with .NET 10 SDK and [Inno Setup 6](https://jrsoftware.org/isinfo.php):

```powershell
./windows/build.ps1 -Rid win-x64
./windows/build.ps1 -Rid win-arm64
./windows/check-package.ps1 -Rid win-x64
```

NuGet dependencies are locked. SDK `global.json` permits current .NET 10 feature bands; the workflow
records exact SDK/runner versions and Inno's actual compilation banner. Self-contained publishes
are untrimmed. The tool check verifies the compiler file without invoking its nonzero-exit help
command or assuming that the executable has a VERSIONINFO resource.
The SDK diagnostic runs inside `windows/` so it honors `global.json`. The compiler comes from the
hosted runner image; no WiX or WixSharp is used. This PoC has an independent fixed
`0.0.0` installer label, not a mobile release version. Do not attach it to production releases.
Service setup invokes `sc.exe` through a fully named function to avoid Windows PowerShell's `sc`
alias and loads only inbox Windows PowerShell modules, independent of a PowerShell 7 parent's
module path. Lifecycle transcripts live in the installer's `%TEMP%/KinwallPoC-*.log`; CI includes them in
the artifact. A service setup failure produces a nonzero installer exit code.

[Windows PoC CI](../.github/workflows/windows-poc.yml) runs on PRs touching Windows, manually,
or as a reusable workflow. It tests policy logic, cross-publishes both architectures, inspects native
PE headers/unsigned EXEs, packages and hashes the installers. Native x64 CI also tests real local
account tokens and installs/reinstalls/uninstalls the service, checks account/start type and ACLs,
and renders WPF Preview. Artifacts are `Kinwall-Free-time-PoC-win-x64-unsigned` and
`Kinwall-Free-time-PoC-win-arm64-unsigned`; each contains an installer, SHA-256, manifest and evidence.
ARM64 install/runtime and real desktop behavior require John's VM. Mac can compile the solution
with `dotnet build windows/Kinwall.Windows.sln` and run the pure `Tests` project; it cannot execute WPF.
ACL inspection requests explicit and inherited rules as SIDs directly, avoiding account-name
translation failures for unknown identities. `test-acls.ps1` exercises an unresolvable SID and
ensures Everyone, Authenticated Users and Users still cannot receive registry write access.

## Run and remove

Use the architecture from Windows **Settings → System → About → System type**. Download the
matching CI artifact, extract it, verify its SHA-256 against the included `.sha256`, then run its
`*-unsigned.exe` as a grown-up. The checksum checks transfer integrity, not publisher identity.
Windows may show browser, SmartScreen and **Unknown publisher** warnings. Keep Windows protection
enabled; an unsigned-app blocking policy may prevent this PoC. Installation needs admin approval;
the child agent runs as the standard user without elevation. This has no driver or injection.

Start **Kinwall Preview (proof of concept)** from Start on any account. Escape or Close preview exits.
Ordinary Preview never minimizes other apps. Additional developer modes:

```powershell
& "$env:ProgramFiles/KinwallPoC/Agent/Kinwall.Agent.exe" --preview --countdown
& "$env:ProgramFiles/KinwallPoC/Agent/Kinwall.Agent.exe" --preview --unlocked
& "$env:ProgramFiles/KinwallPoC/Agent/Kinwall.Agent.exe" --preview --backdrop-test
& "$env:ProgramFiles/KinwallPoC/Agent/Kinwall.Agent.exe" --test-target
& "$env:ProgramFiles/KinwallPoC/Service/Kinwall.Service.exe" --account
```

Countdown gives 15 fake seconds then locks; only Preview accepts fake state switches. The managed
agent stays locked. The test target is a separate borderless full-screen window; Escape closes it.
It is not an exclusive full-screen game. Preview is a separate process from management; close it
before recovery/update tests. It uses the Mac shield's hierarchy, native system colors, a large
heading, an allowed-app action and an always-visible Preview exit. Native colors support Windows
high contrast; screen reader, mixed DPI and keyboard testing remain VM checks.

### Open Kinwall and the backdrop spike

The overlay includes **Open Kinwall**, currently disabled with a visible explanation, and
**Open File Explorer**. No Edge window is allowed. The process AUMID used by the existing probe
cannot identify a specific browser window. The probe now also logs `windowAumid` and its HRESULT
from the public `SHGetPropertyStoreForWindow` / `System.AppUserModel.ID` property. A window AUMID
is taskbar grouping metadata, not proof of the current site. There is no verified Edge app/PWA
identity-to-origin mapping here; launching `msedge --app=<url>`, matching a title, or trusting its
PID would not establish one. No new privilege, browser debugging port or broad Edge allowance is
introduced. See [RESULTS.md](RESULTS.md) for the investigation and the remaining VM gate.

The installer creates the 64-bit `HKLM\SOFTWARE\Kinwall\FreeTimePoC` string value `ServerUrl`,
defaulting to `https://app.kinwall.family`. A grown-up may change it using elevated Registry Editor;
ordinary users inherit read access only. Upgrades preserve the value and uninstall removes it.
The agent reads this machine setting once at startup and rejects missing, relative, non-HTTPS,
or credential-bearing addresses. It never opens the address while window identity is unverified.
Restart the agent after changing it. This is explicitly PoC configuration; real pairing replaces it.

For the backdrop implementation, close ordinary Preview and run `--preview --backdrop-test` on
a disposable VM. This mode has a clearly labeled **Test backdrop (minimizes other windows)** button.
It opens our own test window, not Kinwall or Edge, and minimizes other visible top-level app windows
in this session. Desktop/taskbar/tool windows and already minimized windows are skipped. Each
successful minimize request records its HWND/PID; ending Preview restores surviving windows with
that identity that are still minimized. Apps are never closed, killed or suspended. This is PoC
bookkeeping, not a guarantee against HWND reuse or external window changes during the run.

The backdrop uses the existing monitor HWNDs, removes Topmost and places them below the known
test window. Clicking it requests focus back to that window. Stray Explorer activation keeps it
and re-minimizes Explorer app windows; **Open File Explorer** releases it intentionally. A blocked
app restores the full Topmost shield, and **Unlock test** hides the overlays. Policy tests also
cover another allowed app releasing the backdrop; Explorer is the only actual allowed app in this
PoC. Normal Preview and managed mode cannot start this synthetic test or grant an Edge exception.
Interactive focus, Z order, restore, multiple displays and desktop behavior still require John's VM.

Remove **Kinwall Free time (proof of concept)** in Windows Installed apps as a grown-up. Uninstall
stops/removes only its service and files, waits for agents to exit cooperatively, and never terminates
another app. A hung agent or open Preview fails update/removal rather than force-closing it; close
Preview or sign out the test account and retry. Protected service diagnostics remain in
`%ProgramData%/KinwallPoC`; per-user diagnostics remain in `%LOCALAPPDATA%/KinwallPoC`. They contain
local account SIDs, executable paths and package identities, stay local and may be removed after QA.

## Architecture and limits

- `Core/`: testable account/shield/fake-state policy. `Interop/`: documented Win32 calls and only
  public `IVirtualDesktopManager`. `Service/`: SCM `ServiceBase`, one-second WTS reconciliation,
  session-change diagnostics, user tokens/environment, `CreateProcessAsUser(winsta0\\default)` and
  held process handles bound to SID/logon identity. No privileged launch IPC surface.
- The service's read-only-to-users generation file tells old agents to exit after a service
  stop/restart. Agents also recheck their own account and SCM state every second. The service never
  uses a user-supplied heartbeat to decide that a process exists. An agent hang is not recovered;
  no duplicate agent or process termination is used. A same-user mutex can be squatted: this is a
  known PoC denial-of-service gap, not a security boundary.
- `SetWinEventHook` uses out-of-context foreground/show hooks and a rooted callback on a WPF
  message loop, with 200 ms reconciliation. Identity includes full process path, package family and
  AUMID. An ApplicationFrameHost window resolves a unique packaged child; ambiguity blocks it.
  This is a diagnostic identity spike, not production signature/hash trust or a cache.
- The only hard-coded allowance is the full Windows Explorer path, with no package identity.
  Unknown apps are blocked while locked. Open File Explorer hides shields explicitly; shell focus
  after a minimize does not hide them. Open Kinwall remains disabled pending a verified app-window
  and site identity; the backdrop is exercisable only in the explicit Preview test described above.
  Background sound/network/compute continue.
- One persistent WPF HWND per physical monitor is positioned in physical pixels with PerMonitorV2
  DPI awareness. State updates mutate text; only disconnecting a monitor closes its shield.
  Restored blocked windows trigger another minimize and topmost reassertion. Logs verify minimize
  results after ≥150 ms instead of treating `ShowWindowAsync` as proof.
- Topmost does not mean every virtual desktop. When a shield leaves the current desktop, the
  agent tries to move its own HWND to the foreground window's public desktop ID. There is no
  desktop enumeration, pin-all or switch notification. Empty desktops/Task View can expose no
  usable ID, so a gap can remain indefinitely. Query failures and move HRESULTs are logged.
- Poll-observed desktop gaps can undercount actual exposure by up to a polling interval plus
  scheduling delays. A screen recording is needed for pixel coverage. Exclusive full-screen,
  anti-cheat, elevated apps, secure desktop, Safe Mode and same-user interference have no coverage
  guarantee. Public APIs cannot promise universal pinning or game overlays. A no-gap promise is
  already a no-go under this architecture; narrower support needs John's measured acceptance.

The [test checklist](POC-TEST.md) is the measurement gate. A green package build is not that gate.
See [RESULTS.md](RESULTS.md) for evidence and open runtime questions.

API references: [session launch](https://learn.microsoft.com/en-us/windows/win32/api/wtsapi32/nf-wtsapi32-wtsqueryusertoken),
[out-of-context events](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-setwineventhook),
[virtual desktops](https://learn.microsoft.com/en-us/windows/win32/api/shobjidl_core/nn-shobjidl_core-ivirtualdesktopmanager),
[Inno architecture selection](https://jrsoftware.org/ishelp/topic_setup_architecturesallowed.htm).
