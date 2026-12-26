[CmdletBinding()]
param(
    [string]$Workspace,
    [string]$SensorDirectory,
    [switch]$AutoStartSensor,
    [switch]$UseSensorTask,
    [switch]$Check,
    [string]$PreviewDirectory,
    [string]$InitialPage = 'Overview'
)

$ErrorActionPreference = 'Stop'
if ($PreviewDirectory -and !$Check) { throw 'PreviewDirectory requires Check.' }
if (!$Workspace) { $Workspace = Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.Management, Microsoft.VisualBasic
$sources = @('Telemetry.cs', 'Graphics.cs', 'Temperature.cs', 'CacheMaintenance.cs', 'Views.cs') | ForEach-Object { Join-Path $PSScriptRoot $_ }
Add-Type -Path $sources -ReferencedAssemblies System.Management, System.Core, System, System.Drawing, System.Windows.Forms, Microsoft.VisualBasic
[Nori.Windows.WindowAppearance]::EnableNativeDpi()
[Nori.Windows.WindowAppearance]::IdentifyForTaskbar()
[Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)
[System.Windows.Forms.Application]::EnableVisualStyles()
. (Join-Path $PSScriptRoot 'Profiles.ps1')
$profiles = Read-NoriProfiles -Workspace $Workspace
if (!$SensorDirectory) { $SensorDirectory = Join-Path $Workspace '.nori\tools\libre-hardware-monitor' }
$sensorExe = Join-Path $sensorDirectory 'LibreHardwareMonitor.exe'
$sampler = [Nori.Windows.Sampler]::new($sensorDirectory)

$background = [Drawing.ColorTranslator]::FromHtml('#0B1726')
$sidebar = [Drawing.ColorTranslator]::FromHtml('#111E30')
$panelColor = [Drawing.ColorTranslator]::FromHtml('#1A3047')
$ink = [Drawing.ColorTranslator]::FromHtml('#EAF4FC')
$muted = [Drawing.ColorTranslator]::FromHtml('#A4BDCE')
$mint = [Drawing.ColorTranslator]::FromHtml('#69E1CD')
$blue = [Drawing.ColorTranslator]::FromHtml('#62B6FC')
$violet = [Drawing.ColorTranslator]::FromHtml('#C0A1FF')
$amber = [Drawing.ColorTranslator]::FromHtml('#FFBC79')
$coral = [Drawing.ColorTranslator]::FromHtml('#FF8A8D')

function New-NoriLabel([string]$Text, [int]$Size = 11, [Drawing.Color]$Color = $ink) {
    $label = New-Object Windows.Forms.Label
    $label.Text = $Text
    $label.Font = [Drawing.Font]::new('Segoe UI', $Size)
    $label.ForeColor = $Color
    $label.AutoSize = $true
    $label.UseMnemonic = $false
    return $label
}

function New-NoriButton([string]$Text) {
    $button = New-Object Nori.Windows.DashboardButton
    $button.Text = $Text
    $button.AutoSize = $true
    $button.Padding = [Windows.Forms.Padding]::new(9, 3, 9, 3)
    $button.FlatStyle = 'Flat'
    $button.FlatAppearance.BorderSize = 0
    $button.BackColor = $panelColor
    $button.ForeColor = $ink
    $button.UseMnemonic = $false
    return $button
}

function New-NoriFlow {
    $flow = New-Object Windows.Forms.FlowLayoutPanel
    $flow.Dock = 'Fill'
    $flow.WrapContents = $false
    return $flow
}

function New-NoriTable([string[]]$Columns, [int[]]$Widths) {
    $table = New-Object Nori.Windows.DashboardTable
    $table.Dock = 'Fill'
    $table.View = 'Details'
    $table.FullRowSelect = $true
    $table.MultiSelect = $false
    $table.HeaderStyle = 'Nonclickable'
    $table.HideSelection = $false
    $table.BorderStyle = 'None'
    $table.BackColor = $panelColor
    $table.ForeColor = $ink
    for ($column = 0; $column -lt $Columns.Count; $column++) {
        [void]$table.Columns.Add($Columns[$column], $Widths[$column])
    }
    $table.SetColumnWeights($Widths)
    return $table
}

function Set-NoriRows($Table, [object[]]$Rows) {
    $selected = if ($Table.SelectedItems.Count) { $Table.SelectedItems[0].Text }
    $top = if ($Table.TopItem) { $Table.TopItem.Index } else { 0 }
    $Table.BeginUpdate()
    try {
        $Table.Items.Clear()
        foreach ($values in $Rows) {
            $row = $Table.Items.Add([string]$values[0])
            for ($column = 1; $column -lt $values.Count; $column++) {
                [void]$row.SubItems.Add([string]$values[$column])
            }
            if ($selected -and $row.Text -eq $selected) { $row.Selected = $true }
        }
        if ($Table.Items.Count -gt $top) { $Table.TopItem = $Table.Items[$top] }
    } finally {
        $Table.EndUpdate()
    }
}

function New-NoriChart([string[]]$Names, [Drawing.Color[]]$Colors, [string]$Unit, [Nullable[double]]$Maximum, [Nullable[double]]$Minimum) {
    $chart = New-Object Nori.Windows.HistoryView
    $chart.Dock = 'Fill'
    $chart.BackColor = $background
    $chart.Configure($Names, $Colors, $Unit, $Minimum, $Maximum)
    return $chart
}

function Format-NoriSize([double]$Bytes) {
    if ($Bytes -ge 1TB) { return '{0:N1} TB' -f ($Bytes / 1TB) }
    if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N1} MB' -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return '{0:N1} KB' -f ($Bytes / 1KB) }
    return '{0:N0} B' -f $Bytes
}

