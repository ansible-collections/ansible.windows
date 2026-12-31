#!powershell

# Copyright: (c) 2019, Brant Evans (bevans@redhat.com)
# Copyright: (c) 2026, Hen Yaish (hyaish@redhat.com)
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic
#AnsibleRequires -OSVersion 6.2

Set-StrictMode -Version 2

$spec = @{
    options = @{
        disk_number = @{ type = "int" }
        uniqueid = @{ type = "str" }
        path = @{ type = "str" }
        style = @{ type = "str"; choices = "gpt", "mbr"; default = "gpt" }
        online = @{ type = "bool"; default = $true }
        force = @{ type = "bool"; default = $false }
    }
    mutually_exclusive = @(
        , @('disk_number', 'uniqueid', 'path')
    )
    required_one_of = @(
        , @('disk_number', 'uniqueid', 'path')
    )
    supports_check_mode = $true
}

$module = [Ansible.Basic.AnsibleModule]::Create($args, $spec)

$disk_number = $module.Params.disk_number
$uniqueid = $module.Params.uniqueid
$path = $module.Params.path
$partition_style = $module.Params.style
$bring_online = $module.Params.online
$force_init = $module.Params.force

function Get-AnsibleDisk {
    param(
        $DiskNumber,
        $UniqueId,
        $Path
    )

    try {
        if ($null -ne $DiskNumber) {
            return Get-Disk -Number $DiskNumber -ErrorAction Stop
        }
        elseif ($null -ne $UniqueId) {
            return Get-Disk -UniqueId $UniqueId -ErrorAction Stop
        }
        elseif ($null -ne $Path) {
            return Get-Disk -Path $Path -ErrorAction Stop
        }
    }
    catch {
        $module.FailJson("There was an error retrieving the disk: $($_.Exception.Message)", $_)
    }

    $module.FailJson("Unable to retrieve disk: disk_number, id, or path was not specified")
}

function Initialize-AnsibleDisk {
    param(
        $AnsibleDisk,
        $PartitionStyle
    )

    if ($AnsibleDisk.IsReadOnly -and -not ($module.CheckMode -and $bring_online)) {
        $module.FailJson("Unable to initialize disk as it is read-only")
    }

    $parameters = @{
        Number = $AnsibleDisk.Number
        PartitionStyle = $PartitionStyle
    }

    if ((-Not $module.CheckMode) -And -Not ("Offline" -eq $AnsibleDisk.OperationalStatus)) {
        Initialize-Disk @parameters -Confirm:$false
    }

    $module.Result.changed = $true
}

function Clear-AnsibleDisk {
    param(
        $AnsibleDisk
    )

    $parameters = @{
        Number = $AnsibleDisk.Number
    }

    if (-Not $module.CheckMode) {
        Clear-Disk @parameters -RemoveData -RemoveOEM -Confirm:$false
    }
}

function Set-AnsibleDiskOnline {
    param(
        $AnsibleDisk,
        $BringOnline
    )

    if (-not $BringOnline -or (-not $AnsibleDisk.IsOffline -and -not $AnsibleDisk.IsReadOnly)) {
        return $AnsibleDisk
    }

    if ($module.CheckMode) {
        $module.Result.changed = $true
        return $AnsibleDisk
    }

    if ($AnsibleDisk.IsOffline) {
        try {
            Set-Disk -Number $AnsibleDisk.Number -IsOffline:$false -ErrorAction Stop
            $module.Result.changed = $true
        }
        catch {
            $module.FailJson("Failed to bring disk $($AnsibleDisk.Number) online: $($_.Exception.Message)", $_)
        }
    }
    if ($AnsibleDisk.IsReadOnly) {
        try {
            Set-Disk -Number $AnsibleDisk.Number -IsReadOnly:$false -ErrorAction Stop
            $module.Result.changed = $true
        }
        catch {
            $module.FailJson("Failed to remove write protection from disk $($AnsibleDisk.Number): $($_.Exception.Message)", $_)
        }
    }

    $disk = Get-AnsibleDisk -DiskNumber $AnsibleDisk.Number
    if ($disk.IsOffline -or $disk.IsReadOnly) {
        $module.FailJson("Disk $($disk.Number) is still offline or read-only")
    }
    return $disk
}

$ansible_disk = Get-AnsibleDisk -DiskNumber $disk_number -UniqueId $uniqueid -Path $path

if ($ansible_disk.IsOffline -or $ansible_disk.PartitionStyle -eq 'RAW' -or $force_init) {
    $ansible_disk = Set-AnsibleDiskOnline -AnsibleDisk $ansible_disk -BringOnline $bring_online
}

$ansible_part_style = $ansible_disk.PartitionStyle.ToString()
$style_mismatch = $ansible_part_style -ne $partition_style.ToUpper()
if ($ansible_disk.IsOffline -and -not $bring_online) {
    if ($force_init -or $style_mismatch) {
        $module.FailJson("Disk $($ansible_disk.Number) is offline. Set online to true to initialize the disk.")
    }
    $module.ExitJson()
}

if ($ansible_part_style -eq 'RAW') {
    Initialize-AnsibleDisk -AnsibleDisk $ansible_disk -PartitionStyle $partition_style
}
elseif ($force_init) {
    Clear-AnsibleDisk -AnsibleDisk $ansible_disk
    if ($bring_online) {
        Initialize-AnsibleDisk -AnsibleDisk $ansible_disk -PartitionStyle $partition_style
    }
}
elseif ($style_mismatch) {
    $msg = -join @(
        "Force initialization must be specified since the target partition style: $($partition_style.ToLower()) "
        "is different from the current partition style: $($ansible_part_style.ToLower())"
    )
    $module.FailJson($msg)
}

$module.ExitJson()
