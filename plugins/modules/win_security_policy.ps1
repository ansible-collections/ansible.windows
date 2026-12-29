#!powershell

# Copyright: (c) 2017, Jordan Borean <jborean93@gmail.com>
# Copyright: (c) 2026, Ansible Project
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic
#AnsibleRequires -PowerShell ..module_utils.Process

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$spec = @{
    options = @{
        section = @{ type = 'str'; required = $true }
        key = @{ type = 'str'; required = $true; no_log = $false }
        value = @{ type = 'str'; required = $true }
    }
    supports_check_mode = $true
}
$module = [Ansible.Basic.AnsibleModule]::Create($args, $spec)

$section = $module.Params.section
$key = $module.Params.key
$value = $module.Params.value

$module.Result.section = $section
$module.Result.key = $key
$module.Result.value = $value

Function Assert-SecEditValue {
    param (
        [Parameter(Mandatory = $true)]
        $Module,

        [Parameter(Mandatory = $true)]
        [String]
        $Name,

        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [String]
        $Value
    )

    $invalidCharacters = @("`r", "`n", "`0")
    if ($invalidCharacters | Where-Object { $Value.Contains($_) }) {
        $Module.FailJson("The $Name parameter cannot contain carriage return, line feed, or null characters")
    }

    if ($Name -eq 'key' -and ($Value.Contains('=') -or $Value.Contains('[') -or $Value.Contains(']'))) {
        $Module.FailJson("The key parameter cannot contain '[', ']', or '=' characters")
    }
}

Function New-SecEditDictionary {
    [System.Collections.Specialized.OrderedDictionary]::new([StringComparer]::OrdinalIgnoreCase)
}

Function ConvertFrom-SecEditIni {
    param (
        [Parameter(Mandatory = $true)]
        [String]
        $Path
    )

    # Read the whole file so line endings, blank lines, comments, and
    # SecEdit-specific line continuations are preserved exactly. Parsed values
    # are kept separately and are only used to compare the requested value.
    $rawText = [IO.File]::ReadAllText($Path, [Text.Encoding]::Unicode)
    $lineMatches = [regex]::Matches($rawText, '(?<line>[^\r\n]*)(?<newline>\r\n|\r|\n|$)')
    $lines = [System.Collections.Generic.List[Object]]::new()
    $ini = New-SecEditDictionary
    $currentSection = $null

    foreach ($match in $lineMatches) {
        if ($match.Value.Length -eq 0) {
            continue
        }

        $text = $match.Groups['line'].Value
        $newLine = $match.Groups['newline'].Value
        $key = $null
        $parsedValue = $null

        if ($text -match '^\[(?<section>[^\]]+)\]$') {
            $currentSection = $Matches.section
            if (-not $ini.Contains($currentSection)) {
                $ini.Add($currentSection, (New-SecEditDictionary))
            }
        }
        elseif ($null -ne $currentSection -and $text -match '^(?<key>[^=]+?)\s*=\s*(?<value>.*)$') {
            $key = $Matches.key.Trim()
            $rawValue = $Matches.value.Trim()
            $parsedValue = $rawValue

            $integerValue = 0
            if ([Int32]::TryParse(
                    $rawValue,
                    [System.Globalization.NumberStyles]::Integer,
                    [System.Globalization.CultureInfo]::InvariantCulture,
                    [ref]$integerValue)) {
                $parsedValue = $integerValue
            }
            elseif ($rawValue.Length -ge 2 -and $rawValue.StartsWith('"') -and $rawValue.EndsWith('"')) {
                $parsedValue = $rawValue.Substring(1, $rawValue.Length - 2)
            }

            $ini[$currentSection][$key] = $parsedValue
        }

        $line = [PSCustomObject]@{
            Text = $text
            NewLine = $newLine
            Section = $currentSection
            Key = $key
            Value = $parsedValue
        }
        $lines.Add($line)
    }

    [PSCustomObject]@{
        Lines = $lines
        Ini = $ini
    }
}

Function Get-SecEditValue {
    param (
        [Parameter(Mandatory = $true)]
        $Document,

        [Parameter(Mandatory = $true)]
        [String]
        $Section,

        [Parameter(Mandatory = $true)]
        [String]
        $Key
    )

    if (-not $Document.Ini.Contains($Section)) {
        return $null
    }

    $sectionValues = $Document.Ini[$Section]
    if (-not $sectionValues.Contains($Key)) {
        return $null
    }

    $sectionValues[$Key]
}

Function ConvertTo-SecEditRawText {
    param (
        [Parameter(Mandatory = $true)]
        $Document
    )

    $builder = [System.Text.StringBuilder]::new()
    foreach ($line in $Document.Lines) {
        [void]$builder.Append($line.Text)
        [void]$builder.Append($line.NewLine)
    }

    $builder.ToString()
}

