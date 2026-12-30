#!powershell

# Copyright: (c) 2026, Ansible Project
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic
#AnsibleRequires -PowerShell ansible_collections.ansible.windows.plugins.module_utils._PSResourceGet

$spec = @{
    options = @{
        name = @{ type = 'str'; required = $true }
        uri = @{ type = 'str'; aliases = @('source_location') }
        state = @{ type = 'str'; default = 'present'; choices = @('absent', 'present') }
        trusted = @{ type = 'bool' }
        priority = @{ type = 'int' }
        api_version = @{
            type = 'str'
            choices = @('v2', 'v3', 'local', 'nugetserver', 'containerregistry')
        }
        credential_info = @{
            type = 'dict'
            options = @{
                vault_name = @{ type = 'str'; required = $true }
                secret_name = @{ type = 'str'; required = $true }
            }
        }
    }
    supports_check_mode = $true
}

$module = [Ansible.Basic.AnsibleModule]::Create($args, $spec)

$name = $module.Params.name
$uri = $module.Params.uri
$state = $module.Params.state
$trusted = $module.Params.trusted
$priority = $module.Params.priority
$apiVersion = $module.Params.api_version
$credentialInfo = $module.Params.credential_info

function Get-CredentialInfoObject {
    <#
    .SYNOPSIS
    Creates a PSCredentialInfo object from the module credential_info parameter.
    #>
    [Microsoft.PowerShell.PSResourceGet.UtilClasses.PSCredentialInfo]::new($credentialInfo.vault_name, $credentialInfo.secret_name)
}

function Get-ExpectedCredentialInfo {
    <#
    .SYNOPSIS
    Returns the normalized credential_info hashtable for diff output.
    #>
    if ($credentialInfo) {
        @{ vault_name = $credentialInfo.vault_name; secret_name = $credentialInfo.secret_name }
    }
}

function Get-ExpectedUri {
    <#
    .SYNOPSIS
    Returns the expected URI string for diff output, normalizing local paths to file:// URIs.
    #>
    # PSResourceGet stores a local path as a file:// URI, so show it that way in the diff.
    if ($desiredUri.IsFile) { $desiredUri.AbsoluteUri } else { $uri }
}

function Invoke-Unregister {
    <#
    .SYNOPSIS
    Unregisters the repository unless running in check mode.
    #>
    if (-not $module.CheckMode) {
        try {
            Unregister-PSResourceRepository -Name $name -ErrorAction Stop
        }
        catch {
            $module.FailJson("Failed to unregister repository '$name': $($_.Exception.Message)", $_)
        }
    }
    $module.Result.changed = $true
}

function Invoke-Register {
    <#
    .SYNOPSIS
    Registers a new repository and returns the expected state for diff output.
    #>
    # PSGallery is registered with its own switch and cannot be given a uri.
    $isPSGallery = $name -eq 'PSGallery' -and -not $uri
    if (-not $uri -and -not $isPSGallery) {
        $module.FailJson("uri is required when registering a new repository other than 'PSGallery'.")
    }

    $registerParams = @{ ErrorAction = 'Stop' }
    if ($isPSGallery) {
        $registerParams.PSGallery = $true
    }
    else {
        $registerParams.Name = $name
        $registerParams.Uri = $desiredUri
        if ($apiVersion) { $registerParams.ApiVersion = $apiVersion }
        if ($credentialInfo) { $registerParams.CredentialInfo = Get-CredentialInfoObject }
    }
    if ($trusted) { $registerParams.Trusted = $true }
    if ($null -ne $priority) { $registerParams.Priority = $priority }

    if (-not $module.CheckMode) {
        try {
            Register-PSResourceRepository @registerParams
        }
        catch {
            $module.FailJson("Failed to register repository '$name': $($_.Exception.Message)", $_)
        }
    }
    $module.Result.changed = $true

    # What the diff shows in check mode, a real run reads the repository back at the end.
    $defaultPriority = 50
    @{
        name = $name
        uri = if ($isPSGallery) { 'https://www.powershellgallery.com/api/v2' } else { Get-ExpectedUri }
        trusted = [bool]$trusted
        priority = if ($null -ne $priority) { $priority } else { $defaultPriority }
        api_version = if ($isPSGallery) { 'v2' } elseif ($apiVersion) { $apiVersion } elseif ($desiredUri -and $desiredUri.IsFile) { 'local' } else { $null }
        credential_info = if ($isPSGallery) { $null } else { Get-ExpectedCredentialInfo }
    }
}

