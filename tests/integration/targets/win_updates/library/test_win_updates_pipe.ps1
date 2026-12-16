#!powershell

# Copyright: Contributors to the Ansible project
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic
#Requires -Module Ansible.ModuleUtils.AddType

$module = [Ansible.Basic.AnsibleModule]::Create($args, @{
        options = @{
            module_source = @{ type = 'str'; required = $true }
        }
    })

# Compile the embedded C# from the actual module without running Windows Update.
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($module.Params.module_source, [ref]$null, [ref]$parseErrors)
if ($parseErrors) {
    $module.FailJson("Could not parse win_updates.ps1: $($parseErrors -join '; ')")
}
$pipeSource = $ast.Find({
        param($node)

        $node -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
        $node.StringConstantType -eq 'SingleQuotedHereString' -and
        $node.Value -match '(?m)^\s*public class PipeServer\b'
    }, $true)
if (-not $pipeSource) {
    $module.FailJson('Could not find the embedded PipeServer source in win_updates.ps1')
}
Add-CSharpType -AnsibleModule $module -References $pipeSource.Value

$sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$name = "win-updates-test-$([Guid]::NewGuid())"
$pipe = [Ansible.Windows.WinUpdates.PipeServer]::new($name, $sid, "$name-cancel", $null)
$cancelledWrite = $false
try {
    # Invoke the cancellation callback directly so the token is already cancelled before WriteLine.
    $pipe.WaitCallback($null, $false)
    try {
        $pipe.WriteLine('test')
    }
    catch [System.OperationCanceledException] {
        $cancelledWrite = $true
    }
}
finally {
    $pipe.Dispose()
}

if (-not $cancelledWrite) {
    $module.FailJson('PipeServer.WriteLine() did not throw OperationCanceledException for an already-cancelled token')
}
$module.ExitJson()
