$script:screen = 'Overview'
$script:lastReading = $null
$script:sampleTask = $null
$script:dockerTask = $null
$script:cacheTask = $null
$script:recycleTask = $null
$script:cacheMeasurements = $null
$script:cacheNote = ''
$script:paused = $false
$script:exiting = $false
$script:awakeUntil = $null
$script:nextReading = [datetime]::MinValue
$script:nextDocker = [datetime]::MinValue
$script:alertHistory = @()
$script:alertSince = @{}
$script:alertFired = @{}

$cacheLocations = @(
    @{ Name = 'npm package cache'; Path = "$env:LOCALAPPDATA\npm-cache\_cacache"; Kind = 'Cache' }
    @{ Name = 'npx downloads'; Path = "$env:LOCALAPPDATA\npm-cache\_npx"; Kind = 'Cache' }
    @{ Name = 'pnpm package store'; Path = "$env:LOCALAPPDATA\pnpm\store"; Kind = 'Cache' }
    @{ Name = 'pip wheels'; Path = "$env:LOCALAPPDATA\pip\Cache"; Kind = 'Cache' }
    @{ Name = 'uv package cache'; Path = "$env:LOCALAPPDATA\uv\cache"; Kind = 'Cache' }
    @{ Name = 'Playwright browsers'; Path = "$env:LOCALAPPDATA\ms-playwright"; Kind = 'Cache' }
    @{ Name = 'Go builds'; Path = "$env:LOCALAPPDATA\go-build"; Kind = 'Cache' }
    @{ Name = 'Cargo registry'; Path = "$env:USERPROFILE\.cargo\registry"; Kind = 'Cache' }
    @{ Name = 'Gradle dependencies'; Path = "$env:USERPROFILE\.gradle\caches"; Kind = 'Cache' }
    @{ Name = 'Maven dependencies'; Path = "$env:USERPROFILE\.m2\repository"; Kind = 'Cache' }
    @{ Name = 'Codex cache'; Path = "$env:USERPROFILE\.codex\cache"; Kind = 'Cache' }
    @{ Name = 'Codex sessions'; Path = "$env:USERPROFILE\.codex\sessions"; Kind = 'Tool data' }
    @{ Name = 'Codex plugins'; Path = "$env:USERPROFILE\.codex\plugins"; Kind = 'Tool data' }
    @{ Name = 'Claude cache'; Path = "$env:USERPROFILE\.claude\cache"; Kind = 'Cache' }
    @{ Name = 'Claude projects'; Path = "$env:USERPROFILE\.claude\projects"; Kind = 'Tool data' }
    @{ Name = 'Docker VM'; Path = "$env:LOCALAPPDATA\Docker\wsl"; Kind = 'Tool data' }
)

function Update-NoriProjects {
    $selection = [string]$projects.SelectedItem
    if (!$selection) { $selection = $profiles.personal.project }
    $projects.Items.Clear()
    foreach ($folder in (Get-ChildItem -LiteralPath $Workspace -Directory | Where-Object {
        Test-Path -LiteralPath (Join-Path $_.FullName '.git')
    })) {
        [void]$projects.Items.Add($folder.Name)
    }
    if ($projects.Items.Contains($selection)) { $projects.SelectedItem = $selection }
    elseif ($projects.Items.Count) { $projects.SelectedIndex = 0 }
    $terminal.Enabled = $projects.Items.Count -gt 0
    $folderButton.Enabled = $terminal.Enabled
}

function Update-NoriWorkloads {
    if (!$script:lastReading) { return }
    $entries = $script:lastReading.Processes
    if ($group.Checked) {
        $entries = foreach ($app in ($entries | Group-Object Name)) {
            $cpuReadings = @($app.Group | Where-Object { $null -ne $_.Cpu })
            [pscustomobject]@{
                Name = $app.Name
                Id = "$($app.Count) processes"
                Cpu = $(if ($cpuReadings.Count) { ($cpuReadings | Measure-Object Cpu -Sum).Sum })
                Bytes = ($app.Group | Measure-Object Bytes -Sum).Sum
            }
        }
    }
    if ($filter.Text) {
        $query = $filter.Text.Trim()
        $entries = $entries | Where-Object { $_.Name.IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or [string]$_.Id -eq $query }
    }
    $entries = switch ($workloadOrder.SelectedItem) {
        CPU { $entries | Sort-Object Cpu -Descending }
        Name { $entries | Sort-Object Name }
        default { $entries | Sort-Object Bytes -Descending }
    }
    $rows = @(foreach ($app in $entries) {
        $cpu = if ($null -ne $app.Cpu) { '{0:N1}%' -f $app.Cpu } else { 'Unavailable' }
        ,@($app.Name, $app.Id, $cpu, (Format-NoriSize $app.Bytes))
    })
    Set-NoriRows $workloadList $rows
}