function Format-NoriRate($Bytes) {
    if ($null -eq $Bytes) { return 'Pending' }
    return "$(Format-NoriSize $Bytes)/s"
}

function Format-NoriPercent($Value) {
    if ($null -eq $Value) { return 'Unavailable' }
    return '{0:N0}%' -f $Value
}

function Format-NoriGpuPercent($Value) {
    if ($null -eq $Value) { return 'Unavailable' }
    if ($Value -gt 0 -and $Value -lt 0.05) { return '<0.1%' }
    return '{0:N1}%' -f $Value
}

function Start-NoriTerminal([string]$Name, [string]$Path) {
    $entry = Join-Path $PSScriptRoot 'Enter-Nori.ps1'
    $parameters = '-NoLogo -NoProfile -NoExit -ExecutionPolicy RemoteSigned -File "{0}" -Workspace "{1}" -Profile {2}' -f $entry, $Workspace, $Name
    if ($Path) { $parameters += ' -Project "{0}"' -f $Path }
    Start-Process -FilePath powershell.exe -ArgumentList $parameters
}

$window = New-Object Windows.Forms.Form
$window.SuspendLayout()
$window.Text = 'Nori'
$assetsDirectory = Join-Path (Split-Path -Parent $PSScriptRoot) 'Assets'
$brandPath = Join-Path $assetsDirectory 'NoriIcon.png'
$noriIcon = [Nori.Windows.WindowAppearance]::LoadIcon((Join-Path $assetsDirectory 'Nori.ico'), $brandPath)
$window.Icon = $noriIcon
$window.ShowIcon = $true
$window.ShowInTaskbar = $true
$window.ClientSize = [Drawing.Size]::new(1230, 800)
$window.MinimumSize = [Drawing.Size]::new(960, 680)
$window.StartPosition = 'CenterScreen'
$window.BackColor = $background
$window.Font = [Drawing.Font]::new('Segoe UI', 10)
$window.Add_HandleCreated({ [Nori.Windows.WindowAppearance]::DarkCaption($window.Handle) })

$shell = New-Object Windows.Forms.TableLayoutPanel
$shell.Dock = 'Fill'
$shell.ColumnCount = 2
[void]$shell.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute', 188))
[void]$shell.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent', 100))
$window.Controls.Add($shell)

