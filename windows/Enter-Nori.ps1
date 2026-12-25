[CmdletBinding()]
param(
    [Alias('Profile')][string]$ProfileName,
    [string]$Project,
    [string]$Workspace
)

$ErrorActionPreference = 'Stop'
if (!$Workspace) { $Workspace = Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
. (Join-Path $PSScriptRoot 'Profiles.ps1')
$noriProfiles = Read-NoriProfiles -Workspace $Workspace
if ($ProfileName -and !$noriProfiles.Contains($ProfileName)) { throw 'The selected developer profile does not exist.' }

if ($Project) {
    $Project = (Resolve-Path -LiteralPath $Project).Path
    $projectProfile = Get-NoriProjectProfile -Path $Project -Profiles $noriProfiles
    if ($ProfileName -and $ProfileName -ne $projectProfile) {
        throw "This project uses the $projectProfile profile."
    }
    $ProfileName = $projectProfile
}
if (!$ProfileName) { $ProfileName = 'personal' }
$noriProfile = $noriProfiles[$ProfileName]

if (!$Project) {
    $Project = if ($noriProfile.project) { Join-Path $Workspace $noriProfile.project } else { $Workspace }
    if (!(Test-Path -LiteralPath $Project -PathType Container)) {
        $Project = $Workspace
    } elseif ($Project -ne $Workspace -and (Get-NoriProjectProfile -Path $Project -Profiles $noriProfiles) -ne $ProfileName) {
        throw "The configured project is assigned to a different profile: $Project"
    }
}

$noriGit = (Get-Command git.exe).Source
$noriGh = (Get-Command gh.exe -ErrorAction SilentlyContinue).Source
$noriTools = Join-Path $Workspace '.nori\tools\node_modules'
$noriNode = Join-Path $noriTools 'node\bin'
$noriNodeExe = Join-Path $noriNode 'node.exe'
if (Test-Path -LiteralPath $noriNodeExe) {
    $env:Path = "$noriNode;$env:Path"
    $npmCommand = Get-Command npm.cmd -ErrorAction SilentlyContinue
    if ($npmCommand) {
        $noriNpmCli = Join-Path (Split-Path -Parent $npmCommand.Source) 'node_modules\npm\bin\npm-cli.js'
        if (Test-Path -LiteralPath $noriNpmCli) {
            function npm { & $noriNodeExe $noriNpmCli @args }
        }
    }
}
$noriVercel = Join-Path $noriTools '.bin\vercel.cmd'
if (!(Test-Path -LiteralPath $noriVercel)) {
    $noriVercel = (Get-Command vercel.cmd -ErrorAction SilentlyContinue).Source
}

$noriSession = Join-Path $env:LOCALAPPDATA "Nori\windows\$ProfileName"
$env:GH_CONFIG_DIR = Join-Path $noriSession 'github'
$env:GH_HOST = 'github.com'
$noriVercelConfig = Join-Path $noriSession 'vercel'
New-Item -Force -ItemType Directory -Path $env:GH_CONFIG_DIR, $noriVercelConfig | Out-Null
Remove-Item Env:GH_TOKEN, Env:GITHUB_TOKEN, Env:VERCEL_TOKEN, Env:VERCEL_ORG_ID, Env:VERCEL_PROJECT_ID -ErrorAction SilentlyContinue

function Assert-NoriProject {
    $currentPath = (Get-Location).Path
    if ($currentPath -eq $Workspace) { return }
    $currentProfile = Get-NoriProjectProfile -Path $currentPath -Profiles $noriProfiles
    if ($currentProfile -ne $ProfileName) {
        throw "Open the $currentProfile terminal in Nori to work in this project."
    }
}

function gh {
    Assert-NoriProject
    if (!$noriGh) { throw 'GitHub CLI is required.' }
    if (!$noriProfile.githubLogin) { throw 'Set githubLogin for this profile in .nori\profiles.json.' }
    if ($args[0] -ne 'auth') {
        & $noriGh auth switch --hostname github.com --user $noriProfile.githubLogin 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "Sign in as $($noriProfile.githubLogin) with gh auth login first."
        }
    }
    & $noriGh @args
}

function vercel {
    Assert-NoriProject
    if (!$noriVercel) { throw 'Vercel CLI is required.' }
    foreach ($argument in $args) {
        if ($argument -match '^(--global-config|--token|--cwd)(=|$)' -or $argument -match '^-[At]') {
            throw 'Run Vercel from its project directory with the session selected by Nori.'
        }
    }
    & $noriVercel --global-config $noriVercelConfig @args
}

function git {
    Assert-NoriProject
    $credentialOptions = @('-c', 'credential.https://github.com.helper=')
    if ($noriGh -and $noriProfile.githubLogin) {
        $credentialOptions += @(
            '-c', "credential.https://github.com.username=$($noriProfile.githubLogin)",
            '-c', 'credential.https://github.com.helper=!gh auth git-credential'
        )
    }
    & $noriGit @credentialOptions @args
}

Set-Location -LiteralPath $Project
if ($Project -ne $Workspace) {
    $noriRoot = & $noriGit -C $Project rev-parse --show-toplevel 2>$null
    if ($LASTEXITCODE -eq 0 -and $noriRoot) {
        $gitSettings = @{
            'user.name' = $noriProfile.gitName
            'user.email' = $noriProfile.gitEmail
            'credential.https://github.com.username' = $noriProfile.githubLogin
            'credential.https://github.com.useHttpPath' = 'true'
        }
        foreach ($key in $gitSettings.Keys) {
            if (!$gitSettings[$key]) { continue }
            & $noriGit -C $noriRoot config --local $key $gitSettings[$key]
            if ($LASTEXITCODE -ne 0) { throw "Could not set $key for $noriRoot." }
        }
    }
}

$Host.UI.RawUI.WindowTitle = "Nori | $($noriProfile.label)"
Write-Host "Nori | $($noriProfile.label)" -ForegroundColor Cyan
if ($noriProfile.githubLogin) {
    Write-Host "GitHub profile: $($noriProfile.githubLogin)"
} else {
    Write-Host 'GitHub: enter the project login in .nori\profiles.json to connect.'
}
Write-Host 'Vercel: run vercel login in this terminal to connect this profile.'