function Start-NoriDocker {
    if ($script:dockerTask) { return }
    $executable = Get-Command docker.exe -ErrorAction SilentlyContinue
    $script:nextDocker = [datetime]::UtcNow.AddSeconds(10)
    if (!$executable) {
        $dockerState.Text = 'Docker CLI is not installed.'
        return
    }
    $dockerState.Text = 'Reading the local Docker engine...'
    $script:dockerTask = [Nori.Windows.Sampler]::DockerAsync($executable.Source)
}

function Complete-NoriDocker {
    try {
        $result = $script:dockerTask.GetAwaiter().GetResult()
        $rows = @(foreach ($line in ($result -split '\r?\n')) {
            if (!$line.Trim()) { continue }
            $container = ConvertFrom-Json -InputObject $line
            ,@($container.Name, $container.CPUPerc, $container.MemUsage, $container.NetIO, $container.BlockIO, $container.PIDs)
        })
        Set-NoriRows $dockerList $rows
        $dockerState.Text = if ($rows) { 'Local engine / running containers' } else { 'No running containers.' }
    } catch {
        Set-NoriRows $dockerList @()
        $dockerState.Text = 'Local Docker engine unavailable. Start Docker Desktop and refresh.'
    } finally {
        $script:dockerTask = $null
    }
}

function Complete-NoriCache {
    try {
        $measurements = $script:cacheTask.GetAwaiter().GetResult()
        $script:cacheMeasurements = $measurements
        $cacheBytes = 0L
        $dataBytes = 0L
        $rows = @(for ($index = 0; $index -lt $cacheLocations.Count; $index++) {
            $entry = $cacheLocations[$index]
            $reading = $measurements[$index]
            if ($entry.Kind -eq 'Cache') { $cacheBytes += $reading.Bytes } else { $dataBytes += $reading.Bytes }
            $size = if ($reading.Status -eq 'Not present') { '' } else { Format-NoriSize $reading.Bytes }
            ,@($entry.Name, $entry.Kind, $size, $reading.Status)
        })
        Set-NoriRows $cacheList $rows
        $cacheState.Text = $script:cacheNote + ('Measured caches {0}   /   Tool data {1}' -f (Format-NoriSize $cacheBytes), (Format-NoriSize $dataBytes))
    } catch {
        $cacheState.Text = 'Cache measurements are unavailable.'
    } finally {
        $script:cacheTask = $null
        $scan.Enabled = $true
        Update-NoriCacheSelection
    }
}

function Update-NoriCacheSelection {
    $openCache.Enabled = $cacheList.SelectedItems.Count -gt 0
    $cleanCache.Enabled = $false
    if (!$openCache.Enabled -or !$script:cacheMeasurements -or $script:cacheTask -or $script:recycleTask) { return }
    $index = $cacheList.SelectedIndices[0]
    $entry = $cacheLocations[$index]
    $measurement = $script:cacheMeasurements[$index]
    $cleanCache.Enabled = $entry.Kind -eq 'Cache' -and $measurement.Status -in @('Measured', 'Partial', 'Partial / time limit') -and
        $measurement.Bytes -gt 0
}

function Start-NoriCacheScan {
    $scan.Enabled = $false
    $cleanCache.Enabled = $false
    $cacheState.Text = $script:cacheNote + 'Measuring known locations...'
    $script:cacheTask = [Nori.Windows.Sampler]::ScanAsync([string[]]@($cacheLocations | ForEach-Object { $_.Path }))
}

function Complete-NoriRecycle {
    try {
        $script:recycleTask.GetAwaiter().GetResult()
        $script:cacheNote = "Recycled $($script:recycleName). "
    } catch {
        $script:cacheNote = 'Cleanup failed: ' + $_.Exception.GetBaseException().Message + ' '
    } finally {
        $script:recycleTask = $null
        Start-NoriCacheScan
    }
}

function Update-NoriAlertList {
    $rows = @(foreach ($alert in $script:alertHistory) { ,@($alert.Time.ToString('HH:mm:ss'), $alert.Text) })
    Set-NoriRows $alertList $rows
}