$nav = New-NoriFlow
$nav.FlowDirection = 'TopDown'
$nav.BackColor = $sidebar
$nav.Padding = [Windows.Forms.Padding]::new(16, 22, 10, 8)
$nav.Margin = [Windows.Forms.Padding]::new(0)
$shell.Controls.Add($nav, 0, 0)
$brand = New-NoriFlow
$brand.Dock = 'None'
$brand.Size = [Drawing.Size]::new(150, 68)
$brandImage = New-Object Windows.Forms.PictureBox
$brandImage.Size = [Drawing.Size]::new(40, 40)
$brandImage.SizeMode = 'Zoom'
$brandImage.Image = [Drawing.Image]::FromFile($brandPath)
$brand.Controls.Add($brandImage)
$wordmark = New-NoriLabel 'Nori' 23
$brand.Controls.Add($wordmark)
$nav.Controls.Add($brand)

$main = New-Object Windows.Forms.TableLayoutPanel
$main.Dock = 'Fill'
$main.Margin = [Windows.Forms.Padding]::new(0)
$main.Padding = [Windows.Forms.Padding]::new(24, 20, 24, 14)
$main.RowCount = 3
[void]$main.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute', 84))
[void]$main.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent', 100))
[void]$main.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute', 44))
$shell.Controls.Add($main, 1, 0)
$pageHeader = New-NoriFlow
$pageHeader.FlowDirection = 'TopDown'
$heading = New-NoriLabel 'System overview' 25
$heading.Font = [Drawing.Font]::new('Segoe UI Semibold', 25)
$heading.Margin = [Windows.Forms.Padding]::new(3, 0, 3, 0)
$pageHeader.Controls.Add($heading)
$pageDescription = New-NoriLabel '' 10 $muted
$pageDescription.Margin = [Windows.Forms.Padding]::new(3, 3, 3, 0)
$pageHeader.Controls.Add($pageDescription)
$main.Controls.Add($pageHeader, 0, 0)
$content = New-Object Windows.Forms.Panel
$content.Dock = 'Fill'
$main.Controls.Add($content, 0, 1)
$footer = New-NoriFlow
$footer.Margin = [Windows.Forms.Padding]::new(3, 0, 3, 0)
$live = New-NoriLabel 'Taking the first reading' 10 $muted
$live.Margin = [Windows.Forms.Padding]::new(3, 11, 12, 0)
$pause = New-NoriButton 'Pause'
$pause.AutoSize = $false
$pause.Size = [Drawing.Size]::new(84, 30)
$pause.Margin = [Windows.Forms.Padding]::new(3, 5, 3, 5)
$pause.Padding = [Windows.Forms.Padding]::new(6, 0, 6, 0)
$footer.Controls.Add($live)
$footer.Controls.Add($pause)
$main.Controls.Add($footer, 0, 2)

$pages = [ordered]@{}
$navButtons = @{}
$screenNames = @{
    Overview = 'System overview'
    Processors = 'Processor'
    Graphics = 'Graphics'
    Workloads = 'Applications and processes'
    Network = 'Network activity'
    Power = 'Power and storage'
    Docker = 'Docker containers'
    Caches = 'Developer caches'
    Accounts = 'Developer profiles'
    Alerts = 'Sustained-load alerts'
}
$descriptions = @{
    Overview = 'Live activity, battery, and available memory'
    Processors = 'Package temperature, load history, and logical processors'
    Graphics = 'GPU activity, memory, and active engines'
    Workloads = 'Search running applications and inspect their CPU and memory use'
    Network = 'Download and upload activity across active adapters'
    Power = 'Battery, sleep prevention, and capacity on local drives'
    Docker = 'Resource use for containers on the local Docker engine'
    Caches = 'Measure and clear rebuildable developer caches'
    Accounts = 'GitHub and Vercel sessions for this workspace'
    Alerts = 'CPU, temperature, and Windows low-memory events'
}