Function Set-SecEditValue {
    param (
        [Parameter(Mandatory = $true)]
        $Document,

        [Parameter(Mandatory = $true)]
        [String]
        $Section,

        [Parameter(Mandatory = $true)]
        [String]
        $Key,

        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [String]
        $Value
    )

    if (-not $Document.Ini.Contains($Section)) {
        throw "The section '$Section' does not exist in the SecEdit document"
    }

    $sectionValues = $Document.Ini[$Section]
    if ($sectionValues.Contains($Key)) {
        for ($i = 0; $i -lt $Document.Lines.Count; $i++) {
            $line = $Document.Lines[$i]
            if ($line.Section -eq $Section -and $line.Key -eq $Key) {
                if ($Value -eq '' -and $Section -ne 'Privilege Rights') {
                    $Document.Lines.RemoveAt($i)
                    $sectionValues.Remove($Key)
                }
                else {
                    $line.Text = "$Key = $Value"
                    $line.Value = $Value
                    $sectionValues[$Key] = $Value
                }
                return $Document
            }
        }

        throw "Failed to find the SecEdit line for key '$Key' in section '$Section'"
    }

    if ($Value -eq '') {
        return $Document
    }

    $sectionStart = -1
    $sectionEnd = $Document.Lines.Count
    for ($i = 0; $i -lt $Document.Lines.Count; $i++) {
        if ($Document.Lines[$i].Section -eq $Section -and $null -eq $Document.Lines[$i].Key -and $Document.Lines[$i].Text -match '^\[[^\]]+\]$') {
            $sectionStart = $i
            break
        }
    }

    if ($sectionStart -lt 0) {
        throw "Failed to find the SecEdit section '$Section'"
    }

    for ($i = $sectionStart + 1; $i -lt $Document.Lines.Count; $i++) {
        if ($Document.Lines[$i].Text -match '^\[[^\]]+\]$') {
            $sectionEnd = $i
            break
        }
    }

    # Insert the new key at the end of its section while retaining the
    # section's existing line-ending style.
    $newLine = $Document.Lines[$sectionStart].NewLine
    if ([String]::IsNullOrEmpty($newLine)) {
        $newLine = "`r`n"
    }

    $line = [PSCustomObject]@{
        Text = "$Key = $Value"
        NewLine = $newLine
        Section = $Section
        Key = $Key
        Value = $Value
    }
    $Document.Lines.Insert($sectionEnd, $line)
    $sectionValues[$Key] = $Value

    $Document
}

Function Invoke-SecEdit {
    param (
        [Parameter(Mandatory = $true)]
        [String[]]
        $ArgumentList
    )

    $logPath = [IO.Path]::GetTempFileName()
    try {
        $arguments = @($ArgumentList) + @('/quiet', '/log', $logPath)
        $process = Start-AnsibleWindowsProcess -FilePath 'secedit.exe' -ArgumentList $arguments

        $log = ''
        if (Test-Path -LiteralPath $logPath) {
            $log = ((Get-Content -LiteralPath $logPath -Encoding Unicode) -join "`n").Trim()
        }

        [PSCustomObject]@{
            ExitCode = $process.ExitCode
            Stdout = $process.Stdout
            Stderr = $process.Stderr
            Log = $log
        }
    }
    finally {
        Remove-Item -LiteralPath $logPath -Force -ErrorAction SilentlyContinue
    }
}

Function Export-SecEditPolicy {
    param (
        [Parameter(Mandatory = $true)]
        $Module
    )

    $seceditPath = [IO.Path]::GetTempFileName()
    try {
        $attempt = 0
        while ($true) {
            $attempt++

            # Ensure the configuration file has a UTF-16-LE byte order mark so
            # the parser reads the exported bytes with the intended encoding.
            Set-Content -LiteralPath $seceditPath -Value '' -Encoding Unicode

            $export = Invoke-SecEdit -ArgumentList @('/export', '/cfg', $seceditPath)
            $document = ConvertFrom-SecEditIni -Path $seceditPath

            if ($export.ExitCode -eq 0 -and $document.Ini.Count -gt 0) {
                break
            }

            if ($attempt -ge 3) {
                $Module.Result.rc = $export.ExitCode
                $Module.Result.stdout = $export.Stdout
                $Module.Result.stderr = $export.Stderr
                $Module.Result.export_log = $export.Log
                $Module.FailJson("Failed to export the SecEdit configuration to $seceditPath after $attempt attempts")
            }

            Start-Sleep -Seconds 1
        }

        $document
    }
    finally {
        Remove-Item -LiteralPath $seceditPath -Force -ErrorAction SilentlyContinue
    }
}