function Invoke-Update {
    <#
    .SYNOPSIS
    Updates an existing repository if any specified options differ from its current configuration.

    .PARAMETER Repository
    The current PSRepositoryInfo object.

    .PARAMETER Expected
    The hashtable representing the expected post-update state for diff output.
    #>
    param($Repository, $Expected)

    # Only the options that were set are compared, the rest are left as they are.
    $setParams = @{}

    if ($desiredUri -and $desiredUri.AbsoluteUri -ne $Repository.Uri.AbsoluteUri) {
        $setParams.Uri = $desiredUri
        $Expected.uri = Get-ExpectedUri
    }
    if ($null -ne $trusted -and $trusted -ne [bool]$Repository.Trusted) {
        $setParams.Trusted = $trusted
        $Expected.trusted = $trusted
    }
    if ($null -ne $priority -and $priority -ne $Repository.Priority) {
        $setParams.Priority = $priority
        $Expected.priority = $priority
    }
    if ($apiVersion -and $apiVersion -ne $Repository.ApiVersion.ToString().ToLowerInvariant()) {
        $setParams.ApiVersion = $apiVersion
        $Expected.api_version = $apiVersion
    }
    if ($credentialInfo) {
        $current = $Repository.CredentialInfo
        if (-not $current -or
            $current.VaultName -ne $credentialInfo.vault_name -or
            $current.SecretName -ne $credentialInfo.secret_name) {
            $setParams.CredentialInfo = Get-CredentialInfoObject
            $Expected.credential_info = Get-ExpectedCredentialInfo
        }
    }

    if ($setParams.Count -eq 0) {
        return
    }
    if (-not $module.CheckMode) {
        try {
            Set-PSResourceRepository -Name $name @setParams -ErrorAction Stop
        }
        catch {
            $module.FailJson("Failed to update repository '$name': $($_.Exception.Message)", $_)
        }
    }
    $module.Result.changed = $true
}

try {
    Import-AnsibleWindowsPSResourceGet
}
catch {
    $module.FailJson($_.Exception.Message, $_)
}

if ([WildcardPattern]::ContainsWildcardCharacters($name)) {
    $module.FailJson("The repository name '$name' cannot contain wildcard characters.")
}
if ($null -ne $priority -and ($priority -lt 0 -or $priority -gt 100)) {
    $module.FailJson("priority must be between 0 and 100, got $priority.")
}
if ($state -eq 'present' -and $credentialInfo -and
    -not (Get-Module -ListAvailable -Name Microsoft.PowerShell.SecretManagement)) {
    $module.FailJson("credential_info needs the Microsoft.PowerShell.SecretManagement module to read the secret, but it is not installed.")
}

$desiredUri = $null
if ($uri -and -not [Uri]::TryCreate($uri, [UriKind]::Absolute, [ref]$desiredUri)) {
    $module.FailJson("uri '$uri' is not a valid absolute URI or path.")
}

$repo = Get-PSResourceRepository -Name $name -ErrorAction SilentlyContinue
$before = if ($repo) { ConvertTo-AnsibleWindowsPSResourceRepositoryInfo -Repository $repo } else { @{} }
$after = $before.Clone()

if ($state -eq 'absent') {
    if ($repo) {
        Invoke-Unregister
        $after = @{}
    }
}
elseif ($repo) {
    Invoke-Update -Repository $repo -Expected $after
}
else {
    $after = Invoke-Register
}

if ($module.Result.changed -and -not $module.CheckMode -and $state -eq 'present') {
    $updated = Get-PSResourceRepository -Name $name -ErrorAction SilentlyContinue
    if ($updated) {
        $after = ConvertTo-AnsibleWindowsPSResourceRepositoryInfo -Repository $updated
    }
}

if ($module.DiffMode) {
    $module.Diff.before = $before
    $module.Diff.after = $after
}

$module.ExitJson()