function New-NoriScreen([string]$Name, [int[]]$Heights) {
    $screen = New-Object Windows.Forms.TableLayoutPanel
    $screen.Dock = 'Fill'
    $screen.ColumnCount = 1
    $screen.RowCount = $Heights.Count
    for ($index = 0; $index -lt $Heights.Count; $index++) {
        $height = $Heights[$index]
        $style = if ($height -lt 0) { [Windows.Forms.RowStyle]::new('Percent', -$height) }
            else { [Windows.Forms.RowStyle]::new('Absolute', $height) }
        [void]$screen.RowStyles.Add($style)
    }
    $screen.Visible = $false
    $content.Controls.Add($screen)
    $pages.Add($Name, $screen)
    return $screen
}

function Show-NoriScreen([string]$Name) {
    foreach ($key in $pages.Keys) {
        $pages[$key].Visible = $key -eq $Name
        $navButtons[$key].BackColor = if ($key -eq $Name) { $panelColor } else { $sidebar }
        $navButtons[$key].ForeColor = if ($key -eq $Name) { $mint } else { $muted }
    }
    $heading.Text = $screenNames[$Name]
    $pageDescription.Text = $descriptions[$Name]
    $pages[$Name].BringToFront()
    $script:screen = $Name
    if ($Name -eq 'Docker') { Start-NoriDocker }
    if ($Name -eq 'Accounts') { Update-NoriProjects }
    Update-NoriDetails
}

function New-NoriMetric($Parent, [int]$Column, [string]$Key, [string]$Label, [Drawing.Color]$Color, [string]$Destination) {
    $card = New-Object Nori.Windows.SurfacePanel
    $card.Dock = 'Fill'
    $card.BackColor = $panelColor
    $card.Margin = [Windows.Forms.Padding]::new(3, 3, 7, 8)
    $card.Padding = [Windows.Forms.Padding]::new(12, 9, 6, 3)
    $stack = New-NoriFlow
    $stack.FlowDirection = 'TopDown'
    $stack.BackColor = [Drawing.Color]::Transparent
    $title = New-NoriLabel $Label 10 $muted
    $value = New-NoriLabel 'Pending' 20 $Color
    $value.Font = [Drawing.Font]::new('Segoe UI Semibold', 20)
    $detail = New-NoriLabel '' 9 $muted
    if ($Destination) {
        foreach ($control in @($card, $stack, $title, $value, $detail)) {
            $control.Tag = $Destination
            $control.Cursor = [Windows.Forms.Cursors]::Hand
            $control.Add_Click({ param($sender, $eventArgs) Show-NoriScreen $sender.Tag })
        }
    }
    $stack.Controls.Add($title)
    $stack.Controls.Add($value)
    $stack.Controls.Add($detail)
    $card.Controls.Add($stack)
    $metrics[$Key] = @{ Value = $value; Detail = $detail }
    $Parent.Controls.Add($card, $Column, 0)
}

$overview = New-NoriScreen Overview @(115, 38, -100, 37)
$metricRow = New-Object Windows.Forms.TableLayoutPanel
$metricRow.Dock = 'Fill'
$metricRow.ColumnCount = 5
for ($index = 0; $index -lt 5; $index++) {
    [void]$metricRow.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent', 20))
}
$metrics = @{}
New-NoriMetric $metricRow 0 CPU 'CPU' $mint Processors
New-NoriMetric $metricRow 1 Temp 'CPU temperature' $amber Processors
New-NoriMetric $metricRow 2 GPU 'GPU' $violet Graphics
New-NoriMetric $metricRow 3 Memory 'Memory' $blue Workloads
New-NoriMetric $metricRow 4 Battery 'Battery' $mint Power
$overview.Controls.Add($metricRow, 0, 0)
$overview.Controls.Add((New-NoriLabel 'Activity' 15), 0, 1)
$activity = New-NoriChart @('CPU', 'GPU', 'Memory') @($mint, $violet, $blue) '%' 100
$overview.Controls.Add($activity, 0, 2)
$summary = New-NoriLabel '' 10 $muted
$summary.Margin = [Windows.Forms.Padding]::new(3, 8, 0, 0)
$overview.Controls.Add($summary, 0, 3)

