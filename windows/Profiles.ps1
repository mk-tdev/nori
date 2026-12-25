function Read-NoriProfiles {
    param([Parameter(Mandatory)][string]$Workspace)

    $settings = Join-Path $Workspace '.nori\profiles.json'
    $profiles = [ordered]@{
        personal = @{
            label = 'Personal'
            project = ''
            githubLogin = ''
            gitName = ''
            gitEmail = ''
            repositories = @()
        }
    }

    if (Test-Path -LiteralPath $settings) {
        $custom = Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json
        foreach ($property in $custom.PSObject.Properties) {
            $name = $property.Name
            if ($name -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$') {
                throw 'Profile IDs must use up to 40 letters, digits, underscores or hyphens.'
            }
            $entry = $property.Value
            if (!$profiles.Contains($name)) {
                $profiles[$name] = @{ label = $name; project = ''; githubLogin = ''; gitName = ''; gitEmail = ''; repositories = @() }
            }
            foreach ($key in @('label', 'project', 'githubLogin', 'gitName', 'gitEmail')) {
                if ($entry.PSObject.Properties.Name -contains $key) {
                    $profiles[$name][$key] = [string]$entry.$key
                }
            }
            if ($entry.PSObject.Properties.Name -contains 'repositories') {
                $profiles[$name].repositories = [string[]]@($entry.repositories | Where-Object { $_ })
            }
        }
    }

    $duplicateLogins = $profiles.Values | Where-Object { $_.githubLogin } |
        Group-Object -Property { $_.githubLogin } | Where-Object Count -gt 1
    if ($duplicateLogins) {
        throw 'Configure a different GitHub login for each profile.'
    }

    return $profiles
}

function Get-NoriProjectProfile {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Profiles)

    $git = Get-Command git.exe -ErrorAction SilentlyContinue
    $root = $null
    $remote = $null
    if ($git -and (Test-Path -LiteralPath $Path -PathType Container)) {
        $root = & $git.Source -C $Path rev-parse --show-toplevel 2>$null
        if ($LASTEXITCODE -eq 0) {
            $remote = & $git.Source -C $Path remote get-url origin 2>$null
        }
    }

    $projectName = Split-Path -Leaf $Path
    if ($root) { $projectName = Split-Path -Leaf $root }
    $remoteName = ''
    if ($remote) { $remoteName = (($remote -split '[/ :]')[-1] -replace '\.git$', '') }

    foreach ($name in $Profiles.Keys) {
        $profile = $Profiles[$name]
        $known = @($profile.repositories)
        if ($profile.project) { $known += Split-Path -Leaf $profile.project }
        if (($projectName -and $projectName -in $known) -or ($remoteName -and $remoteName -in $known)) {
            return $name
        }
    }
    return 'personal'
}