Function Set-SecEditPolicy {
    param (
        [Parameter(Mandatory = $true)]
        $Module,

        [Parameter(Mandatory = $true)]
        $Document,

        [Parameter(Mandatory = $true)]
        [String]
        $Section,

        [Parameter(Mandatory = $true)]
        [String]
        $Key,

        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [String]
        $Value
    )

    $seceditPath = [IO.Path]::GetTempFileName()
    $databasePath = [IO.Path]::GetTempFileName()
    try {
        # SecEdit requires a database path that does not already exist.
        Remove-Item -LiteralPath $databasePath -Force

        $updatedDocument = Set-SecEditValue -Document $Document -Section $Section -Key $Key -Value $Value
        $iniContents = ConvertTo-SecEditRawText -Document $updatedDocument
        Set-Content -LiteralPath $seceditPath -Value $iniContents -Encoding Unicode -NoNewline

        $arguments = @('/configure', '/db', $databasePath, '/cfg', $seceditPath)
        if ($Section -eq 'Privilege Rights') {
            # A blank user-right assignment is the SecEdit representation of
            # "no accounts"; omitting the key leaves the existing right intact.
            $arguments += @('/overwrite', '/areas', 'user_rights')
        }

        $Module.Result.changed = $true
        $configure = Invoke-SecEdit -ArgumentList $arguments
        $Module.Result.import_log = $configure.Log

        if ($configure.ExitCode -ne 0) {
            $Module.Result.rc = $configure.ExitCode
            $Module.Result.stdout = $configure.Stdout
            $Module.Result.stderr = $configure.Stderr
            $Module.FailJson("Failed to configure the SecEdit policy from $seceditPath")
        }
    }
    finally {
        Remove-Item -LiteralPath $seceditPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $databasePath -Force -ErrorAction SilentlyContinue
    }
}

Function Repair-LegalNoticeText {
    # SecEdit writes LegalNoticeText as REG_MULTI_SZ with a trailing null even
    # though the policy expects REG_SZ. Trim the extra null so the registry
    # value does not contain an unknown character marker.
    $legalNoticePath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
    if (-not (Test-Path -LiteralPath $legalNoticePath)) {
        return
    }

    $properties = Get-ItemProperty -LiteralPath $legalNoticePath
    if ('LegalNoticeText' -notin $properties.PSObject.Properties.Name) {
        return
    }

    $rawValue = $properties.LegalNoticeText
    if ($null -eq $rawValue) {
        return
    }

    if ($rawValue -is [System.Array]) {
        $existingText = (($rawValue | Where-Object { $null -ne $_ }) -join '')
    }
    else {
        $existingText = [String]$rawValue
    }

    $repairedText = $existingText.TrimEnd("`0")

    # The registry provider can hide a trailing NUL from LegalNoticeText, so
    # rewrite the value as REG_SZ even when the visible text is unchanged.
    [void](New-ItemProperty -LiteralPath $legalNoticePath -Name 'LegalNoticeText' -Value $repairedText -PropertyType String -Force)
}

Function Get-SecEditDiff {
    param (
        [Parameter(Mandatory = $true)]
        [String]
        $Section,

        [Parameter(Mandatory = $true)]
        [String]
        $Key,

        [AllowNull()]
        $CurrentValue,

        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [String]
        $DesiredValue
    )

    $diff = "[$Section]`n"
    if ($null -ne $CurrentValue) {
        $diff += "-$Key = $CurrentValue`n"
    }
    $diff += "+$Key = $DesiredValue`n"

    $diff.Trim()
}

Assert-SecEditValue -Module $module -Name 'section' -Value $section
Assert-SecEditValue -Module $module -Name 'key' -Value $key
Assert-SecEditValue -Module $module -Name 'value' -Value $value

if ($section -eq 'Privilege Rights') {
    $module.Warn('Using this module to edit rights and privileges is error-prone; use ansible.windows.win_user_right instead')
}

$seceditDocument = Export-SecEditPolicy -Module $module
if (-not $seceditDocument.Ini.Contains($section)) {
    $module.FailJson("The section '$section' does not exist in SecEdit.exe output ini")
}

$currentValue = Get-SecEditValue -Document $seceditDocument -Section $section -Key $key

$module.Result.current_value = $currentValue

if ($null -eq $currentValue -and $value -eq '') {
    $module.ExitJson()
}

if ([String]$currentValue -cne $value) {
    if ($module.DiffMode) {
        $module.Result.diff = @{
            prepared = Get-SecEditDiff -Section $section -Key $key -CurrentValue $currentValue -DesiredValue $value
        }
    }

    if ($module.CheckMode) {
        $module.Result.changed = $true
        $module.ExitJson()
    }

    Set-SecEditPolicy -Module $module -Document $seceditDocument -Section $section -Key $key -Value $value

    $verificationDocument = Export-SecEditPolicy -Module $module
    Repair-LegalNoticeText

    $verifiedValue = Get-SecEditValue -Document $verificationDocument -Section $section -Key $key

    if ($null -ne $verifiedValue) {
        if ([String]$verifiedValue -cne $value) {
            $module.FailJson("Failed to change the value for key '$key' in section '$section', the value is still $verifiedValue")
        }
    }
    elseif ($value -ne '') {
        $module.FailJson("The key '$key' in section '$section' is not a valid key, cannot set this value")
    }
}

$module.ExitJson()
