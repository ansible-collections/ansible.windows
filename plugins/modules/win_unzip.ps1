#!powershell

# Copyright: (c) 2015, Phil Schwartz <schwartzmx@gmail.com>
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic
#AnsibleRequires -PowerShell ..module_utils.Process

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$spec = @{
    options = @{
        src = @{ type = 'path'; required = $true }
        dest = @{ type = 'path'; required = $true }
        delete_archive = @{ type = 'bool'; default = $false }
        recurse = @{ type = 'bool'; default = $false }
        creates = @{ type = 'path' }
        password = @{ type = 'str'; no_log = $true }
    }
    supports_check_mode = $true
}

$module = [Ansible.Basic.AnsibleModule]::Create($args, $spec)

$src = $module.Params.src
$dest = $module.Params.dest
$creates = $module.Params.creates
$recurse = $module.Params.recurse
$delete_archive = $module.Params.delete_archive
$password = $module.Params.password
$check_mode = $module.CheckMode
$pscx_extensions = @('.bz2', '.gz', '.msu', '.tar', '.zip')

function Get-FullDirectoryPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $full_path = [System.IO.Path]::GetFullPath($Path)
    if (-not $full_path.EndsWith([System.IO.Path]::DirectorySeparatorChar)) {
        $full_path += [System.IO.Path]::DirectorySeparatorChar
    }

    return $full_path
}

function ConvertTo-JsonSafePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    # PowerShell 3.0/4.0 ConvertTo-Json cannot serialize strings that end with
    # a backslash. Return paths without trailing directory separators.
    return $Path.TrimEnd('\', '/')
}

function Assert-AbsolutePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    if (-not [System.IO.Path]::IsPathRooted($Path)) {
        $module.FailJson("$Name must be an absolute path. Got '$Path'.")
    }
}

function Test-DestinationContainsPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Destination,
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    return $Path.StartsWith($Destination, [System.StringComparison]::Ordinal)
}

function Assert-EntryIsContained {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Source,
        [Parameter(Mandatory = $true)]
        [string]$EntryName,
        [Parameter(Mandatory = $true)]
        [string]$Destination
    )

    $full_destination = Get-FullDirectoryPath -Path $Destination

    try {
        $entry_target_path = [System.IO.Path]::Combine($Destination, $EntryName)
        $full_target_path = [System.IO.Path]::GetFullPath($entry_target_path)
    }
    catch {
        $module.FailJson("Archive '$Source' contains an invalid entry '$EntryName': $($_.Exception.Message)")
    }

    if (-not (Test-DestinationContainsPath -Destination $full_destination -Path $full_target_path)) {
        $module.FailJson("Archive '$Source' contains entry '$EntryName', which would extract outside '$Destination'.")
    }

    return $full_target_path
}