function Update-NoriAlerts($Reading) {
    if ($Reading.Span -gt 8 -or $Reading.Span -le 0) {
        $script:alertSince.Clear()
        $script:alertFired.Clear()
    }
    $rules = @{
        'CPU at or above 85% for one minute' = ($null -ne $Reading.Cpu -and $Reading.Cpu -ge 85)
        'CPU temperature at or above 90 C for one minute' = ($null -ne $Reading.Temperature -and $Reading.Temperature.Celsius -ge 90)
        'Windows signaled low physical memory for one minute' = ($Reading.MemoryState -eq 'Low physical memory')
    }
    foreach ($rule in $rules.Keys) {
        if (!$rules[$rule]) {
            $script:alertSince.Remove($rule)
            $script:alertFired.Remove($rule)
            continue
        }
        if (!$script:alertSince.ContainsKey($rule)) { $script:alertSince[$rule] = $Reading.At }
        if ($script:alertFired.ContainsKey($rule) -or ($Reading.At - $script:alertSince[$rule]).TotalSeconds -lt 60) { continue }
        $script:alertFired[$rule] = $true
        $script:alertHistory = @([pscustomobject]@{ Time = $Reading.At; Text = $rule }) + @($script:alertHistory | Select-Object -First 29)
        Update-NoriAlertList
        if ($notification.Checked) { $tray.ShowBalloonTip(6000, 'Nori', $rule, 'Warning') }
    }
}

function Add-NoriHistory($Chart, [object[]]$Values) {
    $numbers = [double[]]::new($Values.Count)
    for ($index = 0; $index -lt $Values.Count; $index++) {
        $numbers[$index] = if ($null -eq $Values[$index]) { [double]::NaN } else { [double]$Values[$index] }
    }
    $Chart.Push($numbers)
}