$compute = New-NoriScreen Processors @(28, 108, 34, -41, 38, -59)
$processorName = New-NoriLabel 'Reading processor information' 11 $muted
$compute.Controls.Add($processorName, 0, 0)
$cpuMetrics = New-Object Windows.Forms.TableLayoutPanel
$cpuMetrics.Dock = 'Fill'
$cpuMetrics.ColumnCount = 3
for ($index = 0; $index -lt 3; $index++) {
    [void]$cpuMetrics.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent', 33.33))
}
New-NoriMetric $cpuMetrics 0 CpuDetail 'Total load' $mint
New-NoriMetric $cpuMetrics 1 TempDetail 'CPU temperature' $amber
New-NoriMetric $cpuMetrics 2 BusiestCore 'Busiest logical processor' $blue
$compute.Controls.Add($cpuMetrics, 0, 1)
$cpuHistoryHeader = New-NoriFlow
$cpuHistoryHeader.Controls.Add((New-NoriLabel 'Processor history' 13))
$historyButtons = foreach ($range in @(2, 5, 15)) {
    $historyButton = New-NoriButton ("${range}m")
    $historyButton.AutoSize = $false
    $historyButton.Size = [Drawing.Size]::new(44, 26)
    $historyButton.AccessibleName = "Show $range minutes of activity"
    $historyButton.Tag = $range * 30
    $historyButton.ForeColor = if ($range -eq 2) { $mint } else { $muted }
    $cpuHistoryHeader.Controls.Add($historyButton)
    $historyButton
}
$startSensor = New-NoriButton 'Start temperature sensor'
$startSensor.Visible = Test-Path -LiteralPath $sensorExe -PathType Leaf
$cpuHistoryHeader.Controls.Add($startSensor)
$compute.Controls.Add($cpuHistoryHeader, 0, 2)
$cpuPlots = New-Object Windows.Forms.TableLayoutPanel
$cpuPlots.Dock = 'Fill'
$cpuPlots.ColumnCount = 2
1..2 | ForEach-Object { [void]$cpuPlots.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent', 50)) }
$cpuHistory = New-NoriChart @('Total CPU load') @($mint) '%' 100
$tempHistory = New-NoriChart @('CPU temperature') @($amber) ([string][char]176) 120 20
$cpuPlots.Controls.Add($cpuHistory, 0, 0)
$cpuPlots.Controls.Add($tempHistory, 1, 0)
$compute.Controls.Add($cpuPlots, 0, 3)
$coreHeading = New-NoriLabel 'Logical processors' 13
$coreHeading.Margin = [Windows.Forms.Padding]::new(3, 11, 0, 0)
$compute.Controls.Add($coreHeading, 0, 4)
$coreGrid = New-Object Nori.Windows.CoreGrid
$coreGrid.Dock = 'Fill'
$compute.Controls.Add($coreGrid, 0, 5)

$graphics = New-NoriScreen Graphics @(33, -45, 36, -55)
$gpuLabel = New-NoriLabel 'GPU engine utilization' 13
$graphics.Controls.Add($gpuLabel, 0, 0)
$gpuHistory = New-NoriChart @('Integrated GPU', 'Discrete GPU', 'Other GPU') @($mint, $violet, $blue) '%'
$graphics.Controls.Add($gpuHistory, 0, 1)
$graphics.Controls.Add((New-NoriLabel 'Adapters, memory, and active processes' 12), 0, 2)
$gpuList = New-NoriTable @('Adapter / engine', 'Activity', 'Memory in use') @(470, 130, 165)
$graphics.Controls.Add($gpuList, 0, 3)

$workloads = New-NoriScreen Workloads @(58, 42, -100)
$memoryDetail = New-NoriLabel '' 11 $muted
$workloads.Controls.Add($memoryDetail, 0, 0)
$workloadTools = New-NoriFlow
$workloadTools.Controls.Add((New-NoriLabel 'Find' 11 $muted))
$filter = New-Object Windows.Forms.TextBox
$filter.BackColor = $panelColor
$filter.ForeColor = $ink
$filter.Width = 215
$filter.Name = 'Search workloads'
$workloadTools.Controls.Add($filter)
$workloadOrder = New-Object Windows.Forms.ComboBox
$workloadOrder.DropDownStyle = 'DropDownList'
$workloadOrder.BackColor = $panelColor
$workloadOrder.ForeColor = $ink
$workloadOrder.FlatStyle = 'Flat'
$workloadOrder.Width = 135
[void]$workloadOrder.Items.AddRange(@('Memory', 'CPU', 'Name'))
$workloadOrder.SelectedIndex = 0
$workloadTools.Controls.Add($workloadOrder)
$group = New-Object Windows.Forms.CheckBox
$group.Text = 'Group by name'
$group.AutoSize = $true
$group.Checked = $true
$group.ForeColor = $ink
$workloadTools.Controls.Add($group)
$workloads.Controls.Add($workloadTools, 0, 1)
$workloadList = New-NoriTable @('Name', 'PID / count', 'CPU (one core)', 'Working set') @(250, 110, 126, 125)
$workloads.Controls.Add($workloadList, 0, 2)

$network = New-NoriScreen Network @(31, -63, 33, -37)
$networkState = New-NoriLabel '' 12
$network.Controls.Add($networkState, 0, 0)
$networkChart = New-NoriChart @('Download (KB/s)', 'Upload (KB/s)') @($mint, $blue) ''
$network.Controls.Add($networkChart, 0, 1)
$network.Controls.Add((New-NoriLabel 'Active adapters' 11 $muted), 0, 2)
$adaptersList = New-NoriTable @('Interface', 'Connection', 'Download', 'Upload') @(220, 170, 130, 130)
$network.Controls.Add($adaptersList, 0, 3)

$power = New-NoriScreen Power @(106, 132, 41, -100)
$batteryCard = New-Object Nori.Windows.SurfacePanel
$batteryCard.Dock = 'Fill'
$batteryCard.BackColor = $panelColor
$batteryCard.Padding = [Windows.Forms.Padding]::new(15, 10, 15, 8)
$batteryCard.Margin = [Windows.Forms.Padding]::new(3, 0, 3, 10)
$batteryStack = New-NoriFlow
$batteryStack.FlowDirection = 'TopDown'
$batteryStack.BackColor = [Drawing.Color]::Transparent
$batteryStack.Controls.Add((New-NoriLabel 'Battery' 10 $muted))
$batteryLabel = New-NoriLabel '' 14
$batteryLabel.Margin = [Windows.Forms.Padding]::new(3, 3, 0, 1)
$batteryStack.Controls.Add($batteryLabel)
$batteryRate = New-NoriLabel '' 10 $muted
$batteryStack.Controls.Add($batteryRate)
$batteryCard.Controls.Add($batteryStack)
$power.Controls.Add($batteryCard, 0, 0)

$awakeCard = New-Object Nori.Windows.SurfacePanel
$awakeCard.Dock = 'Fill'
$awakeCard.BackColor = $panelColor
$awakeCard.Padding = [Windows.Forms.Padding]::new(15, 9, 15, 8)
$awakeCard.Margin = [Windows.Forms.Padding]::new(3, 0, 3, 10)
$awakeLayout = New-Object Windows.Forms.TableLayoutPanel
$awakeLayout.Dock = 'Fill'
$awakeLayout.BackColor = [Drawing.Color]::Transparent
$awakeLayout.ColumnCount = 1
$awakeLayout.RowCount = 3
[void]$awakeLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute', 27))
[void]$awakeLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute', 43))
[void]$awakeLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent', 100))
$awakeTitle = New-NoriLabel 'Keep awake' 13
$awakeTitle.Margin = [Windows.Forms.Padding]::new(3, 0, 0, 0)
$awakeLayout.Controls.Add($awakeTitle, 0, 0)
$awakeControls = New-NoriFlow
$awakeControls.BackColor = [Drawing.Color]::Transparent
$awakeControls.Margin = [Windows.Forms.Padding]::new(0)
$awakeChoices = foreach ($option in @(
    @{ Label = '30 min'; Minutes = 30; Width = 72 }
    @{ Label = '1 hour'; Minutes = 60; Width = 72 }
    @{ Label = '2 hours'; Minutes = 120; Width = 76 }
    @{ Label = 'Until off'; Minutes = 0; Width = 84 }
)) {
    $choice = New-NoriButton $option.Label
    $choice.AutoSize = $false
    $choice.Size = [Drawing.Size]::new($option.Width, 34)
    $choice.Margin = [Windows.Forms.Padding]::new(3, 4, 3, 4)
    $choice.Tag = $option.Minutes
    $awakeControls.Controls.Add($choice)
    $choice
}
$awake = New-NoriButton 'Start'
$awake.AccessibleName = 'Start Keep Awake'
$awake.AutoSize = $false
$awake.Size = [Drawing.Size]::new(103, 34)
$awake.Margin = [Windows.Forms.Padding]::new(12, 4, 3, 4)
$awake.BackColor = $mint
$awake.ForeColor = $background
$awakeControls.Controls.Add($awake)
$awakeStatus = New-NoriLabel '' 10 $muted
$awakeStatus.Margin = [Windows.Forms.Padding]::new(3, 2, 0, 0)
$awakeLayout.Controls.Add($awakeControls, 0, 1)
$awakeLayout.Controls.Add($awakeStatus, 0, 2)
$awakeCard.Controls.Add($awakeLayout)
$power.Controls.Add($awakeCard, 0, 1)
$drivesTitle = New-NoriLabel 'Local drives' 13
$drivesTitle.Margin = [Windows.Forms.Padding]::new(3, 9, 0, 0)
$power.Controls.Add($drivesTitle, 0, 2)
$drivesList = New-NoriTable @('Volume', 'Used', 'Available', 'Capacity') @(155, 135, 135, 135)
$power.Controls.Add($drivesList, 0, 3)

$docker = New-NoriScreen Docker @(44, 45, -100)
$dockerTools = New-NoriFlow
$refreshDocker = New-NoriButton 'Refresh containers'
$dockerTools.Controls.Add($refreshDocker)
$docker.Controls.Add($dockerTools, 0, 0)
$dockerState = New-NoriLabel 'Waiting to check the local Docker engine' 11 $muted
$dockerState.MaximumSize = [Drawing.Size]::new(610, 44)
$docker.Controls.Add($dockerState, 0, 1)
$dockerList = New-NoriTable @('Container', 'CPU', 'Memory', 'Net I/O', 'Disk I/O', 'PIDs') @(150, 65, 150, 122, 122, 60)
$docker.Controls.Add($dockerList, 0, 2)

$cache = New-NoriScreen Caches @(43, 44, -100)
$cacheTools = New-NoriFlow
$scan = New-NoriButton 'Scan known locations'
$openCache = New-NoriButton 'Open location'
$openCache.Enabled = $false
$cleanCache = New-NoriButton 'Recycle selected cache'
$cleanCache.Enabled = $false
$cacheTools.Controls.Add($scan)
$cacheTools.Controls.Add($openCache)
$cacheTools.Controls.Add($cleanCache)
$cache.Controls.Add($cacheTools, 0, 0)
$cacheState = New-NoriLabel 'Scan when you want to measure developer caches and tool data.' 11 $muted
$cacheState.MaximumSize = [Drawing.Size]::new(730, 46)
$cache.Controls.Add($cacheState, 0, 1)
$cacheList = New-NoriTable @('Location', 'Kind', 'Size', 'Status') @(228, 116, 110, 170)
$cache.Controls.Add($cacheList, 0, 2)

$accounts = New-NoriScreen Accounts @(42, 52, 52, 37, 54, -100)
$accounts.Controls.Add((New-NoriLabel 'Open a terminal with its GitHub and Vercel sessions.' 11 $muted), 0, 0)
$accountRow = 1
foreach ($name in $profiles.Keys) {
    $account = $profiles[$name]
    $row = New-NoriFlow
    $terminalButton = New-NoriButton $account.label
    $terminalButton.Tag = $name
    $terminalButton.Add_Click({ param($sender, $eventArgs) Start-NoriTerminal $sender.Tag })
    $row.Controls.Add($terminalButton)
    $login = if ($account.githubLogin) { $account.githubLogin } else { 'GitHub login pending' }
    $accountInfo = New-NoriLabel $login 11 $muted
    $accountInfo.Margin = [Windows.Forms.Padding]::new(10, 6, 0, 0)
    $row.Controls.Add($accountInfo)
    $accounts.Controls.Add($row, 0, $accountRow)
    $accountRow++
}
$accounts.Controls.Add((New-NoriLabel 'Workspace checkouts' 13), 0, 3)
$projectRow = New-NoriFlow
$projects = New-Object Windows.Forms.ComboBox
$projects.DropDownStyle = 'DropDownList'
$projects.BackColor = $panelColor
$projects.ForeColor = $ink
$projects.FlatStyle = 'Flat'
$projects.Width = 225
$projects.Margin = [Windows.Forms.Padding]::new(3, 7, 7, 0)
$projectRow.Controls.Add($projects)
$terminal = New-NoriButton 'Open terminal'
$projectRow.Controls.Add($terminal)
$folderButton = New-NoriButton 'Open folder'
$projectRow.Controls.Add($folderButton)
$accounts.Controls.Add($projectRow, 0, 4)

$alerts = New-NoriScreen Alerts @(36, 46, -100)
$alertDescription = New-NoriLabel 'CPU load at 85%, CPU temperature at 90 C, or a low-memory signal for one minute.' 11 $muted
$alerts.Controls.Add($alertDescription, 0, 0)
$alertTools = New-NoriFlow
$notification = New-Object Windows.Forms.CheckBox
$notification.Text = 'Show tray notifications'
$notification.AutoSize = $true
$notification.ForeColor = $ink
$notification.Margin = [Windows.Forms.Padding]::new(3, 9, 10, 0)
$alertTools.Controls.Add($notification)
$clear = New-NoriButton 'Clear history'
$alertTools.Controls.Add($clear)
$alerts.Controls.Add($alertTools, 0, 1)
$alertList = New-NoriTable @('Time', 'Alert') @(157, 435)
$alerts.Controls.Add($alertList, 0, 2)

foreach ($entry in ([ordered]@{
    Overview = 'Overview'; Processors = 'Processor'; Graphics = 'Graphics'; Workloads = 'Workloads'
    Network = 'Network'; Power = 'Power & storage'; Docker = 'Docker'
    Caches = 'Caches'; Accounts = 'Accounts'; Alerts = 'Alerts'
}).GetEnumerator()) {
    $navButton = New-NoriButton $entry.Value
    $navButton.AutoSize = $false
    $navButton.Size = [Drawing.Size]::new(151, 39)
    $navButton.TextAlign = 'MiddleLeft'
    $navButton.Tag = $entry.Key
    $navButton.Margin = [Windows.Forms.Padding]::new(0, 2, 0, 2)
    $navButton.Add_Click({ param($sender, $eventArgs) Show-NoriScreen $sender.Tag })
    $navButtons.Add($entry.Key, $navButton)
    $nav.Controls.Add($navButton)
}

. (Join-Path $PSScriptRoot 'DashboardActions.ps1')
$window.AutoScaleDimensions = [Drawing.SizeF]::new(96, 96)
$window.AutoScaleMode = 'Dpi'
$window.ResumeLayout($true)
Initialize-NoriDashboard
