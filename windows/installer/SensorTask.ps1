[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Install', 'Stop', 'Remove')][string]$Action,
    [Parameter(Mandatory)][string]$InstallDirectory
)

$ErrorActionPreference = 'Stop'
$taskName = 'Nori CPU Sensor'
$installPath = [IO.Path]::GetFullPath($InstallDirectory)
$programFiles = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
$expectedPath = Join-Path $programFiles 'Nori'
if ($installPath -ne $expectedPath) { throw 'The automatic sensor task requires the protected Nori installation directory.' }

$sensorPath = Join-Path $installPath 'sensor\LibreHardwareMonitor.exe'
$launcherPath = Join-Path $installPath 'Nori.exe'
$dashboardPath = Join-Path $installPath 'windows\Nori.ps1'
$scheduler = New-Object -ComObject 'Schedule.Service'
$scheduler.Connect()
$folder = $scheduler.GetFolder('\')
$task = $null
try { $task = $folder.GetTask($taskName) } catch {
    if ($_.Exception.GetBaseException().HResult -ne -2147024894) { throw }
}
if ($task -and ($task.Definition.Actions.Count -ne 1 -or $task.Definition.Actions.Item(1).Path -ne $sensorPath)) {
    throw 'A different program already owns the Nori CPU Sensor task.'
}

if ($Action -in @('Stop', 'Remove')) {
    if ($task -and $task.State -in @(2, 4)) { $task.Stop(0) }
    foreach ($application in (Get-CimInstance Win32_Process -Filter "Name='Nori.exe' OR Name='LibreHardwareMonitor.exe'")) {
        if ($application.ExecutablePath -eq $launcherPath) {
            Get-CimInstance Win32_Process -Filter "ParentProcessId=$($application.ProcessId) AND Name='powershell.exe'" |
                Where-Object { $_.CommandLine -like "*-File `"$dashboardPath`"*" } |
                ForEach-Object { Stop-Process -Id $_.ProcessId -ErrorAction SilentlyContinue }
        }
        if ($application.ExecutablePath -in @($launcherPath, $sensorPath)) {
            Stop-Process -Id $application.ProcessId -ErrorAction SilentlyContinue
        }
    }
    if ($task -and $Action -eq 'Remove') { $folder.DeleteTask($taskName, 0) }
    return
}

foreach ($path in @($installPath, (Split-Path -Parent $sensorPath), $sensorPath)) {
    $entry = Get-Item -LiteralPath $path -Force
    if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'The sensor install contains a link or junction.' }
}
$user = [Security.Principal.WindowsIdentity]::GetCurrent()
$definition = $scheduler.NewTask(0)
$definition.RegistrationInfo.Description = 'Starts the installed Nori CPU temperature provider on demand.'
$definition.Principal.UserId = $user.Name
$definition.Principal.LogonType = 3   # Interactive token
$definition.Principal.RunLevel = 1    # Highest available
$definition.Settings.AllowDemandStart = $true
$definition.Settings.DisallowStartIfOnBatteries = $false
$definition.Settings.StopIfGoingOnBatteries = $false
$definition.Settings.ExecutionTimeLimit = 'PT0S'
$definition.Settings.MultipleInstances = 2 # Ignore a repeated launch while the provider is running.
$execute = $definition.Actions.Create(0)
$execute.Path = $sensorPath
$execute.WorkingDirectory = Split-Path -Parent $sensorPath
# The dashboard user may run/read this fixed action. Only administrators and SYSTEM can modify it.
$descriptor = "O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;$($user.User.Value))"
[void]$folder.RegisterTaskDefinition($taskName, $definition, 22, $user.Name, $null, 3, $descriptor)
