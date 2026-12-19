$ErrorActionPreference = 'Stop'
$port = 5081
$baseUrl = "http://127.0.0.1:$port"
$serverPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'server.ps1'
$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("laisrda-test-" + [Guid]::NewGuid().ToString('N'))
$logPath = Join-Path ([System.IO.Path]::GetTempPath()) ("laisrda-server-" + [Guid]::NewGuid().ToString('N') + '.log')
$errorPath = "$logPath.err"
$demoPassword = 'Demo-Only-NotASecret-2026!'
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
    Assert-True ($appScript.Content.Contains('["record", "submit", "close"]') -and $appScript.Content.Contains('Line Ministry authority decision')) 'Generic workbench actions and dual-approval fields match the server workflow API'
    $retryableDirectoryLoad = $appScript.Content -match '(?s)\.catch\(\(error\) => \{\s*userDirectoryState\.error = error\.message;\s*userDirectoryState\.loaded = false;'
    Assert-True ($appScript.Content.Contains('function userManagementPage()') -and $appScript.Content.Contains('function renderForcedPasswordChange()') -and $retryableDirectoryLoad -and $appScript.Content.Contains('visibleNavItems')) 'User administration, retryable directory errors and forced-password navigation are wired in the client'
    $seed = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'data\demo-data.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $sectionIds = @($seed.stages | ForEach-Object { $_.id })
    $allSectionsPresent = $true
    for ($section = 2; $section -le 44; $section++) {
        if ($sectionIds -notcontains "s$section") { $allSectionsPresent = $false; break }
    }
    Assert-True $allSectionsPresent 'Workflow represents every statutory section from 2 through 44'
    $areaIds = @($seed.workAreas | ForEach-Object { $_.id })
    $allWorkAreasPresent = $true
    for ($areaNumber = 1; $areaNumber -le 28; $areaNumber++) {
        if ($areaIds -notcontains ('LAM-{0:D3}' -f $areaNumber)) { $allWorkAreasPresent = $false; break }
    }
    Assert-True ($allWorkAreasPresent -and $seed.integrationProviders.Count -ge 8) 'Seed includes all numbered LAM 001–028 work areas and simulated agency integrations'
    $section44 = @($seed.stages | Where-Object { $_.id -eq 's44' })[0]
    Assert-True ($section44.label -like '*Vesting*' -and $seed.workAreas[21].title -like '*Retention*') 'Section 44 vesting and the separate retention work area are labeled distinctly'
    Assert-Status { Invoke-WebRequest -Uri "$baseUrl/api/app-data" -UseBasicParsing -TimeoutSec 2 } 401 'Protected application API rejects anonymous requests'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/claimant-status" -Method Get } 401 'Claimant status requires a verified session'
    $invalidLogin = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $invalidLogin -ContentType 'application/json' -Body '{"role":"survey","password":"incorrect-demo-password"}' } 401 'Staff login rejects an incorrect password'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/session" -Method Get -WebSession $invalidLogin } 401 'Failed staff login does not establish a session'
    $lockoutRole = 'authentication-lockout-test'
    for ($attempt = 0; $attempt -lt 5; $attempt++) {
        Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -ContentType 'application/json' -Body "{`"role`":`"$lockoutRole`",`"password`":`"wrong`"}" } 401 "Unknown role login attempt $($attempt + 1) is rejected"
    }
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -ContentType 'application/json' -Body "{`"role`":`"$lockoutRole`",`"password`":`"wrong`"}" } 429 'Repeated failed staff logins are temporarily locked'
    $publicSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/claimant-login" -Method Post -WebSession $publicSession -ContentType 'application/json' -Body '{"nic":"000000000V"}'
    $publicIdentity = Invoke-RestMethod -Uri "$baseUrl/api/session" -Method Get -WebSession $publicSession
    $public = Invoke-RestMethod -Uri "$baseUrl/api/claimant-status" -Method Get -WebSession $publicSession
    Assert-True ($publicIdentity.user.role -eq 'public' -and $public.claimReference -eq 'CLM-0001' -and $public.status -eq 'Under inquiry') 'NIC verification creates a claimant-scoped status session'
    Assert-True (-not ($public.PSObject.Properties.Name -contains 'nic') -and -not ($public.PSObject.Properties.Name -contains 'amount') -and -not ($public.PSObject.Properties.Name -contains 'documents')) 'Authenticated claimant status excludes NIC, compensation and evidence details'
    $secondPublicSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/claimant-login" -Method Post -WebSession $secondPublicSession -ContentType 'application/json' -Body '{"nic":"000000001V"}'
    $secondPublic = Invoke-RestMethod -Uri "$baseUrl/api/claimant-status" -Method Get -WebSession $secondPublicSession
    Assert-True ($secondPublic.claimReference -eq 'CLM-0002' -and $secondPublic.claimReference -ne $public.claimReference) 'Each verified claimant session is scoped to its own claim'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/claimant-status" -Method Get -WebSession (New-Object Microsoft.PowerShell.Commands.WebRequestSession) } 401 'An unrelated session cannot read claimant status'

    $surveySession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $surveySession -ContentType 'application/json' -Body "{`"role`":`"survey`",`"password`":`"$demoPassword`"}"
    $surveyData = Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $surveySession
    $surveyClaimantsWithNic = @($surveyData.data.claimants | Where-Object { $_.nic })
    Assert-True ($surveyData.data.claimants.Count -eq $seed.claimants.Count -and $surveyClaimantsWithNic.Count -eq 0) 'Staff app-data response omits raw claimant NIC values'
    $lookupAfterStaffRead = Invoke-RestMethod -Uri "$baseUrl/api/claimant-status" -Method Get -WebSession $publicSession
    Assert-True ($lookupAfterStaffRead.status -eq $public.status) 'Claimant session remains available after staff data redaction'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $publicSession } 403 'Public role cannot retrieve staff acquisition and claimant records'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/workflow/s11/complete" -Method Post -WebSession $publicSession -ContentType 'application/json' -Body '{"note":"Public role check"}' } 403 'Public role cannot act on statutory workflow stages'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $publicSession -ContentType 'application/json' -Body '{"areaId":"LAM-001","action":"record","fields":{"reference":"PUBLIC"}}' } 403 'Public claimant cannot create staff workflow records'

    $staffSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body "{`"role`":`"acquisition-officer`",`"password`":`"$demoPassword`"}"
    $data = Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $staffSession
    Assert-True ($data.data.project.id -eq 'LA-2025-014') 'Role-based login opens the seeded acquisition'
    Assert-True ($data.data.project.name -eq $seed.project.name) 'Project names retain UTF-8 characters in the API'
    $initiationResult = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{"areaId":"LAM-001","action":"close","fields":{"reference":"INIT-TEST","summary":"Demo initiation complete"}}'
    Assert-True ($initiationResult.item.status -eq 'Complete' -and $initiationResult.data.acquisitionRequests[0].status -eq 'Complete') 'Generic initiation form submits a server-supported close action'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/workflow/s11/complete" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{"note":"Role check"}' } 403 'A role not assigned to Section 11 cannot complete it'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{"areaId":"LAM-003","action":"approve","fields":{"authorityOne":"Approved","authorityTwo":"Approved"}}' } 403 'Workflow-area actions enforce their assigned roles'

    $lineSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $lineSession -ContentType 'application/json' -Body "{`"role`":`"line-ministry`",`"password`":`"$demoPassword`"}"
    $landsAuthoritySession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $landsAuthoritySession -ContentType 'application/json' -Body "{`"role`":`"lands-division`",`"password`":`"$demoPassword`"}"
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $lineSession -ContentType 'application/json' -Body '{"areaId":"LAM-003","action":"approve","fields":{"authorityOne":"Pending","authorityTwo":"Approved","dsDivision":"Beliatta","dsConsent":"Not required","reference":"AUTH-01"}}' } 409 'Section 2 approval requires both authority decisions'
    $storePath = Join-Path $testRoot 'acquisitions.json'
    $gateStore = Get-Content -LiteralPath $storePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $gateStore.project.westernProvince = $true
    [System.IO.File]::WriteAllText($storePath, (ConvertTo-Json -InputObject $gateStore -Depth 20), [System.Text.Encoding]::UTF8)
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $lineSession -ContentType 'application/json' -Body '{"areaId":"LAM-003","action":"approve","fields":{"authorityOne":"Approved","authorityTwo":"Pending","dsDivision":"Western Province","dsConsent":"Granted","reference":"AUTH-DS-SELF"}}' } 403 'Line Ministry cannot self-record external DS consent'
    $firstAuthority = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $lineSession -ContentType 'application/json' -Body '{"areaId":"LAM-003","action":"approve","fields":{"authorityOne":"Approved","authorityTwo":"Pending","dsDivision":"Western Province","dsConsent":"Pending","reference":"AUTH-02"}}'
    Assert-True ($firstAuthority.item.status -eq 'Pending Lands Division approval' -and $firstAuthority.item.actorRole -eq 'line-ministry') 'Section 2 records the Line Ministry decision as a distinct first approval'
    $gateStore = Get-Content -LiteralPath $storePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $gateStore.project.westernProvince = $false
    [System.IO.File]::WriteAllText($storePath, (ConvertTo-Json -InputObject $gateStore -Depth 20), [System.Text.Encoding]::UTF8)
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsAuthoritySession -ContentType 'application/json' -Body '{"areaId":"LAM-003","action":"approve","fields":{"authorityOne":"Approved","authorityTwo":"Approved","dsDivision":"Beliatta","dsConsent":"Not required","reference":"AUTH-DS-OVERRIDE"}}' } 409 'Lands Division cannot change the DS division recorded on the application'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $lineSession -ContentType 'application/json' -Body '{"areaId":"LAM-003","action":"approve","fields":{"authorityOne":"Approved","authorityTwo":"Approved","dsDivision":"Western Province","dsConsent":"Granted","reference":"AUTH-03"}}' } 403 'Line Ministry cannot self-record the Lands Division approval or DS consent'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsAuthoritySession -ContentType 'application/json' -Body '{"areaId":"LAM-003","action":"approve","fields":{"authorityOne":"Approved","authorityTwo":"Approved","dsDivision":"Western Province","dsConsent":"Pending","reference":"AUTH-04"}}' } 409 'Western Province Section 2 final approval requires DS consent'
    $authorityResult = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsAuthoritySession -ContentType 'application/json' -Body '{"areaId":"LAM-003","action":"approve","fields":{"authorityOne":"Approved","authorityTwo":"Approved","dsDivision":"Western Province","dsConsent":"Granted","reference":"AUTH-05"}}'
    Assert-True ($authorityResult.item.status -eq 'Approved' -and $authorityResult.item.actorRole -eq 'lands-division') 'Distinct Lands Division approval and Western Province DS consent complete Section 2 routing'
    $gateStore = Get-Content -LiteralPath $storePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $gateStore.project.westernProvince = $false
    [System.IO.File]::WriteAllText($storePath, (ConvertTo-Json -InputObject $gateStore -Depth 20), [System.Text.Encoding]::UTF8)

    $highwaySession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $highwaySession -ContentType 'application/json' -Body "{`"role`":`"highway-project`",`"password`":`"$demoPassword`"}"
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $highwaySession -ContentType 'application/json' -Body '{"areaId":"LAM-002","action":"validate","fields":{"slramsId":"SLR-WRONG","roadCode":"A2","chainageStart":"KM 14+200","chainageEnd":"KM 26+500","dsDivision":"Beliatta"}}' } 409 'SLRAMS validation rejects mismatched project references'
    $slramsResult = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $highwaySession -ContentType 'application/json' -Body '{"areaId":"LAM-002","action":"validate","fields":{"slramsId":"SLR-24-00817","roadCode":"A2","chainageStart":"KM 14+200","chainageEnd":"KM 26+500","dsDivision":"Beliatta"}}'
    Assert-True ($slramsResult.item.status -eq 'Validated') 'Matching road, chainage and DS values pass simulated SLRAMS validation'

    $landsWorkflowSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body "{`"role`":`"lands-division`",`"password`":`"$demoPassword`"}"
    $evidenceText = 'Fictional demo evidence; no personal information.'
    $evidenceBase64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($evidenceText))
    $evidencePayload = @{
        areaId = 'LAM-025'
        action = 'record'
        fields = @{
            claimantReference = 'CLM-0003'; claimantName = 'Submitted name is not authoritative'; lot = 'LOT-003'
            language = 'Sinhala'; documentType = 'Test evidence'; documentReference = 'DOC-TEST-1'
        }
        attachment = @{ fileName = 'fictional-evidence.txt'; contentType = 'text/plain'; data = $evidenceBase64 }
    } | ConvertTo-Json -Depth 5 -Compress
    $evidenceUpload = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body $evidencePayload
    $uploadedEvidence = @($evidenceUpload.data.documentRecords | Where-Object { $_.id -eq $evidenceUpload.item.attachmentId } | Select-Object -First 1)
    $evidencePath = Join-Path (Join-Path $testRoot 'documents') ($evidenceUpload.item.attachmentId + '.txt')
    $evidenceFields = ($evidencePayload | ConvertFrom-Json).fields
    $wrongLotFields = $evidenceFields | ConvertTo-Json -Depth 5 | ConvertFrom-Json
    $wrongLotFields.lot = 'LOT-002'
    $wrongLotEvidence = @{
        areaId = 'LAM-025'; action = 'record'; fields = $wrongLotFields
        attachment = @{ fileName = 'fictional-evidence.txt'; contentType = 'text/plain'; data = $evidenceBase64 }
    } | ConvertTo-Json -Depth 5 -Compress
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body $wrongLotEvidence } 409 'Evidence upload rejects a claimant and lot mismatch'
    Assert-True ($uploadedEvidence.Count -eq 1 -and $uploadedEvidence[0].metadataOnly -eq $false -and $uploadedEvidence[0].claimant -eq 'K. Fernando' -and (Test-Path -LiteralPath $evidencePath)) 'Authorized document work area stores a validated attachment linked to its registered claimant outside the public directory'
    $downloadedEvidence = Invoke-WebRequest -Uri "$baseUrl/api/documents/$($evidenceUpload.item.attachmentId)/download" -Method Get -WebSession $landsWorkflowSession -UseBasicParsing
    Assert-True ($downloadedEvidence.StatusCode -eq 200 -and $downloadedEvidence.Content -eq $evidenceText) 'Authorized document role can retrieve the exact stored attachment'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/documents/$($evidenceUpload.item.attachmentId)/download" -Method Get -WebSession $surveySession } 403 'A role outside the document authorization set cannot download evidence'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/documents/$($evidenceUpload.item.attachmentId)/download" -Method Get -WebSession $publicSession } 403 'Claimant portal sessions cannot download staff evidence'
    $unsupportedEvidence = @{
        areaId = 'LAM-025'; action = 'record'; fields = $evidenceFields
        attachment = @{ fileName = 'not-allowed.exe'; contentType = 'application/octet-stream'; data = $evidenceBase64 }
    } | ConvertTo-Json -Depth 5 -Compress
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body $unsupportedEvidence } 400 'Document upload rejects file types outside the explicit allowlist'
    $wrongSignatureEvidence = @{
        areaId = 'LAM-025'; action = 'record'; fields = $evidenceFields
        attachment = @{ fileName = 'not-a-pdf.pdf'; contentType = 'application/pdf'; data = $evidenceBase64 }
    } | ConvertTo-Json -Depth 5 -Compress
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body $wrongSignatureEvidence } 400 'Document upload verifies file signatures instead of trusting extensions'
    $metadataOnlyResult = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body (@{
        areaId = 'LAM-025'; action = 'record'; fields = $evidenceFields
    } | ConvertTo-Json -Depth 5 -Compress)
    $metadataOnlyRecord = @($metadataOnlyResult.data.documentRecords | Where-Object { $_.id -eq $metadataOnlyResult.item.id } | Select-Object -First 1)
    Assert-True ($metadataOnlyRecord.Count -eq 1 -and $metadataOnlyRecord[0].metadataOnly -eq $true -and -not $metadataOnlyResult.item.attachmentId) 'Metadata-only document records remain supported without creating a stored file'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $surveySession -ContentType 'application/json' -Body $evidencePayload } 403 'Only assigned document roles can upload claimant evidence'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/workflow/s12/start" -Method Post -WebSession $surveySession -ContentType 'application/json' -Body '{}' } 409 'Future statutory stage cannot start before the current stage is complete'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"areaId":"LAM-010","action":"schedule","fields":{"lot":"LOT-003","noticeDate":"2026-12-01","hearingDate":"2026-12-10","reference":"INQ-SHORT"}}' } 409 'Inquiry scheduling rejects less than the configured demo notice period'
    $inquiryResult = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"areaId":"LAM-010","action":"schedule","fields":{"lot":"LOT-003","noticeDate":"2026-12-01","hearingDate":"2026-12-20","reference":"INQ-VALID"}}'
    Assert-True ($inquiryResult.item.status -eq 'Scheduled') 'Inquiry schedule persists when the demo notice interval is met'

    $valuationSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $valuationSession -ContentType 'application/json' -Body "{`"role`":`"valuation`",`"password`":`"$demoPassword`"}"
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $valuationSession -ContentType 'application/json' -Body '{"areaId":"LAM-014","action":"award","fields":{"lot":"LOT-003","awardReference":"AWD-003","amount":"5200000","claimantName":"K. Fernando"}}' } 409 'Award cannot proceed before an approved lot valuation'
    $valuationResult = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $valuationSession -ContentType 'application/json' -Body '{"areaId":"LAM-013","action":"approve","fields":{"lot":"LOT-003","valuationReference":"VAL-003","valuationAmount":"5200000","reportReference":"VR-003"}}'
    Assert-True ($valuationResult.item.status -eq 'Approved') 'Valuation report approval is persisted'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $valuationSession -ContentType 'application/json' -Body '{"areaId":"LAM-014","action":"award","fields":{"lot":"LOT-003","awardReference":"AWD-003","amount":"5200000"}}' } 400 'Award creation requires a claimant identity'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $valuationSession -ContentType 'application/json' -Body '{"areaId":"LAM-014","action":"award","fields":{"lot":"LOT-003","awardReference":"AWD-003","amount":"-1","claimantName":"K. Fernando"}}' } 400 'Award creation rejects non-positive amounts'
    $awardResult = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $valuationSession -ContentType 'application/json' -Body '{"areaId":"LAM-014","action":"award","fields":{"lot":"LOT-003","awardReference":"AWD-003","amount":"5200000","claimantName":"K. Fernando"}}'
    Assert-True ($awardResult.item.status -eq 'Awarded' -and $awardResult.data.awardRecords[0].lot -eq 'LOT-003') 'Section 17 award becomes visible in its saved register'
    $accountsSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $accountsSession -ContentType 'application/json' -Body "{`"role`":`"accounts`",`"password`":`"$demoPassword`"}"
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $accountsSession -ContentType 'application/json' -Body '{"areaId":"LAM-017","action":"pay","fields":{"lot":"LOT-002","claimantName":"S. Jayawardena","acceptance":"Accepted","voucherReference":"VCH-NO-AWARD","amount":"1000"}}' } 409 'Voucher and payment records require a saved award for that lot'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $accountsSession -ContentType 'application/json' -Body '{"areaId":"LAM-017","action":"pay","fields":{"lot":"LOT-003","claimantName":"K. Fernando","acceptance":"Accepted","voucherReference":"VCH-TEST","amount":"0"}}' } 400 'Payment rejects a zero or invalid amount'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $accountsSession -ContentType 'application/json' -Body '{"areaId":"LAM-017","action":"pay","fields":{"lot":"LOT-003","claimantName":"Other claimant","acceptance":"Accepted","voucherReference":"VCH-TEST","amount":"5200000"}}' } 409 'Payment claimant must match the saved lot award'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $accountsSession -ContentType 'application/json' -Body '{"areaId":"LAM-017","action":"pay","fields":{"lot":"LOT-003","claimantName":"K. Fernando","acceptance":"Disputed","voucherReference":"VCH-TEST","amount":"5200000"}}' } 409 'Payment requires claimant acceptance and a voucher reference'
    $paymentResult = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $accountsSession -ContentType 'application/json' -Body '{"areaId":"LAM-017","action":"pay","fields":{"lot":"LOT-003","claimantName":"K. Fernando","acceptance":"Accepted","voucherReference":"VCH-TEST","amount":"5200000"}}'
    Assert-True ($paymentResult.item.status -eq 'Paid' -and $paymentResult.data.integrationEvents[0].externalCallMade -eq $false) 'AP payment simulation persists a paid demo record without external calls'
    $paidLot = @($paymentResult.data.lots | Where-Object { $_.id -eq 'LOT-003' })[0]
    Assert-True ($paidLot.status -eq 'Compensation paid' -and $paidLot.stage -eq 'Section 23') 'Payment updates the lot lifecycle status and statutory stage'
    $newLotResult = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $surveySession -ContentType 'application/json' -Body '{"areaId":"LAM-004","action":"record","fields":{"tracingType":"Advanced tracing","lot":"LOT-011","plan":"Mat/BE/117","owner":"Demo owner","area":"0.22","landUse":"Garden","reference":"TR-011","summary":"Tracing intake"}}'
    Assert-True ($newLotResult.data.lots[0].id -eq 'LOT-011' -and $newLotResult.data.project.lotsTotal -eq ($seed.project.lotsTotal + 1) -and $newLotResult.item.fields.tracingType -eq 'Advanced tracing') 'Survey lot registration persists initial/advanced tracing type with lot and project counts'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{"areaId":"LAM-009","action":"record","fields":{"claimantName":"Demo claimant","lot":"LOT-011","claimType":"Ownership","language":"Sinhala","lateClaim":"Yes"}}' } 400 'Late claims require an explanatory reason'
    $newClaimResult = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{"areaId":"LAM-009","action":"record","fields":{"claimantName":"Demo claimant","lot":"LOT-011","claimType":"Ownership","language":"Sinhala","lateClaim":"Yes","lateClaimReason":"Demo filing date explanation"}}'
    Assert-True ($newClaimResult.data.claimants[0].status -eq 'Late claim received' -and -not ($newClaimResult.data.claimants[0].PSObject.Properties.Name -contains 'nic')) 'Late claim registration persists a privacy-safe claimant profile'
    $claimedLot = @($newClaimResult.data.lots | Where-Object { $_.id -eq 'LOT-011' })[0]
    Assert-True ($claimedLot.status -eq 'Late claim received' -and $claimedLot.stage -eq 'Section 7') 'Claim registration advances its lot state to Section 7'
    $integrationResult = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{"areaId":"LAM-023","action":"simulate","fields":{"integration":"SLRAMS","reference":"SIM-001","status":"Validated","summary":"Local reference simulation"}}'
    Assert-True ($integrationResult.data.integrationEvents[0].externalCallMade -eq $false -and $integrationResult.data.integrationEvents[0].provider -eq 'SLRAMS') 'Integration action is persisted and explicitly makes no external call'
    $persistedData = Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $staffSession
    Assert-True ($persistedData.data.workItems.Count -ge 9 -and -not (@($persistedData.data.claimants | Where-Object { $_.nic }).Count -gt 0)) 'Work items persist across requests and staff responses omit claimant NICs'
    $routeNormal = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"areaId":"LAM-006","action":"approve","fields":{"route":"normal","reference":"ROUTE-NORMAL"}}'
    Assert-True ($routeNormal.data.project.route -eq 'normal' -and $routeNormal.item.status -eq 'Approved') 'Authorized Section 4 route approval changes the project to the normal branch'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/workflow/s38a/start" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{}' } 404 'Normal route selection hides the expedited Section 38A stage'
    $routeExpedited = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"areaId":"LAM-006","action":"approve","fields":{"route":"expedited","reference":"ROUTE-EXPEDITED"}}'
    Assert-True ($routeExpedited.data.project.route -eq 'expedited') 'Authorized Section 4 route approval can select the expedited branch before possession begins'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{"areaId":"LAM-018","action":"take-possession","fields":{"lot":"LOT-005","possessionDate":"2026-12-20","principalAmount":"1000000","interestRate":"5","compensationDueDate":"2026-12-30"}}' } 409 'Expedited early possession is blocked until Section 38A authority is complete'
    $earlyStore = Get-Content -LiteralPath $storePath -Raw -Encoding UTF8 | ConvertFrom-Json
    (@($earlyStore.stages | Where-Object { $_.id -eq 's38a' })[0]).status = 'complete'
    [System.IO.File]::WriteAllText($storePath, (ConvertTo-Json -InputObject $earlyStore -Depth 20), [System.Text.Encoding]::UTF8)
    $earlyPossession = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{"areaId":"LAM-018","action":"take-possession","fields":{"lot":"LOT-005","possessionDate":"2026-12-20","principalAmount":"1000000","interestRate":"5","compensationDueDate":"2026-12-30"}}'
    Assert-True ($earlyPossession.item.status -eq 'Possession recorded' -and [decimal]$earlyPossession.item.interestLkr -eq [decimal]1369.86) 'Section 38A possession persists and calculates demonstration interest'

    $null = Invoke-RestMethod -Uri "$baseUrl/api/logout" -Method Post -WebSession $staffSession -ContentType 'application/json' -Body '{}'
    $landsSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $landsSession -ContentType 'application/json' -Body "{`"role`":`"lands-division`",`"password`":`"$demoPassword`"}"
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
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $ministrySession -ContentType 'application/json' -Body "{`"role`":`"land-ministry`",`"password`":`"$demoPassword`"}"
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"areaId":"LAM-006","action":"approve","fields":{"route":"expedited","reference":"ROUTE-LATE"}}' } 409 'Route change is blocked after normal-route vesting has started'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/workflow/s38a/start" -Method Post -WebSession $ministrySession -ContentType 'application/json' -Body '{}' } 404 'Normal route does not expose the Section 38A branch'
    $possessionSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $possessionSession -ContentType 'application/json' -Body "{`"role`":`"acquisition-officer`",`"password`":`"$demoPassword`"}"
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $possessionSession -ContentType 'application/json' -Body '{"areaId":"LAM-018","action":"take-possession","fields":{"lot":"LOT-005","possessionDate":"2026-12-30"}}' } 409 'Normal-route possession requires prior payment or court deposit'
    $paidPossession = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $possessionSession -ContentType 'application/json' -Body '{"areaId":"LAM-018","action":"take-possession","fields":{"lot":"LOT-004","possessionDate":"2026-12-30"}}'
    Assert-True ($paidPossession.item.status -eq 'Possession recorded') 'Normal-route possession proceeds for a lot with recorded compensation payment'
    $possessedLot = @($paidPossession.data.lots | Where-Object { $_.id -eq 'LOT-004' })[0]
    Assert-True ($possessedLot.status -eq 'Possession recorded' -and $possessedLot.stage -eq 'Possession') 'Normal possession advances the lot lifecycle without regressing its stage'
    $courtDeposit = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $accountsSession -ContentType 'application/json' -Body '{"areaId":"LAM-016","action":"deposit","fields":{"lot":"LOT-005","caseReference":"CASE-005","court":"Demo District Court","amount":"950000","depositDate":"2026-12-30"}}'
    Assert-True ($courtDeposit.item.status -eq 'Deposited') 'Court deposit record supports disputed compensation'
    $depositedPossession = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $possessionSession -ContentType 'application/json' -Body '{"areaId":"LAM-018","action":"take-possession","fields":{"lot":"LOT-005","possessionDate":"2026-12-30"}}'
    Assert-True ($depositedPossession.item.status -eq 'Possession recorded') 'Normal-route possession may follow a recorded court deposit'
    $legalSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $legalSession -ContentType 'application/json' -Body "{`"role`":`"legal`",`"password`":`"$demoPassword`"}"
    $appeal = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $legalSession -ContentType 'application/json' -Body '{"areaId":"LAM-015","action":"appeal","fields":{"lot":"LOT-004","reviewLevel":"LARC","caseReference":"AP-004","appealStatus":"Open"}}'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $ministrySession -ContentType 'application/json' -Body '{"areaId":"LAM-020","action":"vest","fields":{"lot":"LOT-004","vestingReference":"VEST-004","assetReference":"ASSET-004"}}' } 409 'Open appeal blocks vesting finality'
    $resolvedAppeal = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $legalSession -ContentType 'application/json' -Body "{`"areaId`":`"LAM-015`",`"action`":`"resolve`",`"fields`":{`"lot`":`"LOT-004`",`"recordId`":`"$($appeal.item.id)`",`"decision`":`"Resolved in demo`"}}"
    Assert-True ($resolvedAppeal.item.status -eq 'Resolved') 'Legal role can resolve an identified open appeal'
    $vesting = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $ministrySession -ContentType 'application/json' -Body '{"areaId":"LAM-020","action":"vest","fields":{"lot":"LOT-004","vestingReference":"VEST-004","assetReference":"ASSET-004"}}'
    Assert-True ($vesting.item.status -eq 'Vested' -and $vesting.data.vestingRecords[0].lot -eq 'LOT-004') 'Section 44 vesting and fixed-asset record persist after appeal finality'
    $vestedLot = @($vesting.data.lots | Where-Object { $_.id -eq 'LOT-004' })[0]
    Assert-True ($vestedLot.status -eq 'Vested' -and $vestedLot.stage -eq 'Section 44') 'Vesting updates the lot-level acquisition state'
    $divestiture = Invoke-RestMethod -Uri "$baseUrl/api/work-items" -Method Post -WebSession $ministrySession -ContentType 'application/json' -Body '{"areaId":"LAM-021","action":"divest","fields":{"lot":"LOT-004","courtReference":"COURT-004","divestingReason":"Demo correction","decisionDate":"2027-01-03"}}'
    Assert-True ($divestiture.item.status -eq 'Divested' -and $divestiture.data.divestitures[0].lot -eq 'LOT-004') 'Section 39A divesting requires and follows a vested lot'
    $divestedLot = @($divestiture.data.lots | Where-Object { $_.id -eq 'LOT-004' })[0]
    Assert-True ($divestedLot.status -eq 'Divested' -and $divestedLot.stage -eq 'Section 39A') 'Divesting updates the lot-level state after Section 44 vesting'
    $normalResult = Invoke-RestMethod -Uri "$baseUrl/api/workflow/s38/complete" -Method Post -WebSession $ministrySession -ContentType 'application/json' -Body '{"note":"Normal route vesting reference test-002"}'
    $normalVesting = @($normalResult.data.stages | Where-Object { $_.id -eq 's38' })[0]
    Assert-True ($normalVesting.status -eq 'complete') 'Normal route allows the Section 38 vesting step without Section 38A'

    $passwordSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $passwordSession -ContentType 'application/json' -Body "{`"role`":`"legal`",`"password`":`"$demoPassword`"}"
    $parallelPasswordSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $parallelPasswordSession -ContentType 'application/json' -Body "{`"role`":`"legal`",`"password`":`"$demoPassword`"}"
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/change-password" -Method Post -WebSession $passwordSession -ContentType 'application/json' -Body "{`"currentPassword`":`"incorrect`",`"newPassword`":`"Fresh-Demo-Password-2027!`"}" } 401 'Password change requires the correct current password'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/change-password" -Method Post -WebSession $passwordSession -ContentType 'application/json' -Body "{`"currentPassword`":`"$demoPassword`",`"newPassword`":`"short`"}" } 400 'Password change enforces the minimum password length'
    $oldToken = $passwordSession.Cookies.GetCookies([Uri]$baseUrl)['lais_session'].Value
    $stalePasswordSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $staleCookie = New-Object System.Net.Cookie('lais_session', $oldToken, '/', '127.0.0.1')
    $stalePasswordSession.Cookies.Add([Uri]$baseUrl, $staleCookie)
    $parallelOldToken = $parallelPasswordSession.Cookies.GetCookies([Uri]$baseUrl)['lais_session'].Value
    $parallelStaleSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $parallelStaleCookie = New-Object System.Net.Cookie('lais_session', $parallelOldToken, '/', '127.0.0.1')
    $parallelStaleSession.Cookies.Add([Uri]$baseUrl, $parallelStaleCookie)
    $changedPassword = 'Fresh-Demo-Password-2027!'
    $passwordChange = Invoke-RestMethod -Uri "$baseUrl/api/change-password" -Method Post -WebSession $passwordSession -ContentType 'application/json' -Body "{`"currentPassword`":`"$demoPassword`",`"newPassword`":`"$changedPassword`"}"
    $newToken = $passwordSession.Cookies.GetCookies([Uri]$baseUrl)['lais_session'].Value
    Assert-True ($newToken -ne $oldToken -and $passwordChange.message -like '*session was rotated*') 'Password change rotates the active session token'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $stalePasswordSession } 401 'Password change revokes the prior session token'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $parallelStaleSession } 401 'Password change revokes other active sessions for the account'
    Assert-True ((Invoke-RestMethod -Uri "$baseUrl/api/session" -Method Get -WebSession $passwordSession).user.role -eq 'legal') 'Rotated password-change session remains authenticated'
    $newPasswordLogin = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $null = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $newPasswordLogin -ContentType 'application/json' -Body "{`"role`":`"legal`",`"password`":`"$changedPassword`"}"
    Assert-True ((Invoke-RestMethod -Uri "$baseUrl/api/session" -Method Get -WebSession $newPasswordLogin).user.role -eq 'legal') 'Changed password is persisted and accepts a new login'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -ContentType 'application/json' -Body "{`"role`":`"legal`",`"password`":`"$demoPassword`"}" } 401 'Changed password no longer accepts the seed credential'
    $null = Invoke-RestMethod -Uri "$baseUrl/api/logout" -Method Post -WebSession $passwordSession -ContentType 'application/json' -Body '{}'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/session" -Method Get -WebSession $passwordSession } 401 'Logout revokes the rotated session'

    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users" -Method Get -WebSession $valuationSession } 403 'Non-Lands Division staff cannot list user accounts'
    $accountDirectory = Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users" -Method Get -WebSession $landsWorkflowSession
    $seedUsers = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'data\demo-users.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $currentStore = Get-Content -LiteralPath $storePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $claimantAccounts = @($accountDirectory.users | Where-Object { $_.accountType -eq 'Claimant' })
    $validAdminRoles = @($accountDirectory.roles | Where-Object { $_.id -and $_.label -and $_.id -ne 'public' })
    $accountDirectoryJson = ConvertTo-Json -InputObject $accountDirectory -Depth 10 -Compress
    Assert-True ($accountDirectory.users.Count -eq ($seedUsers.Count + $currentStore.claimants.Count) -and $claimantAccounts.Count -eq $currentStore.claimants.Count) 'Lands Division directory lists all staff and persisted claimant accounts'
    Assert-True ($validAdminRoles.Count -eq $seedUsers.Count) 'Account directory returns populated IDs and labels for every assignable staff role'
    Assert-True (-not $accountDirectoryJson.Contains('passwordHash') -and -not $accountDirectoryJson.Contains('salt') -and -not $accountDirectoryJson.Contains('000000000V')) 'Account directory omits password material and claimant NICs'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"name":"Weak User","email":"weak.user@demo.lais.local","role":"survey","password":"weak"}' } 400 'Staff creation enforces password strength'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"name":"Bad Role","email":"bad.role@demo.lais.local","role":"public","password":"Strong-Password-2027!"}' } 400 'Staff creation rejects claimant and unknown roles'
    $initialAdminPassword = 'Initial-Temp-Password-2027!'
    $newStaffBody = @{
        name = 'Test User'
        email = 'test.user@demo.lais.local'
        role = 'survey'
        password = $initialAdminPassword
        mustChangePassword = $true
    } | ConvertTo-Json -Compress
    $createdStaff = Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body $newStaffBody
    $managedUserId = $createdStaff.user.id
    $createdUserJson = ConvertTo-Json -InputObject $createdStaff -Depth 10 -Compress
    Assert-True ($createdStaff.user.accountType -eq 'Staff' -and $createdStaff.user.role -eq 'survey' -and $createdStaff.user.mustChangePassword -and -not $createdUserJson.Contains($initialAdminPassword) -and -not $createdUserJson.Contains('passwordHash')) 'Staff creation returns a safe account and requires first-login password change'
    $userStorePath = Join-Path $testRoot 'users.json'
    $userStoreRaw = Get-Content -LiteralPath $userStorePath -Raw -Encoding UTF8
    $createdStoredUser = @($userStoreRaw | ConvertFrom-Json | Where-Object { $_.id -eq $managedUserId })[0]
    Assert-True (-not $userStoreRaw.Contains($initialAdminPassword) -and -not [string]::IsNullOrWhiteSpace($createdStoredUser.passwordHash) -and $createdStoredUser.mustChangePassword) 'Created staff password persists only as a salted hash'
    $duplicateStaffBody = $newStaffBody | ConvertFrom-Json | ConvertTo-Json -Compress
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body $duplicateStaffBody } 409 'Staff creation rejects duplicate email addresses'
    for ($attempt = 0; $attempt -lt 5; $attempt++) {
        Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -ContentType 'application/json' -Body '{"email":"test.user@demo.lais.local","password":"Wrong-Password-2027!"}' } 401 "Created staff login failure $($attempt + 1) is rejected"
    }
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -ContentType 'application/json' -Body '{"email":"test.user@demo.lais.local","password":"Wrong-Password-2027!"}' } 429 'Created staff account lockout is enforced'
    $unlockedStaff = Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users/$managedUserId/unlock" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{}'
    Assert-True (-not $unlockedStaff.user.isLocked) 'Lands Division can clear a staff account lockout'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -ContentType 'application/json' -Body '{"email":"test.user@demo.lais.local","password":"Wrong-Password-2027!"}' } 401 'Unlock clears the 429 lockout state'
    $createdStaffSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $firstStaffLogin = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $createdStaffSession -ContentType 'application/json' -Body "{`"email`":`"test.user@demo.lais.local`",`"password`":`"$initialAdminPassword`"}"
    $staffLoginIdentity = Invoke-RestMethod -Uri "$baseUrl/api/session" -Method Get -WebSession $createdStaffSession
    Assert-True ($firstStaffLogin.user.mustChangePassword -and $staffLoginIdentity.user.mustChangePassword) 'New staff login is gated by the forced password-change flag'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $createdStaffSession } 403 'Forced-password accounts cannot access staff data before changing password'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/change-password" -Method Post -WebSession $createdStaffSession -ContentType 'application/json' -Body '{"newPassword":"weak"}' } 400 'Forced password change enforces password strength'
    $postCreatePassword = 'Fresh-Staff-Password-2028!'
    $forcedChange = Invoke-RestMethod -Uri "$baseUrl/api/change-password" -Method Post -WebSession $createdStaffSession -ContentType 'application/json' -Body "{`"newPassword`":`"$postCreatePassword`"}"
    Assert-True (-not $forcedChange.user.mustChangePassword -and (Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $createdStaffSession).user.role -eq 'survey') 'Forced password change clears the gate and restores authorized access'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -ContentType 'application/json' -Body "{`"email`":`"test.user@demo.lais.local`",`"password`":`"$initialAdminPassword`"}" } 401 'Initial password stops working after forced password change'
    $profileBody = @{ name = 'Kamal Perera'; email = 'kamal.perera@demo.lais.local'; role = 'valuation' } | ConvertTo-Json -Compress
    $profileUpdate = Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users/$managedUserId" -Method Patch -WebSession $landsWorkflowSession -ContentType 'application/json' -Body $profileBody
    Assert-True ($profileUpdate.user.name -eq 'Kamal Perera' -and $profileUpdate.user.email -eq 'kamal.perera@demo.lais.local' -and $profileUpdate.user.role -eq 'valuation') 'Lands Division can edit staff profile and assign an existing role'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $createdStaffSession } 401 'Profile and role changes revoke the account’s previous session'
    $updatedStaffSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $updatedLogin = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $updatedStaffSession -ContentType 'application/json' -Body "{`"email`":`"kamal.perera@demo.lais.local`",`"password`":`"$postCreatePassword`"}"
    Assert-True ($updatedLogin.user.role -eq 'valuation' -and $updatedLogin.user.name -eq 'Kamal Perera') 'Updated email and role authenticate the staff account'
    $deactivatedStaff = Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users/$managedUserId/status" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"status":"inactive"}'
    Assert-True ($deactivatedStaff.user.status -eq 'inactive') 'Lands Division can deactivate a staff account'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $updatedStaffSession } 401 'Deactivation revokes the account’s active session'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -ContentType 'application/json' -Body "{`"email`":`"kamal.perera@demo.lais.local`",`"password`":`"$postCreatePassword`"}" } 401 'Deactivated staff account cannot sign in'
    $reactivatedStaff = Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users/$managedUserId/status" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"status":"active"}'
    Assert-True ($reactivatedStaff.user.status -eq 'active') 'Lands Division can reactivate a staff account'
    $resetPassword = 'Reset-Staff-Password-2029!'
    $resetBody = @{ password = $resetPassword; mustChangePassword = $true } | ConvertTo-Json -Compress
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users/$managedUserId/reset-password" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"password":"weak"}' } 400 'Password reset enforces password strength'
    $resetResult = Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users/$managedUserId/reset-password" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body $resetBody
    $resetResultJson = ConvertTo-Json -InputObject $resetResult -Depth 10 -Compress
    Assert-True ($resetResult.user.mustChangePassword -and -not $resetResultJson.Contains($resetPassword) -and -not $resetResultJson.Contains('passwordHash')) 'Password reset can force a change without exposing the new password'
    $resetLoginSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $resetLogin = Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -WebSession $resetLoginSession -ContentType 'application/json' -Body "{`"email`":`"kamal.perera@demo.lais.local`",`"password`":`"$resetPassword`"}"
    Assert-True $resetLogin.user.mustChangePassword 'Reset password takes effect and requires a new password'
    $postResetPassword = 'Post-Reset-Password-2030!'
    $null = Invoke-RestMethod -Uri "$baseUrl/api/change-password" -Method Post -WebSession $resetLoginSession -ContentType 'application/json' -Body "{`"newPassword`":`"$postResetPassword`"}"
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/login" -Method Post -ContentType 'application/json' -Body "{`"email`":`"kamal.perera@demo.lais.local`",`"password`":`"$resetPassword`"}" } 401 'Reset temporary password stops working after forced change'
    $claimantAccountId = 'claimant-CLM-0001'
    $null = Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users/$claimantAccountId/status" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"status":"inactive"}'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/claimant-login" -Method Post -ContentType 'application/json' -Body '{"nic":"000000000V"}' } 401 'Deactivated claimant portal account cannot verify'
    Assert-Status { Invoke-RestMethod -Uri "$baseUrl/api/claimant-status" -Method Get -WebSession $publicSession } 401 'Deactivating a claimant portal account revokes its active status session'
    $null = Invoke-RestMethod -Uri "$baseUrl/api/user-admin/users/$claimantAccountId/status" -Method Post -WebSession $landsWorkflowSession -ContentType 'application/json' -Body '{"status":"active"}'
    Assert-True ((Invoke-RestMethod -Uri "$baseUrl/api/claimant-login" -Method Post -ContentType 'application/json' -Body '{"nic":"000000000V"}').mode -eq 'claimant-demo') 'Lands Division can restore claimant portal access'
    $securityAudit = (Invoke-RestMethod -Uri "$baseUrl/api/app-data" -Method Get -WebSession $landsWorkflowSession).data.audit | Where-Object { $_.type -eq 'security' }
    $expectedSecurityActions = @('Created staff account', 'Cleared staff sign-in lockout', 'Updated staff account profile and role', 'Set staff account inactive', 'Reset staff account password', 'Set claimant portal account inactive')
    $auditActions = @($securityAudit | ForEach-Object { $_.action })
    Assert-True (($expectedSecurityActions | Where-Object { $auditActions -notcontains $_ }).Count -eq 0 -and (@($securityAudit | Where-Object { $_.reference -eq $managedUserId }).Count -gt 0)) 'Account lifecycle operations append security audit events without passwords'

    Write-Host "`n$assertions integration checks passed."
} catch {
    if (Test-Path -LiteralPath $logPath) { Get-Content -LiteralPath $logPath -Tail 30 }
    if (Test-Path -LiteralPath $errorPath) { Get-Content -LiteralPath $errorPath -Tail 30 }
    Write-Error $_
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
