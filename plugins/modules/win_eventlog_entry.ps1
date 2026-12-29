#!powershell

# Copyright: (c) 2017, Andrew Saraceni <andrew.saraceni@gmail.com>
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic

Set-StrictMode -Version 2
$ErrorActionPreference = "Stop"

$spec = @{
    options = @{
        log = @{ type = "str"; required = $true }
        source = @{ type = "str"; required = $true }
        event_id = @{ type = "int"; required = $true }
        msg = @{ type = "str"; required = $true }
        entry_type = @{
            type = "str"
            choices = @("Error", "FailureAudit", "Information", "SuccessAudit", "Warning")
            default = "Information"
        }
        category = @{ type = "int" }
        raw_data = @{ type = "str" }
    }
    supports_check_mode = $true
}

$module = [Ansible.Basic.AnsibleModule]::Create($args, $spec)

$log = $module.Params.log
$source = $module.Params.source
$event_id = $module.Params.event_id
$msg = $module.Params.msg
$entry_type = $module.Params.entry_type
$category = $module.Params.category
$raw_data = $module.Params.raw_data

if ([String]::IsNullOrWhiteSpace($log)) {
    $module.FailJson("log must not be empty")
}

if ([String]::IsNullOrWhiteSpace($source)) {
    $module.FailJson("source must not be empty")
}

if ([String]::IsNullOrWhiteSpace($msg)) {
    $module.FailJson("msg must not be empty")
}

if ($event_id -lt 0 -or $event_id -gt 65535) {
    $module.FailJson("Event ID must be between 0 and 65535")
}

if ($null -ne $category -and ($category -lt 0 -or $category -gt [Int16]::MaxValue)) {
    $module.FailJson("Category must be between 0 and 32767")
}

$raw_bytes = $null
if ($null -ne $raw_data -and $raw_data -ne "") {
    $raw_values = @($raw_data -split ",")
    $raw_bytes = New-Object Byte[] $raw_values.Count

    for ($i = 0; $i -lt $raw_values.Count; $i++) {
        $raw_value = $raw_values[$i].Trim()
        $parsed_byte = [Byte]0
        if (-not $raw_value -or -not [Byte]::TryParse($raw_value, [ref]$parsed_byte)) {
            $module.FailJson("Raw data must be a comma-separated list of integers between 0 and 255")
        }
        $raw_bytes[$i] = $parsed_byte
    }
}

$module.Result.entry = @{
    log = $log
    source = $source
    event_id = $event_id
    entry_type = $entry_type
    category = $category
    raw_data = if ($null -ne $raw_bytes) { @($raw_bytes | ForEach-Object { [int]$_ }) } else { $null }
}

try {
    $log_exists = [System.Diagnostics.EventLog]::Exists($log)
}
catch {
    $module.FailJson("Failed to check whether log $log exists: $($_.Exception.Message)", $_)
}

if (-not $log_exists) {
    $module.FailJson("Log $log does not exist and cannot be written to")
}

try {
    $source_exists = [System.Diagnostics.EventLog]::SourceExists($source, ".")
}
catch {
    $module.FailJson("Failed to check whether source $source exists: $($_.Exception.Message)", $_)
}

if (-not $source_exists) {
    $module.FailJson("Source $source does not exist")
}

try {
    $source_log = [System.Diagnostics.EventLog]::LogNameFromSourceName($source, ".")
}
catch {
    $module.FailJson("Failed to find the log for source ${source}: $($_.Exception.Message)", $_)
}

if ($source_log -ne $log) {
    $module.FailJson("Source $source does not belong to log $log and cannot be written to")
}

$write_category = if ($null -ne $category) { $category } else { 0 }
$write_raw_data = if ($null -ne $raw_bytes) { $raw_bytes } else { [byte[]]@() }

if (-not $module.CheckMode) {
    $event_log = [System.Diagnostics.EventLog]::new($log, ".", $source)
    try {
        $event_log.WriteEntry(
            $msg,
            [System.Diagnostics.EventLogEntryType]$entry_type,
            $event_id,
            $write_category,
            $write_raw_data
        )
    }
    catch {
        $module.FailJson("Failed to write entry to log $log from source ${source}: $($_.Exception.Message)", $_)
    }
    finally {
        $event_log.Dispose()
    }
}

$module.Result.changed = $true
$module.Result.msg = "Entry added to log $log from source $source"
$module.ExitJson()
