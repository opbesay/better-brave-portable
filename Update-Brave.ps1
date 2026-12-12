<#
 Brave Portable Updater (v3)
 - Paste into ANY folder. Press 0 = Stable, 1 = Beta, 2 = Nightly (no Enter needed)
 - Portapps mode  : if brave-portable.exe is in the folder, installs into .\app
 - Standalone mode: otherwise installs into .\Brave, profile in .\Data (use Start-Brave.bat)
 - Checks that every Brave file is present; downloads and restores only what is missing
 - Updates when a newer version exists; does nothing when everything is current and complete
#>
param(
    [string]$Edition,        # optional: stable | beta | nightly (skips the menu)
    [string]$Version,        # optional: exact version, e.g. 1.98.60
    [string]$PortableRoot
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Read-Key([string]$Prompt, [string]$Valid) {
    Write-Host $Prompt -NoNewline
    while ($true) {
        try {
            $k = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
            $c = ([string]$k.Character).ToLower()
        } catch {
            $c = (Read-Host).Trim().ToLower()
            if ($c.Length -gt 1) { $c = $c.Substring(0, 1) }
        }
        if ($c -and $Valid.Contains($c)) { Write-Host $c; return $c }
    }
}

function Stop-Here([string]$msg, [string]$color = 'Red') {
    Write-Host $msg -ForegroundColor $color
    Write-Host "Press any key to close..." -NoNewline
    try { $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } catch { Start-Sleep -Seconds 5 }
    exit
}

try {
    # ---- where are we -------------------------------------------------------
    if (-not $PortableRoot) {
        if ($PSScriptRoot) { $PortableRoot = $PSScriptRoot }
        else { $PortableRoot = Split-Path -Parent $MyInvocation.MyCommand.Path }
    }
    $PortableRoot = (Resolve-Path $PortableRoot).Path.TrimEnd('\')
    $portapps = Join-Path $PortableRoot 'brave-portable.exe'

    if (Test-Path $portapps) { $mode = 'Portapps';   $appDir = Join-Path $PortableRoot 'app' }
    else                     { $mode = 'Standalone'; $appDir = Join-Path $PortableRoot 'Brave' }
    if (-not (Test-Path $appDir)) { New-Item -ItemType Directory -Path $appDir | Out-Null }
    $manifestPath = Join-Path $appDir '.brave-manifest.txt'

    Write-Host "=== Brave Portable Updater ===" -ForegroundColor Cyan
    Write-Host "Folder : $PortableRoot"
    Write-Host "Mode   : $mode"
    Write-Host ""

    # ---- edition (single key) ----------------------------------------------
    $map = @{ '0' = 'stable'; '1' = 'beta'; '2' = 'nightly' }
    if ($Edition) {
        $Edition = $Edition.ToLower()
        if ($map.Values -notcontains $Edition) { Stop-Here "Edition must be stable, beta or nightly." }
    } else {
        Write-Host "  [0] Stable"
        Write-Host "  [1] Beta"
        Write-Host "  [2] Nightly"
        $Edition = $map[(Read-Key "Press 0, 1 or 2: " '012')]
        Write-Host ""
    }
    Write-Host "Edition: $Edition" -ForegroundColor Cyan

    # ---- helpers ------------------------------------------------------------
    # Brave's folder is <chromiumMajor>.<braveVersion>, e.g. 131.1.73.101 = Brave 1.73.101
    function Get-InstalledVersion {
        $dir = Get-ChildItem $appDir -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^\d+(\.\d+){3}$' } |
            Sort-Object { [version]$_.Name } -Descending |
            Select-Object -First 1
        if ($dir) { return (($dir.Name -split '\.') | Select-Object -Skip 1) -join '.' }
        return $null
    }

    function ConvertTo-Release($r) {
        $asset = $r.assets | Where-Object { $_.name -eq "brave-$($r.tag_name)-win32-x64.zip" }
        if ($asset) {
            return [pscustomobject]@{
                Version = $r.tag_name.TrimStart('v')
                Url     = $asset.browser_download_url
                Name    = $asset.name
                Date    = ([datetime]$r.published_at).ToString('yyyy-MM-dd')
            }
        }
        return $null
    }

    function Find-Release([string]$Edition, [string]$Want) {
        $prefix  = @{ stable = 'Release v'; beta = 'Beta v'; nightly = 'Nightly v' }[$Edition]
        $headers = @{ 'User-Agent' = 'BravePortableUpdater' }
        $api     = 'https://api.github.com/repos/brave/brave-browser/releases'
        $ProgressPreference = 'SilentlyContinue'

        if ($Want) {          # exact version: one small request
            try {
                $r = Invoke-RestMethod -Uri "$api/tags/v$Want" -Headers $headers
                if ($r.name -like "$prefix*") { $x = ConvertTo-Release $r; if ($x) { return $x } }
            } catch { }
        } elseif ($Edition -eq 'stable') {   # latest stable: one small request
            try {
                $r = Invoke-RestMethod -Uri "$api/latest" -Headers $headers
                if ($r.name -like "$prefix*") { $x = ConvertTo-Release $r; if ($x) { return $x } }
            } catch { }
        }
        for ($page = 1; $page -le 10; $page++) {   # fallback / beta / nightly
            $releases = Invoke-RestMethod -Uri "$api`?per_page=100&page=$page" -Headers $headers
            if (-not $releases) { break }
            foreach ($r in $releases) {
                if ($r.name -notlike "$prefix*") { continue }
                if ($Want -and $r.tag_name -ne "v$Want") { continue }
                $x = ConvertTo-Release $r
                if ($x) { return $x }
            }
        }
        return $null
    }

    # Fast version list: pages fetched IN PARALLEL, result cached for 30 minutes
    $script:CacheAge = -1
    function Get-RecentReleases([string]$Edition, [int]$Count, [bool]$Force) {
        $cache = Join-Path $PortableRoot ".brave-versions-$Edition.json"
        $script:CacheAge = -1

        if (-not $Force -and (Test-Path $cache)) {
            $age = (Get-Date) - (Get-Item $cache).LastWriteTime
            if ($age.TotalMinutes -lt 30) {
                try {
                    $c = @(Get-Content $cache -Raw | ConvertFrom-Json | ForEach-Object { $_ })
                    if ($c.Count -ge $Count) { $script:CacheAge = [int]$age.TotalMinutes; return $c }
                } catch { }
            }
        }

        $prefix = @{ stable = 'Release v'; beta = 'Beta v'; nightly = 'Nightly v' }[$Edition]
        $api    = 'https://api.github.com/repos/brave/brave-browser/releases'
        $batch  = @{ stable = 4; beta = 2; nightly = 1 }[$Edition]   # pages requested at once
        $list   = New-Object System.Collections.Generic.List[object]

        Add-Type -AssemblyName System.Net.Http
        $client = New-Object System.Net.Http.HttpClient
        $client.DefaultRequestHeaders.UserAgent.ParseAdd('BravePortableUpdater')
        $client.DefaultRequestHeaders.Accept.ParseAdd('application/vnd.github+json')
        $client.Timeout = [TimeSpan]::FromSeconds(30)
        try {
            $page = 1
            while ($list.Count -lt $Count -and $page -le 16) {
                $tasks = @(foreach ($p in $page..($page + $batch - 1)) {
                    $client.GetStringAsync("$api`?per_page=100&page=$p")
                })
                [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$tasks)
                foreach ($t in $tasks) {
                    $items = @(ConvertFrom-Json $t.Result | ForEach-Object { $_ })
                    foreach ($r in $items) {
                        if ($list.Count -ge $Count) { break }
                        if ($r.name -notlike "$prefix*") { continue }
                        $x = ConvertTo-Release $r
                        if ($x) { $list.Add($x) }
                    }
                    if ($list.Count -ge $Count) { break }
                }
                if ($items.Count -eq 0) { break }
                $page += $batch
            }
        } catch {
            # Network / rate-limit problem: fall back to an old cache if there is one
            if (Test-Path $cache) {
                try {
                    $c = @(Get-Content $cache -Raw | ConvertFrom-Json | ForEach-Object { $_ })
                    if ($c.Count -gt 0) {
                        Write-Host "GitHub request failed ($($_.Exception.GetBaseException().Message)); using saved list." -ForegroundColor Yellow
                        $script:CacheAge = 999
                        return $c
                    }
                } catch { }
            }
            throw
        } finally { $client.Dispose() }

        if ($list.Count -gt 0) {
            try { Set-Content -Path $cache -Value (ConvertTo-Json -InputObject @($list.ToArray()) -Depth 3) -Encoding UTF8 } catch { }
        }
        return $list.ToArray()
    }

    # Shortcut to the Brave exe, placed in this folder
    function New-BraveShortcut {
        try {
            if ($mode -eq 'Portapps') {
                $target = $portapps; $arguments = ''; $work = $PortableRoot
            } else {
                $target = Join-Path $appDir 'brave.exe'
                $arguments = "--user-data-dir=`"$(Join-Path $PortableRoot 'Data')`""
                $work   = $appDir
            }
            if (-not (Test-Path $target)) { return }
            $ws = New-Object -ComObject WScript.Shell
            $sc = $ws.CreateShortcut((Join-Path $PortableRoot 'Brave Portable.lnk'))
            $sc.TargetPath       = $target
            $sc.Arguments        = $arguments
            $sc.WorkingDirectory = $work
            $sc.IconLocation     = "$target,0"
            $sc.Description      = 'Brave Portable'
            $sc.Save()
        } catch { }
    }

    # Manifest file: line 1 = version, then "<size><TAB><relative path>" per file
    function Get-ProblemFiles([string[]]$ManifestLines) {
        $bad = New-Object System.Collections.Generic.List[string]
        for ($i = 1; $i -lt $ManifestLines.Count; $i++) {
            $line = $ManifestLines[$i]
            $t = $line.IndexOf("`t")
            if ($t -lt 1) { continue }
            $len = [long]$line.Substring(0, $t)
            $rel = $line.Substring($t + 1)
            $fi  = New-Object IO.FileInfo (Join-Path $appDir $rel)
            if (-not $fi.Exists -or $fi.Length -ne $len) { $bad.Add($rel) }
        }
        return , $bad
    }

    # Extracts files from the zip into $appDir. OnlyMissing = skip files that already match.
    function Sync-FromZip([string]$ZipPath, [bool]$OnlyMissing, [string]$Ver) {
        $zip = [IO.Compression.ZipFile]::OpenRead($ZipPath)
        $written = 0
        try {
            $lines = New-Object System.Collections.Generic.List[string]
            $lines.Add($Ver)
            foreach ($e in $zip.Entries) {
                if ([string]::IsNullOrEmpty($e.Name)) { continue }      # folder entry
                $rel  = $e.FullName.Replace('/', '\')
                $dest = [IO.Path]::GetFullPath((Join-Path $appDir $rel))
                if (-not $dest.StartsWith($appDir + '\')) { continue }   # safety
                $lines.Add("$($e.Length)`t$rel")
                $need = $true
                if ($OnlyMissing) {
                    $fi = New-Object IO.FileInfo $dest
                    if ($fi.Exists -and $fi.Length -eq $e.Length) { $need = $false }
                }
                if ($need) {
                    $dir = [IO.Path]::GetDirectoryName($dest)
                    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dest, $true)
                    $written++
                }
            }
        } finally { $zip.Dispose() }
        Set-Content -Path $manifestPath -Value $lines -Encoding UTF8
        return $written
    }

    # ---- decide what to do --------------------------------------------------
    $installed = Get-InstalledVersion
    Write-Host "Installed: $(if ($installed) { $installed } else { 'none found' })"

    if ($Version) {
        Write-Host "Looking up $Version..."
        $release = Find-Release -Edition $Edition -Want $Version
        if (-not $release) { Stop-Here "Version $Version was not found in the $Edition releases." }
    } else {
        $force = $false
        while ($true) {
            Write-Host "Fetching recent $Edition versions..."
            $recent = @(Get-RecentReleases $Edition 10 $force)
            if ($recent.Count -eq 0) { Stop-Here "Could not find any $Edition releases." }

            $instIdx = -1
            for ($i = 0; $i -lt $recent.Count; $i++) {
                if ($recent[$i].Version -eq $installed) { $instIdx = $i; break }
            }
            # Yellow = the installed version if it is in the list, otherwise the latest
            $hot = if ($instIdx -ge 0) { $instIdx } else { 0 }

            Write-Host ""
            Write-Host "Recent $Edition versions:" -ForegroundColor Cyan
            for ($i = 0; $i -lt $recent.Count; $i++) {
                $tags = @()
                if ($i -eq 0)        { $tags += 'latest' }
                if ($i -eq $instIdx) { $tags += 'installed' }
                $label = "  [$i] $($recent[$i].Version)   $($recent[$i].Date)"
                if ($tags.Count) { $label += "   (" + ($tags -join ', ') + ")" }
                if ($i -eq $hot) { Write-Host $label -ForegroundColor Yellow } else { Write-Host $label }
            }
            if ($instIdx -lt 0) {
                Write-Host "  Installed: $(if ($installed) { "$installed (not in this list)" } else { 'none' })" -ForegroundColor DarkGray
            }
            if ($script:CacheAge -ge 0) {
                Write-Host "  (saved list, $($script:CacheAge) min old - press R to refresh)" -ForegroundColor DarkGray
            }
            Write-Host ""

            $valid = '0123456789'.Substring(0, $recent.Count) + 'cqr'
            $k = Read-Key "Press 0-$($recent.Count - 1) to choose, C = type a version, R = refresh, Q = quit: " $valid
            Write-Host ""
            if ($k -eq 'r') { $force = $true; continue }
            break
        }
        if ($k -eq 'q') { Stop-Here "Cancelled." 'Yellow' }
        elseif ($k -eq 'c') {
            $typed = (Read-Host "Version (e.g. 1.98.60)").Trim().TrimStart('v')
            $release = Find-Release -Edition $Edition -Want $typed
            if (-not $release) { Stop-Here "Version $typed was not found in the $Edition releases." }
        }
        else { $release = $recent[[int]$k] }
    }
    Write-Host "Selected : $($release.Version)" -ForegroundColor Cyan

    $action = 'update'
    if ($installed -eq $release.Version) {
        $manifest = @()
        if (Test-Path $manifestPath) { $manifest = @(Get-Content $manifestPath) }
        if ($manifest.Count -gt 1 -and $manifest[0] -eq $release.Version) {
            Write-Host "Checking files..."
            $bad = Get-ProblemFiles $manifest
            if ($bad.Count -eq 0) {
                New-BraveShortcut
                Stop-Here "Brave $installed is up to date and all $($manifest.Count - 1) files are present." 'Green'
            }
            Write-Host "$($bad.Count) file(s) missing or damaged. Will download and restore them." -ForegroundColor Yellow
        } else {
            Write-Host "Verifying files against the official package (first time only)..." -ForegroundColor Yellow
        }
        $action = 'repair'
    } else {
        Write-Host "Installing: $(if ($installed) { $installed } else { 'none' }) -> $($release.Version)" -ForegroundColor Yellow
        try {
            if ($installed -and ([version]$release.Version -lt [version]$installed)) {
                Write-Host "Note: this is OLDER than what you have. Your profile may not work with an older Brave." -ForegroundColor Yellow
            }
        } catch { }
    }

    # ---- close portable Brave (only the one in this folder) -----------------
    $running = Get-Process -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like 'brave*' -and $_.Path -and $_.Path -like "$PortableRoot\*" }
    if ($running) {
        Write-Host "Closing portable Brave..."
        $running | Stop-Process -Force
        Start-Sleep -Seconds 2
    }

    # ---- download + install -------------------------------------------------
    $tmp = Join-Path $env:TEMP "brave-update-$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $zipFile = Join-Path $tmp $release.Name
        Write-Host "Downloading $($release.Name)..."
        $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
        if (Test-Path $curl) {
            & $curl -L --fail --silent --show-error -o $zipFile $release.Url
            if ($LASTEXITCODE -ne 0) { throw "Download failed (curl exit $LASTEXITCODE)." }
        } else {
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri $release.Url -OutFile $zipFile -UseBasicParsing
        }

        if ($action -eq 'repair') {
            Write-Host "Restoring missing files..."
            $n = Sync-FromZip $zipFile $true $release.Version
            Write-Host "Done. Restored $n file(s). All files present." -ForegroundColor Green
        } else {
            Write-Host "Installing..."
            $n = Sync-FromZip $zipFile $false $release.Version
            # remove older version folders (profile/data is not in the app folder)
            Get-ChildItem $appDir -Directory |
                Where-Object { $_.Name -match '^\d+(\.\d+){3}$' -and $_.Name -notlike "*.$($release.Version)" } |
                ForEach-Object { Remove-Item $_.FullName -Recurse -Force }
            Write-Host "Done. Brave $($release.Version) installed ($n files)." -ForegroundColor Green
        }
    }
    finally {
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }

    # ---- launcher + start ---------------------------------------------------
    New-BraveShortcut
    Write-Host "Shortcut : 'Brave Portable.lnk' created in this folder."
    if ($mode -eq 'Standalone') {
        $bat = Join-Path $PortableRoot 'Start-Brave.bat'
        $content = "@echo off`r`nstart `"`" `"%~dp0Brave\brave.exe`" --user-data-dir=`"%~dp0Data`"`r`n"
        Set-Content -Path $bat -Value $content -Encoding ASCII
        Write-Host "Use Start-Brave.bat to open this Brave (profile stays in .\Data)."
    }

    Write-Host ""
    $go = Read-Key "Launch Brave now? (y/n): " 'yn'
    if ($go -eq 'y') {
        if ($mode -eq 'Portapps') {
            Start-Process -FilePath $portapps -WorkingDirectory $PortableRoot
        } else {
            $dataDir = Join-Path $PortableRoot 'Data'
            Start-Process -FilePath (Join-Path $appDir 'brave.exe') -ArgumentList "--user-data-dir=`"$dataDir`""
        }
    }
}
catch {
    Write-Host ""
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Press any key to close..." -NoNewline
    try { $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } catch { Start-Sleep -Seconds 8 }
}