function Update-NoriDashboard($Reading) {
    if ($Reading.Span -gt 8) {
        Add-NoriHistory $activity @($null, $null, $null)
        Add-NoriHistory $networkChart @($null, $null)
        Add-NoriHistory $cpuHistory (,$null)
        Add-NoriHistory $tempHistory (,$null)
        Add-NoriHistory $gpuHistory @($null, $null, $null)
    }
    $script:lastReading = $Reading
    $memoryLoad = $null
    if ($Reading.TotalMemory -gt 0) { $memoryLoad = 100 * (1 - $Reading.FreeMemory / $Reading.TotalMemory) }
    $metrics.CPU.Value.Text = if ($null -ne $Reading.Cpu) { Format-NoriPercent $Reading.Cpu } else { 'Measuring' }
    $metrics.CPU.Detail.Text = "$([Environment]::ProcessorCount) logical processors"
    $metrics.CpuDetail.Value.Text = $metrics.CPU.Value.Text
    $metrics.CpuDetail.Detail.Text = 'Across all logical processors'
    $temperature = $Reading.Temperature
    $degrees = if ($temperature) { $temperature.Celsius }
    $tempValue = if ($temperature) { '{0:N0}{1}C' -f $degrees, [char]176 } else { 'No data' }
    $tempTone = if (!$temperature) { $muted } elseif ($degrees -ge 90) { $coral }
        elseif ($degrees -ge 75) { $amber } elseif ($degrees -ge 60) { $mint } else { $blue }
    $tempName = if ($temperature) { $temperature.Name } else { 'Sensor provider offline' }
    $startSensor.Visible = !$temperature -and (Test-Path -LiteralPath $sensorExe -PathType Leaf) -and
        !(Get-Process -Name 'LibreHardwareMonitor' -ErrorAction SilentlyContinue)
    foreach ($key in @('Temp', 'TempDetail')) {
        $metrics[$key].Value.Text = $tempValue
        $metrics[$key].Value.ForeColor = $tempTone
        $metrics[$key].Detail.Text = $tempName
    }
    $processorName.Text = if ($Reading.ProcessorName) { ($Reading.ProcessorName -replace '\((R|TM)\)', '').Trim() }
        else { 'Processor model unavailable' }
    $busiest = $Reading.Cores | Sort-Object Value -Descending | Select-Object -First 1
    $metrics.BusiestCore.Value.Text = if ($busiest) { Format-NoriPercent $busiest.Value } else { 'No data' }
    $metrics.BusiestCore.Detail.Text = if ($busiest) { 'CPU ' + $busiest.Name } else { 'Counters unavailable' }
    $metrics.GPU.Value.Text = if ($null -ne $Reading.Gpu) { Format-NoriGpuPercent $Reading.Gpu } else { 'No data' }
    $metrics.GPU.Detail.Text = if ($Reading.Adapters.Count -eq 1 -and $Reading.Adapters[0].Integrated -eq $true) { 'Integrated graphics' }
        elseif ($null -ne $Reading.Gpu) { 'Busiest graphics engine' } else { $Reading.GraphicsSource }
    $metrics.Memory.Value.Text = if ($null -ne $memoryLoad) { Format-NoriSize ($Reading.TotalMemory - $Reading.FreeMemory) } else { 'No data' }
    $metrics.Memory.Detail.Text = 'of {0} physical' -f (Format-NoriSize $Reading.TotalMemory)
    $metrics.Battery.Value.Text = if ($null -ne $Reading.Battery) { Format-NoriPercent $Reading.Battery } else { 'No data' }
    $metrics.Battery.Detail.Text = $Reading.Power
    $summary.Text = '{0} available RAM   /   {1}   /   Uptime {2}d {3}h' -f (Format-NoriSize $Reading.FreeMemory), $Reading.MemoryState, $Reading.Uptime.Days, $Reading.Uptime.Hours
    $memoryDetail.Text = "Available RAM  $(Format-NoriSize $Reading.FreeMemory)   /   $($Reading.MemoryState)`nCommit  $(Format-NoriSize $Reading.Committed) of $(Format-NoriSize $Reading.CommitLimit)"
    $batteryLabel.Text = if ($null -eq $Reading.Battery) { $Reading.Power }
        elseif ($null -ne $Reading.BatterySeconds) {
            '{0}   /   {1}%   /   {2:N0} min remaining' -f $Reading.Power, $Reading.Battery, ($Reading.BatterySeconds / 60)
        } else { '{0}   /   {1}%' -f $Reading.Power, $Reading.Battery }
    $batteryRate.Text = if ($null -eq $Reading.BatteryWatts) { 'Battery power rate unavailable' }
        elseif ($Reading.BatteryWatts -lt 0) { 'Discharging at {0:N1} W' -f (-$Reading.BatteryWatts) }
        elseif ($Reading.BatteryWatts -gt 0) { 'Charging at {0:N1} W' -f $Reading.BatteryWatts }
        else { 'Battery power rate 0 W' }
    Add-NoriHistory $activity @($Reading.Cpu, $Reading.Gpu, $memoryLoad)
    Add-NoriHistory $cpuHistory (,$Reading.Cpu)
    Add-NoriHistory $tempHistory (,$degrees)
    $gpuTypes = @($true, $false, $null)
    $gpuLoads = [object[]]::new($gpuTypes.Count)
    $gpuLegends = [bool[]]::new($gpuTypes.Count)
    for ($index = 0; $index -lt $gpuTypes.Count; $index++) {
        $type = $gpuTypes[$index]
        $adapters = @($Reading.Adapters | Where-Object { $_.Integrated -eq $type })
        $gpuLegends[$index] = $adapters.Count -gt 0
        $available = @($adapters | Where-Object { $null -ne $_.Utilization })
        if ($available.Count) { $gpuLoads[$index] = ($available | Measure-Object Utilization -Maximum).Maximum }
    }
    $gpuHistory.SetLegendVisibility($gpuLegends)
    Add-NoriHistory $gpuHistory $gpuLoads

    $downloads = @($Reading.Network | Where-Object { $null -ne $_.Download })
    $uploads = @($Reading.Network | Where-Object { $null -ne $_.Upload })
    $downRate = if ($downloads.Count) { ($downloads | Measure-Object Download -Sum).Sum }
    $upRate = if ($uploads.Count) { ($uploads | Measure-Object Upload -Sum).Sum }
    $networkState.Text = if ($Reading.Network.Count) {
        'Down {0}   /   Up {1}' -f (Format-NoriRate $downRate), (Format-NoriRate $upRate)
    } else { 'No active network adapters' }
    $downPoint = if ($null -ne $downRate) { $downRate / 1KB }
    $upPoint = if ($null -ne $upRate) { $upRate / 1KB }
    Add-NoriHistory $networkChart @($downPoint, $upPoint)
    if (!$script:paused) { $live.Text = 'Live   /   ' + $Reading.At.ToString('HH:mm:ss') }

    Update-NoriDetails
    Update-NoriAlerts $Reading
}