function Invoke-SystemTar {
    param(
        [Parameter(Mandatory = $true)]
        [string]$TarExe,
        [Parameter(Mandatory = $true)]
        [string]$Source,
        [Parameter(Mandatory = $true)]
        [string]$TarSource,
        [Parameter(Mandatory = $true)]
        [string]$Destination,
        [Parameter(Mandatory = $true)]
        [ValidateSet('List', 'VerboseList', 'Extract')]
        [string]$Mode
    )

    $destination_has_unicode = [System.Text.RegularExpressions.Regex]::IsMatch($Destination, '[^\x00-\x7F]')
    $temp_directory = $null
    $tar_destination = $Destination

    try {
        if ($destination_has_unicode -and $Mode -eq 'Extract') {
            $temp_directory = [System.IO.Path]::Combine(
                [System.IO.Path]::GetTempPath(),
                [System.Guid]::NewGuid().ToString('N')
            )
            New-Item -ItemType Directory -Path $temp_directory | Out-Null
            $tar_destination = [System.IO.Path]::Combine($temp_directory, 'dest')
            New-Item -ItemType Directory -Path $tar_destination | Out-Null
        }

        $tar_arguments = switch ($Mode) {
            'List' { @('-tf', $TarSource) }
            'VerboseList' { @('-tvf', $TarSource) }
            'Extract' { @('-xf', $TarSource, '-C', $tar_destination) }
        }

        $process_params = @{
            FilePath = $TarExe
            ArgumentList = $tar_arguments
        }
        if ($Mode -eq 'Extract') {
            $process_params.WorkingDirectory = $tar_destination
        }

        try {
            $tar_result = Start-AnsibleWindowsProcess @process_params
        }
        catch {
            $module.FailJson("Error extracting '$Source' to '$Destination' using tar.exe: $($_.Exception.Message)")
        }

        if ($tar_result.ExitCode -ne 0) {
            $module.FailJson("Error extracting '$Source' to '$Destination' using tar.exe (rc=$($tar_result.ExitCode)): $($tar_result.Stderr)")
        }

        if ($destination_has_unicode -and $Mode -eq 'Extract') {
            Get-ChildItem -LiteralPath $tar_destination -Force |
                Copy-Item -Destination $Destination -Recurse -Force
        }

        return $tar_result.Stdout
    }
    finally {
        if ($null -ne $temp_directory -and (Test-Path -LiteralPath $temp_directory)) {
            Remove-Item -LiteralPath $temp_directory -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-UnicodeSafeTarSource {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Source
    )

    $temp_directory = $null
    $tar_source = $Source

    if ([System.Text.RegularExpressions.Regex]::IsMatch($Source, '[^\x00-\x7F]')) {
        $temp_directory = [System.IO.Path]::Combine(
            [System.IO.Path]::GetTempPath(),
            [System.Guid]::NewGuid().ToString('N')
        )
        New-Item -ItemType Directory -Path $temp_directory | Out-Null
        $tar_source = [System.IO.Path]::Combine($temp_directory, [System.IO.Path]::GetFileName($Source))
        Copy-Item -LiteralPath $Source -Destination $tar_source
    }

    return [PSCustomObject]@{
        TarSource = $tar_source
        TempDirectory = $temp_directory
    }
}

function Test-TarEntriesAreContained {
    param(
        [Parameter(Mandatory = $true)]
        [string]$TarExe,
        [Parameter(Mandatory = $true)]
        [string]$Source,
        [Parameter(Mandatory = $true)]
        [string]$TarSource,
        [Parameter(Mandatory = $true)]
        [string]$Destination
    )

    # Use -tf for reliable entry names and -tvf for entry types. Verbose
    # output can contain spaces in entry names, so parsing names from it is
    # less reliable than using the dedicated name listing.
    $entry_names = Invoke-SystemTar -TarExe $TarExe -Source $Source -TarSource $TarSource -Destination $Destination -Mode List
    $verbose_entries = Invoke-SystemTar -TarExe $TarExe -Source $Source -TarSource $TarSource -Destination $Destination -Mode VerboseList

    foreach ($verbose_entry in ($verbose_entries -split '\r?\n')) {
        if (-not $verbose_entry) {
            continue
        }

        # Tar archives can contain symbolic links, hard links, devices, and
        # FIFOs whose targets are not represented by the entry name. Reject
        # every entry that is not a regular file or directory.
        $entry_type = $verbose_entry[0]
        if ($entry_type -ne '-' -and $entry_type -ne 'd') {
            $module.FailJson("Archive '$Source' contains unsupported entry type '$entry_type'. Only regular files and directories can be extracted.")
        }
    }

    foreach ($entry_name in ($entry_names -split '\r?\n')) {
        if (-not $entry_name) {
            continue
        }

        Assert-EntryIsContained -Source $Source -EntryName $entry_name -Destination $Destination | Out-Null
    }
}

function Expand-ZipArchive {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Source,
        [Parameter(Mandatory = $true)]
        [string]$Destination
    )

    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        Add-Type -AssemblyName System.IO.Compression
    }
    catch {
        $module.FailJson("Unable to load the .NET ZIP classes required to extract '$Source': $($_.Exception.Message)")
    }

    $archive = $null

    try {
        $archive = [System.IO.Compression.ZipFile]::OpenRead($Source)
        foreach ($entry in $archive.Entries) {
            $entry_name = $entry.FullName
            if (-not $entry_name) {
                $module.FailJson("Archive '$Source' contains an empty entry name.")
            }

            $full_target_path = Assert-EntryIsContained -Source $Source -EntryName $entry_name -Destination $Destination

            $is_directory = $entry_name.EndsWith('/') -or $entry_name.EndsWith('\')
            if ($is_directory) {
                $entry_directory = $full_target_path
            }
            else {
                $entry_directory = [System.IO.Path]::GetDirectoryName($full_target_path)
            }

            if ($entry_directory -and -not (Test-Path -LiteralPath $entry_directory -PathType Container)) {
                try {
                    New-Item -ItemType Directory -Path $entry_directory -WhatIf:$check_mode | Out-Null
                }
                catch {
                    $module.FailJson("Error creating directory '$entry_directory' while extracting '$Source': $($_.Exception.Message)")
                }
            }

            if (-not $is_directory -and -not $check_mode) {
                try {
                    [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $full_target_path, $true)
                }
                catch {
                    $module.FailJson("Error extracting '$Source' to '$Destination': $($_.Exception.Message)")
                }
            }
        }
    }
    finally {
        if ($null -ne $archive) {
            $archive.Dispose()
        }
    }

    $module.Result.changed = $true
}

function Get-NewNestedArchive {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Destination,
        [Parameter(Mandatory = $true)]
        [string]$SourceFullPath,
        [Parameter(Mandatory = $true)]
        [string[]]$ExcludePaths
    )

    $new_archives = @()
    foreach ($found_archive in (Get-ChildItem -LiteralPath $Destination -Recurse -File -Force -ErrorAction Stop)) {
        if ($pscx_extensions -notcontains $found_archive.Extension.ToLowerInvariant()) {
            continue
        }

        $found_path = [System.IO.Path]::GetFullPath($found_archive.FullName)
        if (-not $found_path.Equals($SourceFullPath, [System.StringComparison]::OrdinalIgnoreCase) -and
            $ExcludePaths -notcontains $found_path) {
            $new_archives += $found_path
        }
    }

    return $new_archives
}

