$ErrorActionPreference = 'Stop'
$port = 5081
$baseUrl = "http://127.0.0.1:$port"
$serverPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'server.ps1'
$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("laisrda-test-" + [Guid]::NewGuid().ToString('N'))
$logPath = Join-Path ([System.IO.Path]::GetTempPath()) ("laisrda-server-" + [Guid]::NewGuid().ToString('N') + '.log')
$errorPath = "$logPath.err"
$process = $null
$assertions = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "FAIL: $Message" }
    $script:assertions++
    Write-Host "PASS: $Message"
}

function Assert-Status {
    param([scriptblock]$Action, [int]$ExpectedStatus, [string]$Message)
    try {
        & $Action | Out-Null
        $actual = 200
    } catch {
        $actual = [int]$_.Exception.Response.StatusCode
    }
    Assert-True ($actual -eq $ExpectedStatus) "$Message (HTTP $actual)"
}

try {
    $null = New-Item -ItemType Directory -Path $testRoot
    $powerShellExe = (Get-Process -Id $PID).Path
    $arguments = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$serverPath`"",
        '-Port', [string]$port, '-DataDirectory', "`"$testRoot`""
    )
    $process = Start-Process -FilePath $powerShellExe -ArgumentList $arguments -PassThru -WindowStyle Hidden -RedirectStandardOutput $logPath -RedirectStandardError $errorPath

    $ready = $false
    for ($attempt = 0; $attempt -lt 50; $attempt++) {
        if ($process.HasExited) { throw "Demo server exited early. $([System.IO.File]::ReadAllText($errorPath))" }
        try {
            $null = Invoke-WebRequest -Uri "$baseUrl/" -UseBasicParsing -TimeoutSec 1
            $ready = $true
            break
        } catch { Start-Sleep -Milliseconds 150 }
    }
    Assert-True $ready 'HTTP server starts and serves the application shell'

    $appScript = Invoke-WebRequest -Uri "$baseUrl/app.js" -UseBasicParsing
    Assert-True ($appScript.Content.Contains('window.addEventListener("hashchange"') -and $appScript.Content.Contains('function navigateTo(destination)') -and $appScript.Content.Contains('request("/api/session")')) 'Client-side navigation handles routes and starts from the session endpoint'
    $seed = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'data\demo-data.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $sectionIds = @($seed.stages | ForEach-Object { $_.id })
    $allSectionsPresent = $true
    for ($section = 2; $section -le 44; $section++) {
        if ($sectionIds -notcontains "s$section") { $allSectionsPresent = $false; break }
    }
    Assert-True $allSectionsPresent 'Workflow represents every statutory section from 2 through 44'
    Assert-Status { Invoke-WebRequest -Uri "$baseUrl/api/app-data" -UseBasicParsing -TimeoutSec 2 } 401 'Protected application API rejects anonymous requests'
    $public = Invoke-RestMethod -Uri "$baseUrl/api/claimant-lookup" -Method Post -ContentType 'application/json' -Body '{"nic":"000000000V"}'
    Assert-True ($public.status -eq 'Under inquiry') 'Public lookup returns the matching demo claim status'
    Assert-True (-not ($public.PSObject.Properties.Name -contains 'nic') -and -not ($public.PSObject.Properties.Name -contains 'name') -and -not ($public.PSObject.Properties.Name -contains 'amount')) 'Public lookup excludes direct identity and compensation fields'

    $surveySession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $surveySession -ContentType 'application/json' -Body '{"role":"survey"}'
    $surveyData = Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $surveySession
    $surveyClaimantsWithNic = @($surveyData.data.claimants | Where-Object { $_.nic })
    Assert-True ($surveyData.data.claimants.Count -eq $seed.claimants.Count -and $surveyClaimantsWithNic.Count -eq 0) 'Staff app-data response omits raw claimant NIC values'
    $lookupAfterStaffRead = Invoke-RestMethod -Uri "$baseUrl/api/claimant-lookup" -Method Post -ContentType 'application/json' -Body '{"nic":"000000000V"}'
    Assert-True ($lookupAfterStaffRead.status -eq $public.status) 'Server-side claimant lookup still works after client data redaction'

    $publicSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $publicSession -ContentType 'application/json' -Body '{"role":"public"}'
    $publicIdentity = Invoke-RestMethod -Uri "$baseUrl/api/session" -Method Get -WebSession $publicSession
    Assert-True ($publicIdentity.user.role -eq 'public' -and -not ($publicIdentity.PSObject.Properties.Name -contains 'data')) 'Public sign-in resolves only its minimal session identity'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $publicSession } 403 'Public role cannot retrieve staff acquisition and claimant records'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/workflow/s11/complete" -Method Post -WebSession $publicSession -ContentType 'application/json' -Body '{"note":"Public role check"}' } 403 'Public role cannot act on statutory workflow stages'

    $staffSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{"role":"acquisition-officer"}'
    $data = Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $staffSession
    Assert-True ($data.data.project.id -eq 'LA-2025-014') 'Role-based login opens the seeded acquisition'
    Assert-True ($data.data.project.name -eq $seed.project.name) 'Project names retain UTF-8 characters in the API'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/workflow/s11/complete" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{"note":"Role check"}' } 403 'A role not assigned to Section 11 cannot complete it'

    $null = Invoke-RestMethod -Uri "$baseUrl/api/logout" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{}'
    $landsSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $landsSession -ContentType 'application/json' -Body '{"role":"lands-division"}'
    $updated = Invoke-RestMethod -Uri "$baseUrl/api/workflow/s11/complete" -Method Post -WebSession $landsSession -ContentType 'application/json' -Body '{"note":"Declaration reference test-001"}'
    $completed = @($updated.data.stages | Where-Object { $_.id -eq 's11' })[0]
    $next = @($updated.data.stages | Where-Object { $_.id -eq 's12' })[0]
    Assert-True ($completed.status -eq 'complete' -and $next.status -eq 'in_progress') 'Authorized completion advances exactly one workflow stage'
    Assert-True ($updated.data.audit[0].action -like '*completed') 'Stage completion appends an audit event'

    $storePath = Join-Path $testRoot 'acquisitions.json'
    $normalStore = Get-Content -LiteralPath $storePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $normalStore.project.route = 'normal'
    foreach ($stage in $normalStore.stages) {
        if ($stage.status -eq 'not_configured') { continue }
        if ($stage.id -eq 's38a') { $stage.status = 'pending' }
        elseif ($stage.id -eq 's38') { $stage.status = 'in_progress' }
        else { $stage.status = 'complete' }
    }
    [System.IO.File]::WriteAllText($storePath, (ConvertTo-Json -InputObject $normalStore -Depth 20), [System.Text.Encoding]::UTF8)
    $ministrySession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $ministrySession -ContentType 'application/json' -Body '{"role":"land-ministry"}'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/workflow/s38a/start" -Method Post -WebSession $ministrySession -ContentType 'application/json' -Body '{}' } 404 'Normal route does not expose the Section 38A branch'
    $normalResult = Invoke-RestMethod -Uri "$baseUrl/api/workflow/s38/complete" -Method Post -WebSession $ministrySession -ContentType 'application/json' -Body '{"note":"Normal route vesting reference test-002"}'
    $normalVesting = @($normalResult.data.stages | Where-Object { $_.id -eq 's38' })[0]
    Assert-True ($normalVesting.status -eq 'complete') 'Normal route allows the Section 38 vesting step without Section 38A'
    Write-Host "`n$assertions integration checks passed."
} catch {
    Write-Error $_
    if (Test-Path -LiteralPath $logPath) { Get-Content -LiteralPath $logPath -Tail 30 }
    if (Test-Path -LiteralPath $errorPath) { Get-Content -LiteralPath $errorPath -Tail 30 }
    exit 1
} finally {
    if ($null -ne $process -and -not $process.HasExited) {
        Stop-Process -Id $process.Id -Force
        $process.WaitForExit()
    }
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
    if (Test-Path -LiteralPath $logPath) { Remove-Item -LiteralPath $logPath -Force }
    if (Test-Path -LiteralPath $errorPath) { Remove-Item -LiteralPath $errorPath -Force }
}