function Update-NoriDetails {
    $reading = $script:lastReading
    if (!$reading) { return }
    switch ($script:screen) {
        Processors {
            $coreGrid.SetCores([string[]]@($reading.Cores | ForEach-Object Name), [double[]]@($reading.Cores | ForEach-Object Value))
        }
        Graphics {
            $gpuRows = @(foreach ($adapter in ($reading.Adapters | Sort-Object Integrated -Descending)) {
                $kind = if ($adapter.Integrated -eq $true) { 'Integrated GPU' }
                    elseif ($adapter.Integrated -eq $false) { 'Discrete GPU' } else { 'Graphics adapter' }
                $adapterName = $adapter.Name -replace '\((R|TM)\)', ''
                ,@("$adapterName / $kind", (Format-NoriGpuPercent $adapter.Utilization), '')
                if ($null -ne $adapter.SharedBytes) { ,@('    Shared system memory', '', (Format-NoriSize $adapter.SharedBytes)) }
                if ($null -ne $adapter.DedicatedBytes) { ,@('    Dedicated memory', '', (Format-NoriSize $adapter.DedicatedBytes)) }
                foreach ($engine in $adapter.Engines) {
                    ,@(('    ' + $engine.Name), (Format-NoriGpuPercent $engine.Value), '')
                }
                foreach ($process in ($adapter.Processes | Select-Object -First 12)) {
                    ,@(('    ' + $process.Name), (Format-NoriGpuPercent $process.Value), 'Process')
                }
            })
            if (!$gpuRows.Count) {
                $gpuRows = ,@('Graphics adapter counters unavailable', '', '')
            }
            Set-NoriRows $gpuList $gpuRows
        }
        Workloads { Update-NoriWorkloads }
        Network {
            $rows = @(foreach ($adapter in $reading.Network) {
                ,@($adapter.Name, $adapter.Type, (Format-NoriRate $adapter.Download), (Format-NoriRate $adapter.Upload))
            })
            Set-NoriRows $adaptersList $rows
        }
        Power {
            $rows = @(foreach ($disk in $reading.Drives) {
                ,@($disk.Name, (Format-NoriSize ($disk.Total - $disk.Free)), (Format-NoriSize $disk.Free), (Format-NoriSize $disk.Total))
            })
            Set-NoriRows $drivesList $rows
        }
    }
}

function Select-NoriAwakeDuration([int]$Minutes) {
    $script:awakeMinutes = $Minutes
    foreach ($choice in $awakeChoices) {
        $selected = $choice.Tag -eq $Minutes
        $choice.BackColor = if ($selected) { [Drawing.ColorTranslator]::FromHtml('#245267') } else { $sidebar }
        $choice.ForeColor = if ($selected) { $mint } else { $ink }
        $choice.AccessibleDescription = if ($selected) { 'Selected duration' } else { '' }
    }
}

function Set-NoriAwake([bool]$Enabled) {
    if (![Nori.Windows.Sampler]::KeepAwake($Enabled)) {
        $awakeStatus.Text = 'Windows rejected the power request.'
        return
    }
    $script:awakeUntil = $null
    if ($Enabled) {
        $minutes = $script:awakeMinutes
        $script:awakeUntil = if ($minutes) { [datetime]::Now.AddMinutes($minutes) } else { [datetime]::MaxValue }
        $awakeStatus.Text = if ($minutes) { 'Awake until ' + $script:awakeUntil.ToString('HH:mm') } else { 'Sleep prevention is on' }
    } else { $awakeStatus.Text = 'Prevents the laptop from sleeping.' }
    $awake.Text = if ($Enabled) { 'Stop' } else { 'Start' }
    $awake.AccessibleName = if ($Enabled) { 'Stop Keep Awake' } else { 'Start Keep Awake' }
    foreach ($choice in $awakeChoices) { $choice.Enabled = !$Enabled }
}

function Switch-NoriPause {
    $script:paused = !$script:paused
    $pause.Text = if ($script:paused) { 'Resume' } else { 'Pause' }
    if ($trayPause) { $trayPause.Text = $pause.Text }
    $script:nextReading = [datetime]::MinValue
    if ($script:paused) { $live.Text = 'Monitoring paused' }
    else {
        $live.Text = 'Resuming monitoring'
        $script:alertSince.Clear()
    }
}