function Expand-WithPscx {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Source,
        [Parameter(Mandatory = $true)]
        [string]$Destination
    )

    if (-not (Get-Module -Name Pscx -ListAvailable)) {
        $module.FailJson("The PSCX PowerShell module is required for this archive type, recursive extraction, or a password-protected archive.")
    }

    try {
        Import-Module -Name Pscx -ErrorAction Stop
    }
    catch {
        $module.FailJson("Error importing the PSCX PowerShell module: $($_.Exception.Message)")
    }

    $preexisting_archives = @()
    if (Test-Path -LiteralPath $Destination -PathType Container) {
        $preexisting_archives = @(
            Get-ChildItem -LiteralPath $Destination -Recurse -File -Force |
                Where-Object { $pscx_extensions -contains $_.Extension.ToLowerInvariant() } |
                ForEach-Object { [System.IO.Path]::GetFullPath($_.FullName) }
        )
    }

    $expand_params = @{
        OutputPath = $Destination
        Force = $true
        WhatIf = $check_mode
    }
    if ($null -ne $password) {
        $expand_params.Password = ConvertTo-SecureString -String $password -AsPlainText -Force
    }

    try {
        Pscx\Expand-Archive -LiteralPath $Source @expand_params
    }
    catch {
        $module.FailJson("Error expanding '$Source' to '$Destination': $($_.Exception.Message)")
    }
    $module.Result.changed = $true

    if ($recurse -and -not $check_mode) {
        $source_full_path = [System.IO.Path]::GetFullPath($Source)
        $pending_archives = New-Object -TypeName 'System.Collections.Generic.List[string]'
        $processed_archives = New-Object -TypeName 'System.Collections.Generic.List[string]'

        foreach ($new_archive in (Get-NewNestedArchive -Destination $Destination -SourceFullPath $source_full_path -ExcludePaths @($preexisting_archives))) {
            $pending_archives.Add($new_archive)
        }

        while ($pending_archives.Count -gt 0) {
            $nested_archive_path = $pending_archives[0]
            $pending_archives.RemoveAt(0)

            try {
                Pscx\Expand-Archive -LiteralPath $nested_archive_path @expand_params
            }
            catch {
                $module.FailJson("Error recursively expanding '$nested_archive_path' to '$Destination': $($_.Exception.Message)")
            }

            if ($delete_archive -and -not $check_mode) {
                try {
                    Remove-Item -LiteralPath $nested_archive_path -Force -ErrorAction Stop
                }
                catch {
                    $module.FailJson("Failed to delete nested archive '$nested_archive_path': $($_.Exception.Message)")
                }
                $module.Result.removed = $true
            }

            $processed_archives.Add($nested_archive_path)

            $exclude_paths = @($preexisting_archives) + @($processed_archives) + @($pending_archives)
            foreach ($new_archive in (Get-NewNestedArchive -Destination $Destination -SourceFullPath $source_full_path -ExcludePaths $exclude_paths)) {
                $pending_archives.Add($new_archive)
            }
        }
    }
}

