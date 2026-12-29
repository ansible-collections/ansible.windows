[CmdletBinding(SupportsShouldProcess)]
param (
    [Parameter(Mandatory = $true)]
    [string[]]
    $AdapterName,

    [Parameter(Mandatory = $true)]
    [string[]]
    $ComponentId
)

$allBindings = @(Get-NetAdapterBinding -ErrorAction Stop)
$bindings = foreach ($adapterName in $AdapterName) {
    $adapterBindings = @(
        $allBindings | Where-Object { [string]$_.Name -eq $adapterName }
    )

    if ($adapterBindings.Count -eq 0) {
        throw "No network adapter bindings were found for adapter '$adapterName'."
    }

    foreach ($componentId in $ComponentId) {
        $matchingBindings = @(
            $adapterBindings | Where-Object { [string]$_.ComponentID -eq $componentId }
        )

        if ($matchingBindings.Count -ne 1) {
            throw "Expected one binding for component ID '$componentId' on adapter '$adapterName', found $($matchingBindings.Count)."
        }

        [ordered]@{
            interface = [string]$matchingBindings[0].Name
            component_id = [string]$matchingBindings[0].ComponentID
            enabled = [bool]$matchingBindings[0].Enabled
        }
    }
}

$Ansible.Changed = $false
$Ansible.Result = @{
    bindings = @($bindings)
}