function Invoke-NoriTick {
    if ($script:awakeUntil -and [datetime]::Now -ge $script:awakeUntil) { Set-NoriAwake $false }
    if ($script:recycleTask -and $script:recycleTask.IsCompleted) { Complete-NoriRecycle }
    if ($script:cacheTask -and $script:cacheTask.IsCompleted) { Complete-NoriCache }
    if ($script:dockerTask -and $script:dockerTask.IsCompleted) { Complete-NoriDocker }
    if (!$script:paused -and $script:screen -eq 'Docker' -and [datetime]::UtcNow -ge $script:nextDocker) { Start-NoriDocker }
    if ($script:sampleTask -and $script:sampleTask.IsCompleted) {
        try {
            $result = $script:sampleTask.GetAwaiter().GetResult()
            if (!$script:paused) { Update-NoriDashboard $result }
        } catch {
            $live.Text = 'Reading unavailable'
        } finally {
            $script:sampleTask = $null
        }
    }
    if (!$script:paused -and !$script:sampleTask -and [datetime]::UtcNow -ge $script:nextReading) {
        $script:nextReading = [datetime]::UtcNow.AddSeconds(2)
        $script:sampleTask = $sampler.ReadAsync()
    }
}

function Start-NoriTemperatureSensor {
    if (!(Test-Path -LiteralPath $sensorExe -PathType Leaf)) { return }
    try {
        if ($UseSensorTask) {
            try {
                $scheduler = New-Object -ComObject 'Schedule.Service'
                $scheduler.Connect()
                $task = $scheduler.GetFolder('\').GetTask('Nori CPU Sensor')
                if ($task.Definition.Actions.Count -eq 1 -and $task.Definition.Actions.Item(1).Path -eq $sensorExe) {
                    [void]$task.Run($null)
                    return
                }
            } catch {
                # Installations using a different administrator account can request elevation interactively.
            }
        }
        if (!(Get-Process -Name 'LibreHardwareMonitor' -ErrorAction SilentlyContinue)) {
            Start-Process -FilePath $sensorExe -WorkingDirectory $sensorDirectory -WindowStyle Hidden -Verb RunAs
            $startSensor.Enabled = $false
        }
    } catch {
        $metrics.TempDetail.Detail.Text = 'Sensor start cancelled or unavailable'
    }
}

function Initialize-NoriDashboard {
    foreach ($choice in $awakeChoices) {
        $choice.Add_Click({ param($sender, $eventArgs) Select-NoriAwakeDuration $sender.Tag })
    }
    Select-NoriAwakeDuration 30
    $awakeStatus.Text = 'Prevents the laptop from sleeping.'
    $filter.Add_TextChanged({ Update-NoriWorkloads })
    $workloadOrder.Add_SelectedIndexChanged({ Update-NoriWorkloads })
    $group.Add_CheckedChanged({ Update-NoriWorkloads })
    foreach ($historyButton in $historyButtons) {
        $historyButton.Add_Click({
            param($sender, $eventArgs)
            $cpuHistory.VisiblePoints = $sender.Tag
            $tempHistory.VisiblePoints = $sender.Tag
            foreach ($option in $historyButtons) { $option.ForeColor = if ($option -eq $sender) { $mint } else { $muted } }
        })
    }
    $startSensor.Add_Click({ Start-NoriTemperatureSensor })
    $pause.Add_Click({ Switch-NoriPause })
    $awake.Add_Click({ Set-NoriAwake ($null -eq $script:awakeUntil) })
    $clear.Add_Click({ $script:alertHistory = @(); Update-NoriAlertList })
    $refreshDocker.Add_Click({ Start-NoriDocker })
    $scan.Add_Click({
        $script:cacheNote = ''
        Start-NoriCacheScan
    })
    $cacheList.Add_SelectedIndexChanged({ Update-NoriCacheSelection })
    $cleanCache.Add_Click({
        Update-NoriCacheSelection
        if (!$cleanCache.Enabled) { return }
        $entry = $cacheLocations[$cacheList.SelectedIndices[0]]
        $script:recycleName = $entry.Name
        $script:recycleTask = [Nori.Windows.CacheMaintenance]::RecycleAsync($entry.Path, $env:USERPROFILE)
        $scan.Enabled = $false
        $cleanCache.Enabled = $false
        $cacheState.Text = 'Moving ' + $entry.Name + ' to the Recycle Bin...'
    })
    $openCache.Add_Click({
        $entry = $cacheLocations[$cacheList.SelectedIndices[0]]
        if (Test-Path -LiteralPath $entry.Path -PathType Container) {
            Start-Process explorer.exe -ArgumentList ('"{0}"' -f $entry.Path)
        } else { $cacheState.Text = 'This location is not present.' }
    })
    $projects.Add_DropDown({ Update-NoriProjects })
    $terminal.Add_Click({
        $path = Join-Path $Workspace ([string]$projects.SelectedItem)
        Start-NoriTerminal (Get-NoriProjectProfile -Path $path -Profiles $profiles) $path
    })
    $folderButton.Add_Click({
        $path = Join-Path $Workspace ([string]$projects.SelectedItem)
        Start-Process explorer.exe -ArgumentList ('"{0}"' -f $path)
    })

    $cacheRows = @(foreach ($entry in $cacheLocations) { ,@($entry.Name, $entry.Kind, '', 'Scan to measure') })
    Set-NoriRows $cacheList $cacheRows
    if (!$pages.Contains($InitialPage)) { throw "Unknown Nori page: $InitialPage" }
    Show-NoriScreen $InitialPage
    if ($Check) {
        try {
            [void]$sampler.ReadAsync().GetAwaiter().GetResult()
            Start-Sleep -Milliseconds 750
            $reading = $sampler.ReadAsync().GetAwaiter().GetResult()
            Update-NoriDashboard $reading
            foreach ($name in @('Processors', 'Graphics', 'Network', 'Workloads', 'Power', 'Accounts', 'Overview')) {
                Show-NoriScreen $name
            }
            $sampleCache = [Nori.Windows.Sampler]::ScanAsync([string[]]@($PSScriptRoot)).GetAwaiter().GetResult()
            $hasIcons = [Nori.Windows.WindowAppearance]::HasWindowIcons($window.Handle)
            $nativeDpi = [Nori.Windows.WindowAppearance]::IsPerMonitorV2($window.Handle)
            if (!$window.ShowInTaskbar -or !$hasIcons) { throw 'The Nori window is missing its taskbar icons.' }
            if (!$nativeDpi) { throw 'Windows is scaling the Nori window without per-monitor DPI awareness.' }
            if ($activity.SampleCount -ne 1 -or $workloadList.Items.Count -eq 0 -or $sampleCache[0].Bytes -le 0) {
                throw 'Dashboard diagnostics found missing chart, workload, or cache data.'
            }
            $sampleTime = [datetime]::Now
            $ids = ',/gpu-nvidia/0/temperature/0,/intelcpu/0/temperature/0,/intelcpu/0/temperature/1'
            $names = 'Time,"GPU Package","CPU Package","Core Max"'
            $sampleRow = $sampleTime.ToString('G', [Globalization.CultureInfo]::InvariantCulture) + ',99,56,70'
            $sampleTemp = [Nori.Windows.TemperatureProvider]::ReadRow($ids, $names, $sampleRow, $sampleTime)
            $stale = [Nori.Windows.TemperatureProvider]::ReadRow($ids, $names, $sampleRow, $sampleTime.AddMinutes(1))
            if ($sampleTemp.Celsius -ne 56 -or $stale) { throw 'Temperature sensor selection or stale data handling failed.' }
            if ($PreviewDirectory) {
                [void](New-Item -ItemType Directory -Path $PreviewDirectory -Force)
                $window.ShowInTaskbar = $false
                $window.Show()
                [Windows.Forms.Application]::DoEvents()
                $pause.PerformClick()
                if (!$script:paused -or $pause.Text -ne 'Resume') { throw 'Pause did not stop monitoring.' }
                $pause.PerformClick()
                if ($script:paused -or $pause.Text -ne 'Pause') { throw 'Resume did not restore monitoring.' }
                for ($sampleIndex = 0; $sampleIndex -lt 6; $sampleIndex++) {
                    Start-Sleep -Milliseconds 1400
                    Update-NoriDashboard $sampler.ReadAsync().GetAwaiter().GetResult()
                    [Windows.Forms.Application]::DoEvents()
                }
                foreach ($preview in @('Overview', 'Processors', 'Graphics', 'Power', 'Caches')) {
                    Show-NoriScreen $preview
                    $window.PerformLayout()
                    [Windows.Forms.Application]::DoEvents()
                    if (!$footer.ClientRectangle.Contains($pause.Bounds)) {
                        throw 'The Pause button is clipped in the dashboard footer.'
                    }
                    if ($preview -eq 'Power') {
                        $awakeChoices[2].PerformClick()
                        if ($script:awakeMinutes -ne 120) { throw 'The 2-hour choice did not select the expected duration.' }
                        foreach ($choice in $awakeChoices) {
                            if ($choice.Top -ne $awake.Top -or $choice.Height -ne $awake.Height -or
                                !$awakeControls.ClientRectangle.Contains($choice.Bounds)) {
                                throw 'A Keep Awake choice is misaligned or clipped.'
                            }
                        }
                        if (!$awakeControls.ClientRectangle.Contains($awake.Bounds)) {
                            throw 'The Keep Awake action is clipped.'
                        }
                    }
                    $bitmap = [Drawing.Bitmap]::new($window.Width, $window.Height)
                    try {
                        $window.DrawToBitmap($bitmap, [Drawing.Rectangle]::new(0, 0, $bitmap.Width, $bitmap.Height))
                        $bitmap.Save((Join-Path $PreviewDirectory "$preview.png"), [Drawing.Imaging.ImageFormat]::Png)
                    } finally { $bitmap.Dispose() }
                }
                $window.Hide()
            }
            [pscustomobject]@{
                Screens = $pages.Count
                WindowIcons = $hasIcons
                PerMonitorDpi = $nativeDpi
                WindowDpi = [Nori.Windows.WindowAppearance]::WindowDpi($window.Handle)
                Width = $window.ClientSize.Width
                Height = $window.ClientSize.Height
                CPU = $reading.Cpu
                Cores = $reading.Cores.Count
                RenderedCores = $coreGrid.CoreCount
                TemperatureC = $(if ($reading.Temperature) { $reading.Temperature.Celsius })
                MemoryGB = [math]::Round($reading.TotalMemory / 1GB, 1)
                GPU = $reading.Gpu
                GPUAdapters = ($reading.Adapters.Name -join ', ')
                IntegratedGpu = ($reading.Adapters | Where-Object { $_.Integrated -eq $true } |
                    Select-Object -ExpandProperty Utilization -First 1)
                GraphicsSource = $reading.GraphicsSource
                NetworkAdapters = $reading.Network.Count
                Processes = $reading.Processes.Count
                Drives = $reading.Drives.Count
                Power = $reading.Power
                BatteryWatts = $reading.BatteryWatts
                CacheProbe = $sampleCache[0].Status
                Profiles = $profiles.Count
                Projects = $projects.Items.Count
            }
        } finally {
            $brandImage.Image.Dispose()
            $window.Dispose()
            $noriIcon.Dispose()
        }
        return
    }

    $script:tray = New-Object Windows.Forms.NotifyIcon
    $script:tray.Icon = $noriIcon
    $tray.Text = 'Nori'
    $trayMenu = New-Object Windows.Forms.ContextMenuStrip
    $trayOpen = $trayMenu.Items.Add('Open Nori')
    $script:trayPause = $trayMenu.Items.Add('Pause')
    $trayExit = $trayMenu.Items.Add('Quit')
    $tray.ContextMenuStrip = $trayMenu
    $trayOpen.Add_Click({ $window.Show(); $window.WindowState = 'Normal'; $window.Activate() })
    $tray.Add_DoubleClick({ $window.Show(); $window.WindowState = 'Normal'; $window.Activate() })
    $trayPause.Add_Click({ Switch-NoriPause })
    $trayExit.Add_Click({ $script:exiting = $true; $window.Close() })
    $window.Add_FormClosing({
        param($sender, $eventArgs)
        if (!$script:exiting -and $eventArgs.CloseReason -eq 'UserClosing') {
            $eventArgs.Cancel = $true
            $window.Hide()
        }
    })

    $script:timer = New-Object Windows.Forms.Timer
    $timer.Interval = 250
    $timer.Add_Tick({ Invoke-NoriTick })
    $window.Add_Shown({
        $tray.Visible = $true
        Invoke-NoriTick
        $timer.Start()
        if ($AutoStartSensor) { Start-NoriTemperatureSensor }
    })
    try {
        [Windows.Forms.Application]::Run($window)
    } finally {
        if ($script:awakeUntil) { [void][Nori.Windows.Sampler]::KeepAwake($false) }
        $timer.Dispose()
        $tray.Visible = $false
        $tray.Dispose()
        $trayMenu.Dispose()
        $brandImage.Image.Dispose()
        $window.Dispose()
        $noriIcon.Dispose()
    }
}