Assert-AbsolutePath -Path $src -Name 'src'
Assert-AbsolutePath -Path $dest -Name 'dest'

$module.Result.changed = $false
$module.Result.dest = ConvertTo-JsonSafePath -Path $dest
$module.Result.removed = $false
$module.Result.src = ConvertTo-JsonSafePath -Path $src

if ($creates -and (Test-Path -LiteralPath $creates)) {
    $module.Result.msg = "The file or directory '$creates' already exists."
    $module.ExitJson()
}

if (-not (Test-Path -LiteralPath $src -PathType Leaf)) {
    $module.FailJson("Archive '$src' does not exist or is not a file.")
}

try {
    [void][System.IO.Path]::GetFullPath($dest)
}
catch {
    $module.FailJson("Invalid destination path '$dest': $($_.Exception.Message)")
}

if (Test-Path -LiteralPath $dest -PathType Container) {
    # The destination already exists and can be used by every extraction path.
}
elseif (Test-Path -LiteralPath $dest) {
    $module.FailJson("Destination '$dest' exists and is not a directory.")
}
else {
    try {
        New-Item -ItemType Directory -Path $dest -WhatIf:$check_mode | Out-Null
    }
    catch {
        $module.FailJson("Error creating destination directory '$dest': $($_.Exception.Message)")
    }
}

$filename_lower = [System.IO.Path]::GetFileName($src).ToLowerInvariant()
$is_tar_compatible = $filename_lower -match '\.(tar|tar\.gz|tgz|tar\.bz2|tbz2|tar\.xz|txz)$'

$use_pscx = $false
if ($filename_lower.EndsWith('.zip') -and -not $recurse -and $null -eq $password) {
    Expand-ZipArchive -Source $src -Destination $dest
}
elseif ($is_tar_compatible -and -not $recurse -and $null -eq $password) {
    $system_tar = [System.IO.Path]::Combine($env:SystemRoot, 'System32', 'tar.exe')
    if (Test-Path -LiteralPath $system_tar -PathType Leaf) {
        $tar_source = Get-UnicodeSafeTarSource -Source $src
        try {
            Test-TarEntriesAreContained -TarExe $system_tar -Source $src -TarSource $tar_source.TarSource -Destination $dest
            if (-not $check_mode) {
                Invoke-SystemTar -TarExe $system_tar -Source $src -TarSource $tar_source.TarSource -Destination $dest -Mode Extract | Out-Null
            }
            $module.Result.changed = $true
        }
        finally {
            if ($null -ne $tar_source.TempDirectory -and (Test-Path -LiteralPath $tar_source.TempDirectory)) {
                Remove-Item -LiteralPath $tar_source.TempDirectory -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
    else {
        $use_pscx = $true
    }
}
else {
    $use_pscx = $true
}

if ($use_pscx) {
    Expand-WithPscx -Source $src -Destination $dest
}

if ($delete_archive) {
    $module.Result.changed = $true
    if (-not $check_mode) {
        try {
            Remove-Item -LiteralPath $src -Force -ErrorAction Stop
        }
        catch {
            $module.FailJson("Failed to delete archive '$src': $($_.Exception.Message)")
        }
        $module.Result.removed = $true
    }
}

$module.ExitJson()
