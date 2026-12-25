# Nori on Windows

Run the x64 Setup executable to install Nori on Windows 10 version 2004 or later, or Windows 11. Choose the folder containing your checkouts on the workspace page. Open **Nori** from the Start menu. Windows **Installed apps** can remove Nori and its sensor startup task.

From a source checkout, double-click `Nori.cmd` or run it from PowerShell. Use **Pause** to suspend system sampling. Closing the window leaves Nori in the notification area. Double-click its tray icon to reopen the dashboard, or choose **Quit** to exit.

## Dashboard

| View | What it shows |
| --- | --- |
| Overview | Live CPU load and temperature, GPU, RAM, and battery readings with about two minutes of activity |
| Processor | Logical-processor tiles, package temperature, and CPU load and temperature histories over 2, 5, or 15 minutes |
| Graphics | Per-adapter integrated and discrete activity, named engines and processes, and shared and dedicated memory where Windows exposes counters |
| Workloads | Searchable and sortable process CPU and memory. Toggle grouping to see individual PIDs. |
| Network | Passive per-adapter throughput and a combined download and upload history. Virtual and physical adapters may observe the same traffic. |
| Power & storage | Battery level, charging state, and charge or discharge watts when available, plus local drive capacity and a timed Keep Awake control |
| Docker | Running containers and their CPU, memory, network, disk I/O, and PID counts from the local Windows Docker engine |
| Caches | On-demand sizes for known locations, with one-click recycling of the selected rebuildable cache |
| Accounts | Separate developer profile terminals and checkout shortcuts |
| Alerts | History of sustained CPU load, CPU temperature, and Windows low-memory signals, with optional tray notifications |

System CPU treats all logical processors as 100%. A process can use more than 100% of one core. Grouped working sets may count shared memory more than once. Windows hardware and drivers determine which GPU and battery readings are available. [Windows battery state](https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-system_battery_state)

## Temperature and cache cleanup

The **Processor** view reads CPU temperature from a local LibreHardwareMonitor sensor log. Setup installs the sensor provider and registers an on-demand task that Nori starts when it opens. The task runs the installed provider from Program Files with CPU-only logging and its web server disabled. On a first install without PawnIO, Setup downloads and verifies its installer. Windows can request elevation if the scheduled task is unavailable. Nori itself runs in your normal desktop session. [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) · [PawnIO](https://pawnio.eu/)

On **Caches**, scan known locations, select a measured cache, and click **Recycle selected cache**. Nori sends that cache folder to the Windows Recycle Bin and refreshes the sizes. Tool data such as Codex sessions and Docker VM disks only offers **Open location**. Empty the Recycle Bin in Windows when you want the space back.

Run `.\windows\Nori.cmd -Check` from the repository to verify the dashboard can read its Windows counters and discover workspace projects.

## Developer profiles

Store developer profiles in `.nori/profiles.json` in your **workspace root**, outside the checkout. Nori matches a checkout directory or the name of its `origin` repository to each profile's project and optional aliases. Unmatched checkouts use `personal`. Add or remove profiles in the local file and fill in your own GitHub login and Git author settings.

```json
{
  "personal": {
    "label": "Personal",
    "project": "",
    "githubLogin": "",
    "gitName": "",
    "gitEmail": ""
  },
  "work": {
    "label": "Work",
    "project": "work-project",
    "repositories": ["another-work-project"],
    "githubLogin": "",
    "gitName": "",
    "gitEmail": ""
  }
}
```

Open each profile in its own Nori terminal. Run `gh auth login --web --hostname github.com --git-protocol https` and `vercel login`, then complete sign-in in the browser using that profile's accounts. Verify the account with `gh api user --jq .login` and `vercel whoami`. A project hosted in a Vercel team can use `vercel teams switch <team>` inside its profile terminal.

Open **Accounts**, choose a workspace checkout, and use **Open terminal** to apply its assigned profile.

Each terminal uses its own GitHub CLI configuration and Vercel global configuration under `%LOCALAPPDATA%\Nori\windows`. Opening a project applies the configured Git author and GitHub credential username to that checkout. Git commands run in the Nori terminal use its GitHub CLI session for GitHub HTTPS remotes. GitHub CLI and Vercel CLI handle their own credential storage.

Git for Windows and GitHub CLI should be on PATH. Nori finds Vercel CLI and Node in `.nori/tools` when they are installed in the workspace, or uses Vercel CLI on PATH.

```powershell
# From the workspace root, if the CLI is missing
npm install --prefix .nori/tools --no-package-lock node@24 vercel
```

## Build the installer

Run `windows/Build-Installer.ps1` with `-Compiler` pointing to Inno Setup's `ISCC.exe` and `-SensorArchive` pointing to the official LibreHardwareMonitor 0.9.6 Windows ZIP. The build verifies the archive hash and emits `dist/Nori-0.10.0-windows-x64-setup.exe`. Use a licensed compiler for builds that require a commercial license. [Inno Setup downloads](https://jrsoftware.org/isdl.php) · [LibreHardwareMonitor release](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/tag/v0.9.6)
