param(
    [int]$Port = 5080,
    [string]$DataDirectory = (Join-Path $PSScriptRoot '.data')
)

$ErrorActionPreference = 'Stop'
$dataFile = Join-Path $DataDirectory 'acquisitions.json'
$userFile = Join-Path $DataDirectory 'users.json'
$documentDirectory = Join-Path $DataDirectory 'documents'
$maximumRequestBytes = 8MB
$maximumDocumentBytes = 5MB
$seedFile = Join-Path $PSScriptRoot 'data\demo-data.json'
$seedUsersFile = Join-Path $PSScriptRoot 'data\demo-users.json'
$publicDirectory = Join-Path $PSScriptRoot 'public'
$roleDirectory = @(
    @{ id = 'acquisition-officer'; label = 'Acquisition Officer'; person = 'Amara Perera'; initials = 'AP' },
    @{ id = 'lands-division'; label = 'Lands Division'; person = 'Dinesh Jayawardena'; initials = 'DJ' },
    @{ id = 'highway-project'; label = 'Highway / Project'; person = 'Malith Fernando'; initials = 'MF' },
    @{ id = 'survey'; label = 'Survey'; person = 'Tharushi Silva'; initials = 'TS' },
    @{ id = 'valuation'; label = 'Valuation'; person = 'Nuwan Bandara'; initials = 'NB' },
    @{ id = 'line-ministry'; label = 'Line Ministry'; person = 'Ruwani Senanayake'; initials = 'RS' },
    @{ id = 'land-ministry'; label = 'Land Ministry'; person = 'Kavindu Dias'; initials = 'KD' },
    @{ id = 'legal'; label = 'Legal'; person = 'Ishara de Alwis'; initials = 'IA' },
    @{ id = 'accounts'; label = 'Accounts'; person = 'Sajith Wickrama'; initials = 'SW' }
)
$sessions = @{}
$loginFailures = @{}
$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://127.0.0.1:$Port/")

function Write-JsonResponse {
    param($Context, [int]$StatusCode, $Value)
    $json = ConvertTo-Json -InputObject $Value -Depth 20 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $Context.Response.StatusCode = $StatusCode
    $Context.Response.ContentType = 'application/json; charset=utf-8'
    $Context.Response.ContentLength64 = $bytes.Length
    $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $Context.Response.Close()
}

function Read-JsonBody {
    param($Request)
    $reader = [System.IO.StreamReader]::new($Request.InputStream, $Request.ContentEncoding)
    try { return $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
}

function Get-SessionUser {
    param($Request)
    $cookie = $Request.Cookies['lais_session']
    if ($null -eq $cookie) { return $null }
    if (-not $sessions.ContainsKey($cookie.Value)) { return $null }
    $session = $sessions[$cookie.Value]
    if ($session.expiresAt -le (Get-Date)) {
        $sessions.Remove($cookie.Value)
        return $null
    }
    if ($session.user.role -eq 'public') {
        $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $claimant = @($store.claimants | Where-Object { $_.id -eq $session.user.claimantId } | Select-Object -First 1)
        if ($claimant.Count -eq 0 -or $claimant[0].portalActive -eq $false) {
            $sessions.Remove($cookie.Value)
            return $null
        }
        return $session.user
    }
    $account = @(Read-UserStore | Where-Object { $_.id -eq $session.user.id } | Select-Object -First 1)
    if ($account.Count -eq 0 -or [string]$account[0].status -ne 'active') {
        $sessions.Remove($cookie.Value)
        return $null
    }
    $identity = @($roleDirectory | Where-Object { $_.id -eq $account[0].role } | Select-Object -First 1)
    if ($identity.Count -eq 0) {
        $sessions.Remove($cookie.Value)
        return $null
    }
    $session.user.email = [string]$account[0].email
    $session.user.role = [string]$account[0].role
    $session.user.roleLabel = $identity[0].label
    $session.user.name = [string]$account[0].name
    $session.user.initials = [string]$account[0].initials
    $session.user.mustChangePassword = [bool]$account[0].mustChangePassword
    return $session.user
}

function Save-Store {
    param($Store)
    $json = ConvertTo-Json -InputObject $Store -Depth 20
    $temporary = "$dataFile.tmp"
    [System.IO.File]::WriteAllText($temporary, $json, [System.Text.Encoding]::UTF8)
    Move-Item -LiteralPath $temporary -Destination $dataFile -Force
}

function Read-UserStore {
    $users = Get-Content -LiteralPath $userFile -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($account in $users) { $account }
}

function Save-UserStore {
    param($Users)
    $json = ConvertTo-Json -InputObject $Users -Depth 10
    $temporary = "$userFile.tmp"
    [System.IO.File]::WriteAllText($temporary, $json, [System.Text.Encoding]::UTF8)
    Move-Item -LiteralPath $temporary -Destination $userFile -Force
}

function Initialize-UserStore {
    $users = @(Read-UserStore)
    $changed = $false
    foreach ($account in $users) {
        if ($null -eq $account.PSObject.Properties['status']) { $account | Add-Member -NotePropertyName status -NotePropertyValue 'active'; $changed = $true }
        if ($null -eq $account.PSObject.Properties['mustChangePassword']) { $account | Add-Member -NotePropertyName mustChangePassword -NotePropertyValue $false; $changed = $true }
        if ($null -eq $account.PSObject.Properties['lastLoginAt']) { $account | Add-Member -NotePropertyName lastLoginAt -NotePropertyValue $null; $changed = $true }
        if ($null -eq $account.PSObject.Properties['createdAt']) { $account | Add-Member -NotePropertyName createdAt -NotePropertyValue $null; $changed = $true }
        if ($null -eq $account.PSObject.Properties['updatedAt']) { $account | Add-Member -NotePropertyName updatedAt -NotePropertyValue $null; $changed = $true }
    }
    if ($changed) { Save-UserStore $users }
}

function New-PasswordHash {
    param([string]$Password)
    $salt = New-Object byte[] 16
    $random = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $random.GetBytes($salt) } finally { $random.Dispose() }
    $iterations = 160000
    $derive = [System.Security.Cryptography.Rfc2898DeriveBytes]::new($Password, $salt, $iterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    try { $hash = $derive.GetBytes(32) } finally { $derive.Dispose() }
    return @{ salt = [Convert]::ToBase64String($salt); passwordHash = [Convert]::ToBase64String($hash); iterations = $iterations }
}

function Test-Password {
    param([string]$Password, $Account)
    $salt = [Convert]::FromBase64String([string]$Account.salt)
    $expected = [Convert]::FromBase64String([string]$Account.passwordHash)
    if ($expected.Length -ne 32) { return $false }
    $derive = [System.Security.Cryptography.Rfc2898DeriveBytes]::new($Password, $salt, [int]$Account.iterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    try { $actual = $derive.GetBytes($expected.Length) } finally { $derive.Dispose() }
    $difference = 0
    for ($index = 0; $index -lt $expected.Length; $index++) { $difference = $difference -bor ($actual[$index] -bxor $expected[$index]) }
    return $difference -eq 0
}

function Test-StrongPassword {
    param([string]$Password)
    if ($Password.Length -lt 12 -or $Password.Length -gt 128) { return $false }
    return [regex]::IsMatch($Password, '[a-z]') -and
        [regex]::IsMatch($Password, '[A-Z]') -and
        [regex]::IsMatch($Password, '\d') -and
        [regex]::IsMatch($Password, '[^A-Za-z0-9]')
}

function Get-NameInitials {
    param([string]$Name)
    return (@($Name.Trim() -split '\s+' | Select-Object -First 2 | ForEach-Object { $_.Substring(0, 1).ToUpperInvariant() }) -join '')
}

function Get-AccountLockout {
    param($Account)
    $now = Get-Date
    foreach ($key in @($loginFailures.Keys)) {
        $identityMatch = $key.EndsWith("|$([string]$Account.email)", [System.StringComparison]::OrdinalIgnoreCase) -or
            $key.EndsWith("|$([string]$Account.id)", [System.StringComparison]::OrdinalIgnoreCase)
        if ($identityMatch -and $loginFailures[$key].lockedUntil -gt $now) {
            return @{ isLocked = $true; lockedUntil = $loginFailures[$key].lockedUntil.ToString('o') }
        }
    }
    return @{ isLocked = $false; lockedUntil = $null }
}

function Clear-AccountLockouts {
    param($Account)
    foreach ($key in @($loginFailures.Keys)) {
        if ($key.EndsWith("|$([string]$Account.email)", [System.StringComparison]::OrdinalIgnoreCase) -or
            $key.EndsWith("|$([string]$Account.id)", [System.StringComparison]::OrdinalIgnoreCase)) {
            $loginFailures.Remove($key)
        }
    }
}

function Revoke-AccountSessions {
    param([string]$AccountId, [string]$PreserveToken = '')
    foreach ($token in @($sessions.Keys)) {
        if ($token -ne $PreserveToken -and $sessions[$token].user.id -eq $AccountId) { $sessions.Remove($token) }
    }
}

function Get-SafeStaffAccount {
    param($Account)
    $identity = @($roleDirectory | Where-Object { $_.id -eq $Account.role } | Select-Object -First 1)
    $lockout = Get-AccountLockout $Account
    return @{
        id = [string]$Account.id
        accountType = 'Staff'
        name = [string]$Account.name
        email = [string]$Account.email
        initials = [string]$Account.initials
        role = [string]$Account.role
        roleLabel = if ($identity.Count -gt 0) { [string]$identity[0].label } else { [string]$Account.role }
        status = [string]$Account.status
        mustChangePassword = [bool]$Account.mustChangePassword
        isLocked = $lockout.isLocked
        lockedUntil = $lockout.lockedUntil
        lastLoginAt = $Account.lastLoginAt
        createdAt = $Account.createdAt
        updatedAt = $Account.updatedAt
    }
}

function Add-SecurityAudit {
    param($Actor, [string]$Action, [string]$Reference)
    $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
    Add-AuditEvent $store "$($Actor.name) ($($Actor.roleLabel))" $Action $Reference 'security'
    Save-Store $store
}

function Set-SessionCookie {
    param($Context, [string]$Token)
    $cookie = "lais_session=$Token; Path=/; HttpOnly; SameSite=Strict; Max-Age=28800"
    if ($Context.Request.IsSecureConnection) { $cookie += '; Secure' }
    $Context.Response.Headers.Add('Set-Cookie', $cookie)
}

function Get-NextStage {
    param($Store)
    foreach ($stage in $Store.stages) {
        if ($stage.branch -eq 'expedited' -and $Store.project.route -ne 'expedited') { continue }
        if ($stage.status -eq 'in_progress') { return $stage }
        if ($stage.status -eq 'pending') { return $stage }
    }
    return $null
}

function Add-AuditEvent {
    param($Store, $Actor, $Action, $Reference, $Type)
    $Store.audit = @(@{
        at = (Get-Date).ToString('o')
        actor = $Actor
        action = $Action
        reference = $Reference
        type = $Type
    }) + @($Store.audit)
}

function Get-RedactedStore {
    param($Store)
    $copy = ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $Store -Depth 20)
    $copy.claimants = @($copy.claimants | Select-Object id, name, lot, claim, status, language, nominee, documents, updated)
    return $copy
}

function Get-FieldValue {
    param($Values, [string]$Name)
    if ($null -eq $Values) { return $null }
    $property = $Values.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Add-StoreRecord {
    param($Store, [string]$Collection, $Record)
    if ($null -eq $Store.$Collection) { $Store.$Collection = @() }
    $Store.$Collection = @($Record) + @($Store.$Collection)
}

function Get-LotStageOrder {
    param([string]$Stage)
    if ($Stage -eq 'Tracing') { return 10 }
    if ($Stage -eq 'Valuation') { return 160 }
    if ($Stage -eq 'Retention') { return 460 }
    $section = [regex]::Match($Stage, '^Section\s+(\d+)(A)?$')
    if (-not $section.Success) { return 0 }
    $order = [int]$section.Groups[1].Value * 10
    if ($section.Groups[2].Value -eq 'A') { $order++ }
    return $order
}

function Set-LotWorkflowState {
    param($Store, [string]$Lot, [string]$Status, [string]$Stage, [int]$Order)
    if ([string]::IsNullOrWhiteSpace($Lot)) { return }
    $record = @($Store.lots | Where-Object { $_.id -eq $Lot } | Select-Object -First 1)
    if ($record.Count -eq 0 -or $Order -lt (Get-LotStageOrder ([string]$record[0].stage))) { return }
    $record[0].status = $Status
    $record[0].stage = $Stage
    $record[0] | Add-Member -NotePropertyName updatedAt -NotePropertyValue (Get-Date).ToString('o') -Force
}

function Test-WorkItemExists {
    param($Store, [string]$AreaId, [string]$Action, [string]$Lot)
    foreach ($item in @($Store.workItems)) {
        if ($item.areaId -eq $AreaId -and ($item.status -match '^(Approved|Awarded|Paid|Deposited|Possession recorded|Vested|Resolved|Complete)$') -and ($item.fields.lot -eq $Lot -or [string]::IsNullOrWhiteSpace($Lot))) {
            if ([string]::IsNullOrWhiteSpace($Action) -or $item.action -eq $Action) { return $true }
        }
    }
    return $false
}

function Add-IntegrationEvent {
    param($Store, $User, [string]$Provider, [string]$Reference, [string]$Message)
    if ($null -eq $Store.integrationEvents) { $Store.integrationEvents = @() }
    $event = @{
        id = 'INT-' + [Guid]::NewGuid().ToString('N').Substring(0, 8).ToUpperInvariant()
        provider = $Provider
        reference = $Reference
        status = 'Simulated'
        message = $Message
        actor = $User.roleLabel
        at = (Get-Date).ToString('o')
        externalCallMade = $false
    }
    $Store.integrationEvents = @($event) + @($Store.integrationEvents)
    return $event
}

function Get-WorkItemStatus {
    param([string]$Action)
    switch ($Action) {
        'validate' { return 'Validated' }
        'approve' { return 'Approved' }
        'schedule' { return 'Scheduled' }
        'award' { return 'Awarded' }
        'appeal' { return 'Open' }
        'resolve' { return 'Resolved' }
        'deposit' { return 'Deposited' }
        'pay' { return 'Paid' }
        'take-possession' { return 'Possession recorded' }
        'vest' { return 'Vested' }
        'divest' { return 'Divested' }
        'swap' { return 'Assigned' }
        'retain' { return 'Retained' }
        'release' { return 'Released' }
        'report' { return 'Generated' }
        'simulate' { return 'Simulated' }
        'close' { return 'Complete' }
        default { return 'Recorded' }
    }
}

function Serve-StaticFile {
    param($Context, $Path)
    if ($Path -eq '/') { $Path = '/index.html' }
    $relative = [Uri]::UnescapeDataString($Path.TrimStart('/')).Replace('/', '\')
    $fullPath = [System.IO.Path]::GetFullPath((Join-Path $publicDirectory $relative))
    $publicRoot = [System.IO.Path]::GetFullPath($publicDirectory).TrimEnd([char[]]@('\', '/')) + [System.IO.Path]::DirectorySeparatorChar
    if (-not $fullPath.StartsWith($publicRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        Write-JsonResponse $Context 404 @{ error = 'Not found' }
        return
    }
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        Write-JsonResponse $Context 404 @{ error = 'Not found' }
        return
    }
    $contentType = switch ([System.IO.Path]::GetExtension($fullPath).ToLowerInvariant()) {
        '.html' { 'text/html; charset=utf-8' }
        '.css' { 'text/css; charset=utf-8' }
        '.js' { 'text/javascript; charset=utf-8' }
        default { 'application/octet-stream' }
    }
    $bytes = [System.IO.File]::ReadAllBytes($fullPath)
    $Context.Response.StatusCode = 200
    $Context.Response.ContentType = $contentType
    $Context.Response.ContentLength64 = $bytes.Length
    $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $Context.Response.Close()
}

if (-not (Test-Path -LiteralPath $DataDirectory)) {
    New-Item -ItemType Directory -Path $DataDirectory | Out-Null
}
if (-not (Test-Path -LiteralPath $documentDirectory)) {
    New-Item -ItemType Directory -Path $documentDirectory | Out-Null
}
if (-not (Test-Path -LiteralPath $dataFile)) {
    Copy-Item -LiteralPath $seedFile -Destination $dataFile
}
if (-not (Test-Path -LiteralPath $userFile)) {
    Copy-Item -LiteralPath $seedUsersFile -Destination $userFile
}
Initialize-UserStore

$listener.Start()
Write-Host "LAIS.RDA demo server listening at http://127.0.0.1:$Port"
Write-Host 'Demo mode only — do not expose this server to a network.'

try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        $request = $context.Request
        $path = $request.Url.AbsolutePath
        $method = $request.HttpMethod
        $user = Get-SessionUser $request
        $context.Response.Headers['X-Content-Type-Options'] = 'nosniff'
        $context.Response.Headers['X-Frame-Options'] = 'DENY'
        $context.Response.Headers['Referrer-Policy'] = 'same-origin'
        $context.Response.Headers['Content-Security-Policy'] = "default-src 'self'; style-src 'self' 'unsafe-inline'; script-src 'self'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'"

        try {
            if ($method -eq 'POST' -and $request.ContentLength64 -gt $maximumRequestBytes) {
                Write-JsonResponse $context 413 @{ error = 'Request exceeds the 8 MiB demo limit.' }
                continue
            }
            if ($path -eq '/api/session' -and $method -eq 'GET') {
                if ($null -eq $user) { Write-JsonResponse $context 401 @{ error = 'Sign in required' } }
                else { Write-JsonResponse $context 200 @{ user = $user } }
                continue
            }
            if ($path -eq '/api/login' -and $method -eq 'POST') {
                $body = Read-JsonBody $request
                $password = [string]$body.password
                $email = ([string]$body.email).Trim().ToLowerInvariant()
                $requestedRole = [string]$body.role
                $users = @(Read-UserStore)
                if (-not [string]::IsNullOrWhiteSpace($email)) {
                    $account = @($users | Where-Object { ([string]$_.email).ToLowerInvariant() -eq $email } | Select-Object -First 1)
                } else {
                    $account = @($users | Where-Object { $_.role -eq $requestedRole } | Select-Object -First 1)
                }
                $loginIdentity = if (-not [string]::IsNullOrWhiteSpace($email)) { $email } elseif ($account.Count -gt 0) { [string]$account[0].id } else { "role:$requestedRole" }
                $failureKey = "$($request.RemoteEndPoint.Address)|$loginIdentity"
                $failure = $loginFailures[$failureKey]
                if ($null -ne $failure -and $failure.lockedUntil -gt (Get-Date)) {
                    Write-JsonResponse $context 429 @{ error = 'Too many unsuccessful sign-in attempts. Try again in five minutes.' }; continue
                }
                $accountToVerify = if ($account.Count -gt 0) { $account[0] } else { $users[0] }
                $passwordValid = -not [string]::IsNullOrEmpty($password) -and (Test-Password $password $accountToVerify)
                if ($account.Count -eq 0 -or [string]$account[0].status -ne 'active' -or -not $passwordValid) {
                    $failures = if ($null -eq $failure) { 1 } else { [int]$failure.count + 1 }
                    $lockedUntil = if ($failures -ge 5) { (Get-Date).AddMinutes(5) } else { [datetime]::MinValue }
                    $loginFailures[$failureKey] = @{ count = $failures; lockedUntil = $lockedUntil }
                    Write-JsonResponse $context 401 @{ error = 'Invalid role / username or password.' }; continue
                }
                $loginFailures.Remove($failureKey)
                $account[0].lastLoginAt = (Get-Date).ToString('o')
                Save-UserStore $users
                $token = [Guid]::NewGuid().ToString('N')
                $identity = @($roleDirectory | Where-Object { $_.id -eq $account[0].role } | Select-Object -First 1)[0]
                $sessionUser = @{ id = $account[0].id; email = $account[0].email; role = $account[0].role; roleLabel = $identity.label; name = $account[0].name; initials = $account[0].initials; mustChangePassword = [bool]$account[0].mustChangePassword }
                $sessions[$token] = @{ user = $sessionUser; expiresAt = (Get-Date).AddHours(8) }
                Set-SessionCookie $context $token
                Write-JsonResponse $context 200 @{ user = $sessionUser; mode = 'demo' }
                continue
            }
            if ($path -eq '/api/claimant-login' -and $method -eq 'POST') {
                $body = Read-JsonBody $request
                $nic = ([string]$body.nic).Trim().ToUpperInvariant()
                if ($nic -notmatch '^\d{9}[VX]$|^\d{12}$') { Write-JsonResponse $context 400 @{ error = 'Enter a valid NIC format.' }; continue }
                $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
                $claimant = @($store.claimants | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_.nic) -and $_.nic.ToUpperInvariant() -eq $nic } | Select-Object -First 1)
                if ($claimant.Count -eq 0 -or $claimant[0].portalActive -eq $false) { Write-JsonResponse $context 401 @{ error = 'The claimant credentials could not be verified.' }; continue }
                if ($null -eq $claimant[0].PSObject.Properties['lastLoginAt']) { $claimant[0] | Add-Member -NotePropertyName lastLoginAt -NotePropertyValue $null }
                $claimant[0].lastLoginAt = (Get-Date).ToString('o')
                Save-Store $store
                $token = [Guid]::NewGuid().ToString('N')
                $sessionUser = @{ id = $claimant[0].id; role = 'public'; roleLabel = 'Claimant'; name = 'Verified claimant'; initials = 'CL'; claimantId = $claimant[0].id }
                $sessions[$token] = @{ user = $sessionUser; expiresAt = (Get-Date).AddHours(8) }
                Set-SessionCookie $context $token
                Write-JsonResponse $context 200 @{ user = $sessionUser; mode = 'claimant-demo' }
                continue
            }
            if ($path -eq '/api/logout' -and $method -eq 'POST') {
                $cookie = $request.Cookies['lais_session']
                if ($null -ne $cookie) { $sessions.Remove($cookie.Value) }
                $context.Response.Headers.Add('Set-Cookie', 'lais_session=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT')
                Write-JsonResponse $context 200 @{ ok = $true }
                continue
            }
            if ($path -eq '/api/claimant-status' -and $method -eq 'GET') {
                if ($null -eq $user -or $user.role -ne 'public') { Write-JsonResponse $context 401 @{ error = 'Verify claimant identity to view a claim.' }; continue }
                $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
                $claimant = @($store.claimants | Where-Object { $_.id -eq $user.claimantId } | Select-Object -First 1)
                if ($claimant.Count -eq 0) { Write-JsonResponse $context 404 @{ error = 'The verified claimant record is no longer available.' }; continue }
                Write-JsonResponse $context 200 @{
                    claimReference = $claimant[0].id
                    claimantName = $claimant[0].name
                    status = $claimant[0].status
                    lotReference = $claimant[0].lot
                    preferredLanguage = $claimant[0].language
                    lastUpdated = $claimant[0].updated
                    message = 'This authenticated demo view is limited to your claim status. Identity documents, contact details, bank information and compensation amounts are not displayed.'
                }
                continue
            }
            if ($path -like '/api/*') {
                if ($null -eq $user) { Write-JsonResponse $context 401 @{ error = 'Sign in required' }; continue }
                if ($user.role -eq 'public') { Write-JsonResponse $context 403 @{ error = 'Public claimant access is limited to the status lookup.' }; continue }
                if ($user.mustChangePassword -and $path -notin @('/api/session', '/api/change-password', '/api/logout')) {
                    Write-JsonResponse $context 403 @{ error = 'Change your temporary password before continuing.' }; continue
                }
                if ($path -match '^/api/documents/(DOC-[A-F0-9]{32})/download$' -and $method -eq 'GET') {
                    if (@('acquisition-officer', 'lands-division', 'legal') -notcontains $user.role) {
                        Write-JsonResponse $context 403 @{ error = 'This role cannot download claimant evidence.' }; continue
                    }
                    $documentId = $Matches[1]
                    $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
                    $document = @($store.documentRecords | Where-Object { $_.id -eq $documentId -and $_.metadataOnly -eq $false } | Select-Object -First 1)
                    if ($document.Count -eq 0) { Write-JsonResponse $context 404 @{ error = 'Uploaded document not found.' }; continue }
                    $extension = [System.IO.Path]::GetExtension([string]$document[0].fileName).ToLowerInvariant()
                    if (@('.pdf', '.png', '.jpg', '.jpeg', '.txt') -notcontains $extension) {
                        Write-JsonResponse $context 404 @{ error = 'Uploaded document not found.' }; continue
                    }
                    $storedDocument = Join-Path $documentDirectory ($documentId + $extension)
                    if (-not (Test-Path -LiteralPath $storedDocument -PathType Leaf)) {
                        Write-JsonResponse $context 404 @{ error = 'Uploaded document content is unavailable.' }; continue
                    }
                    $bytes = [System.IO.File]::ReadAllBytes($storedDocument)
                    $safeName = [Uri]::EscapeDataString([System.IO.Path]::GetFileName([string]$document[0].fileName))
                    $context.Response.StatusCode = 200
                    $context.Response.ContentType = [string]$document[0].contentType
                    $context.Response.Headers.Add('Content-Disposition', "attachment; filename*=UTF-8''$safeName")
                    $context.Response.ContentLength64 = $bytes.Length
                    $context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
                    $context.Response.Close()
                    continue
                }
                if ($path -eq '/api/app-data' -and $method -eq 'GET') {
                    $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
                    Write-JsonResponse $context 200 @{ user = $user; roles = $roleDirectory; data = (Get-RedactedStore $store) }
                    continue
                }
                if ($path -eq '/api/user-admin/users' -and $method -eq 'GET') {
                    if ($user.role -ne 'lands-division') { Write-JsonResponse $context 403 @{ error = 'Only Lands Division may administer demo accounts.' }; continue }
                    $staffUsers = @(Read-UserStore)
                    $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
                    $managedUsers = @()
                    foreach ($account in $staffUsers) { $managedUsers += ,(Get-SafeStaffAccount $account) }
                    foreach ($claimant in @($store.claimants)) {
                        $portalActive = $null -eq $claimant.PSObject.Properties['portalActive'] -or $claimant.portalActive -ne $false
                        $managedUsers += ,@{
                            id = "claimant-$($claimant.id)"
                            claimantReference = [string]$claimant.id
                            accountType = 'Claimant'
                            name = [string]$claimant.name
                            email = ''
                            initials = ''
                            role = 'public'
                            roleLabel = 'Claimant'
                            status = if ($portalActive) { 'active' } else { 'inactive' }
                            mustChangePassword = $false
                            isLocked = $false
                            lockedUntil = $null
                            lastLoginAt = $claimant.lastLoginAt
                            createdAt = $claimant.createdAt
                            updatedAt = $claimant.updated
                        }
                    }
                    $adminRoles = @($roleDirectory | ForEach-Object { @{ id = [string]$_.id; label = [string]$_.label } })
                    Write-JsonResponse $context 200 @{ users = $managedUsers; roles = $adminRoles }
                    continue
                }
                if ($path -eq '/api/user-admin/users' -and $method -eq 'POST') {
                    if ($user.role -ne 'lands-division') { Write-JsonResponse $context 403 @{ error = 'Only Lands Division may administer demo accounts.' }; continue }
                    $body = Read-JsonBody $request
                    $name = ([string]$body.name).Trim()
                    $email = ([string]$body.email).Trim().ToLowerInvariant()
                    $role = [string]$body.role
                    $password = [string]$body.password
                    if ($name.Length -lt 2 -or $name.Length -gt 80 -or $name -match '[\r\n]') {
                        Write-JsonResponse $context 400 @{ error = 'Name must be 2–80 characters on one line.' }; continue
                    }
                    if ($email.Length -gt 254 -or $email -notmatch '^[^@\s]{1,64}@[^@\s.]+(?:\.[^@\s.]+)+$') {
                        Write-JsonResponse $context 400 @{ error = 'Enter a valid email address.' }; continue
                    }
                    if (@($roleDirectory.id) -notcontains $role) { Write-JsonResponse $context 400 @{ error = 'Select one of the existing staff roles.' }; continue }
                    if (-not (Test-StrongPassword $password)) { Write-JsonResponse $context 400 @{ error = 'Use 12–128 characters with uppercase, lowercase, a number, and a symbol.' }; continue }
                    $staffUsers = @(Read-UserStore)
                    if (@($staffUsers | Where-Object { ([string]$_.email).ToLowerInvariant() -eq $email }).Count -gt 0) {
                        Write-JsonResponse $context 409 @{ error = 'A staff account already uses that email address.' }; continue
                    }
                    $passwordHash = New-PasswordHash $password
                    $now = (Get-Date).ToString('o')
                    $account = @{
                        id = 'user-' + [Guid]::NewGuid().ToString('N').ToUpperInvariant()
                        email = $email
                        role = $role
                        name = $name
                        initials = (Get-NameInitials $name)
                        salt = $passwordHash.salt
                        passwordHash = $passwordHash.passwordHash
                        iterations = $passwordHash.iterations
                        status = 'active'
                        mustChangePassword = [bool]$body.mustChangePassword
                        lastLoginAt = $null
                        createdAt = $now
                        updatedAt = $now
                    }
                    Save-UserStore (@($staffUsers) + @($account))
                    Add-SecurityAudit $user 'Created staff account' $account.id
                    Write-JsonResponse $context 201 @{ user = (Get-SafeStaffAccount $account); message = 'Staff account created. The password was hashed before storage.' }
                    continue
                }
                if ($path -match '^/api/user-admin/users/([^/]+)(?:/(status|unlock|reset-password))?$') {
                    if ($user.role -ne 'lands-division') { Write-JsonResponse $context 403 @{ error = 'Only Lands Division may administer demo accounts.' }; continue }
                    $targetId = [string]$Matches[1]
                    $operation = [string]$Matches[2]
                    if ([string]::IsNullOrWhiteSpace($operation) -and $method -eq 'PATCH') {
                        if ($targetId -like 'claimant-*') { Write-JsonResponse $context 400 @{ error = 'Claimant profile and role changes are not supported from user administration.' }; continue }
                        $body = Read-JsonBody $request
                        $staffUsers = @(Read-UserStore)
                        $target = @($staffUsers | Where-Object { $_.id -eq $targetId } | Select-Object -First 1)
                        if ($target.Count -eq 0) { Write-JsonResponse $context 404 @{ error = 'Staff account not found.' }; continue }
                        $name = ([string]$body.name).Trim()
                        $email = ([string]$body.email).Trim().ToLowerInvariant()
                        $role = [string]$body.role
                        if ($name.Length -lt 2 -or $name.Length -gt 80 -or $name -match '[\r\n]') {
                            Write-JsonResponse $context 400 @{ error = 'Name must be 2–80 characters on one line.' }; continue
                        }
                        if ($email.Length -gt 254 -or $email -notmatch '^[^@\s]{1,64}@[^@\s.]+(?:\.[^@\s.]+)+$') {
                            Write-JsonResponse $context 400 @{ error = 'Enter a valid email address.' }; continue
                        }
                        if (@($roleDirectory.id) -notcontains $role) { Write-JsonResponse $context 400 @{ error = 'Select one of the existing staff roles.' }; continue }
                        if (@($staffUsers | Where-Object { $_.id -ne $targetId -and ([string]$_.email).ToLowerInvariant() -eq $email }).Count -gt 0) {
                            Write-JsonResponse $context 409 @{ error = 'A staff account already uses that email address.' }; continue
                        }
                        if ($target[0].role -eq 'lands-division' -and $role -ne 'lands-division' -and @($staffUsers | Where-Object { $_.id -ne $targetId -and $_.role -eq 'lands-division' -and $_.status -eq 'active' }).Count -eq 0) {
                            Write-JsonResponse $context 409 @{ error = 'At least one active Lands Division administrator must remain.' }; continue
                        }
                        if ($targetId -eq $user.id -and $role -ne 'lands-division') {
                            Write-JsonResponse $context 409 @{ error = 'You cannot remove your own Lands Division access.' }; continue
                        }
                        Clear-AccountLockouts $target[0]
                        $target[0].name = $name
                        $target[0].email = $email
                        $target[0].role = $role
                        $target[0].initials = (Get-NameInitials $name)
                        $target[0].updatedAt = (Get-Date).ToString('o')
                        Save-UserStore $staffUsers
                        $cookie = $request.Cookies['lais_session']
                        $preserveToken = if ($targetId -eq $user.id -and $null -ne $cookie) { [string]$cookie.Value } else { '' }
                        Revoke-AccountSessions $targetId $preserveToken
                        Add-SecurityAudit $user 'Updated staff account profile and role' $targetId
                        Write-JsonResponse $context 200 @{ user = (Get-SafeStaffAccount $target[0]); message = 'Staff account updated. Other active sessions were revoked.' }
                        continue
                    }
                    if ($operation -eq 'status' -and $method -eq 'POST') {
                        $body = Read-JsonBody $request
                        $requestedStatus = [string]$body.status
                        if (@('active', 'inactive') -notcontains $requestedStatus) { Write-JsonResponse $context 400 @{ error = 'Status must be active or inactive.' }; continue }
                        if ($targetId -like 'claimant-*') {
                            $claimantId = $targetId.Substring('claimant-'.Length)
                            $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
                            $claimant = @($store.claimants | Where-Object { $_.id -eq $claimantId } | Select-Object -First 1)
                            if ($claimant.Count -eq 0) { Write-JsonResponse $context 404 @{ error = 'Claimant account not found.' }; continue }
                            if ($null -eq $claimant[0].PSObject.Properties['portalActive']) { $claimant[0] | Add-Member -NotePropertyName portalActive -NotePropertyValue $true }
                            $claimant[0].portalActive = $requestedStatus -eq 'active'
                            $claimant[0].updated = (Get-Date).ToString('o')
                            Save-Store $store
                            Add-SecurityAudit $user "Set claimant portal account $requestedStatus" $claimantId
                            Write-JsonResponse $context 200 @{ message = "Claimant portal account set to $requestedStatus." }
                            continue
                        }
                        $staffUsers = @(Read-UserStore)
                        $target = @($staffUsers | Where-Object { $_.id -eq $targetId } | Select-Object -First 1)
                        if ($target.Count -eq 0) { Write-JsonResponse $context 404 @{ error = 'Staff account not found.' }; continue }
                        if ($targetId -eq $user.id -and $requestedStatus -eq 'inactive') { Write-JsonResponse $context 409 @{ error = 'You cannot deactivate your own Lands Division account.' }; continue }
                        if ($target[0].role -eq 'lands-division' -and $requestedStatus -eq 'inactive' -and @($staffUsers | Where-Object { $_.id -ne $targetId -and $_.role -eq 'lands-division' -and $_.status -eq 'active' }).Count -eq 0) {
                            Write-JsonResponse $context 409 @{ error = 'At least one active Lands Division administrator must remain.' }; continue
                        }
                        $target[0].status = $requestedStatus
                        $target[0].updatedAt = (Get-Date).ToString('o')
                        Save-UserStore $staffUsers
                        if ($requestedStatus -eq 'inactive') { Revoke-AccountSessions $targetId }
                        Add-SecurityAudit $user "Set staff account $requestedStatus" $targetId
                        Write-JsonResponse $context 200 @{ user = (Get-SafeStaffAccount $target[0]); message = "Staff account set to $requestedStatus." }
                        continue
                    }
                    if ($operation -eq 'unlock' -and $method -eq 'POST') {
                        if ($targetId -like 'claimant-*') { Write-JsonResponse $context 400 @{ error = 'Claimant portal accounts do not use staff password lockouts.' }; continue }
                        $staffUsers = @(Read-UserStore)
                        $target = @($staffUsers | Where-Object { $_.id -eq $targetId } | Select-Object -First 1)
                        if ($target.Count -eq 0) { Write-JsonResponse $context 404 @{ error = 'Staff account not found.' }; continue }
                        Clear-AccountLockouts $target[0]
                        Add-SecurityAudit $user 'Cleared staff sign-in lockout' $targetId
                        Write-JsonResponse $context 200 @{ user = (Get-SafeStaffAccount $target[0]); message = 'Account sign-in lockout cleared.' }
                        continue
                    }
                    if ($operation -eq 'reset-password' -and $method -eq 'POST') {
                        if ($targetId -like 'claimant-*') { Write-JsonResponse $context 400 @{ error = 'Claimant portal accounts authenticate with demo NIC verification and have no staff password.' }; continue }
                        $body = Read-JsonBody $request
                        $password = [string]$body.password
                        if (-not (Test-StrongPassword $password)) { Write-JsonResponse $context 400 @{ error = 'Use 12–128 characters with uppercase, lowercase, a number, and a symbol.' }; continue }
                        $staffUsers = @(Read-UserStore)
                        $target = @($staffUsers | Where-Object { $_.id -eq $targetId } | Select-Object -First 1)
                        if ($target.Count -eq 0) { Write-JsonResponse $context 404 @{ error = 'Staff account not found.' }; continue }
                        if ($targetId -eq $user.id) { Write-JsonResponse $context 409 @{ error = 'Use Change password for your own account.' }; continue }
                        $passwordHash = New-PasswordHash $password
                        $target[0].salt = $passwordHash.salt
                        $target[0].passwordHash = $passwordHash.passwordHash
                        $target[0].iterations = $passwordHash.iterations
                        $target[0].mustChangePassword = if ($null -eq $body.PSObject.Properties['mustChangePassword']) { $true } else { [bool]$body.mustChangePassword }
                        $target[0].updatedAt = (Get-Date).ToString('o')
                        Save-UserStore $staffUsers
                        Clear-AccountLockouts $target[0]
                        Revoke-AccountSessions $targetId
                        Add-SecurityAudit $user 'Reset staff account password' $targetId
                        Write-JsonResponse $context 200 @{ user = (Get-SafeStaffAccount $target[0]); message = 'Password reset. The password was hashed and is not returned or logged.' }
                        continue
                    }
                    Write-JsonResponse $context 405 @{ error = 'Unsupported user-administration operation.' }
                    continue
                }
                if ($path -eq '/api/change-password' -and $method -eq 'POST') {
                    $body = Read-JsonBody $request
                    $currentPassword = [string]$body.currentPassword
                    $newPassword = [string]$body.newPassword
                    if (-not (Test-StrongPassword $newPassword)) { Write-JsonResponse $context 400 @{ error = 'Use 12–128 characters with uppercase, lowercase, a number, and a symbol.' }; continue }
                    if ($newPassword -eq $currentPassword) { Write-JsonResponse $context 400 @{ error = 'Choose a new password different from the current password.' }; continue }
                    $users = @(Read-UserStore)
                    $account = @($users | Where-Object { $_.id -eq $user.id } | Select-Object -First 1)
                    if ($account.Count -eq 0 -or (-not $user.mustChangePassword -and -not (Test-Password $currentPassword $account[0]))) { Write-JsonResponse $context 401 @{ error = 'Current password is incorrect.' }; continue }
                    $passwordHash = New-PasswordHash $newPassword
                    $account[0].salt = $passwordHash.salt
                    $account[0].passwordHash = $passwordHash.passwordHash
                    $account[0].iterations = $passwordHash.iterations
                    $account[0].mustChangePassword = $false
                    $account[0].updatedAt = (Get-Date).ToString('o')
                    Save-UserStore $users
                    Revoke-AccountSessions ([string]$user.id)
                    $newToken = [Guid]::NewGuid().ToString('N')
                    $user.mustChangePassword = $false
                    $sessions[$newToken] = @{ user = $user; expiresAt = (Get-Date).AddHours(8) }
                    Set-SessionCookie $context $newToken
                    $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
                    Add-AuditEvent $store $user.roleLabel 'Demo account password changed' $user.id 'security'
                    Save-Store $store
                    Write-JsonResponse $context 200 @{ user = $user; message = 'Password changed; your session was rotated.' }
                    continue
                }
                if ($path -eq '/api/work-items' -and $method -eq 'POST') {
                    $body = Read-JsonBody $request
                    $areaId = [string]$body.areaId
                    $action = [string]$body.action
                    $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
                    $area = @($store.workAreas | Where-Object { $_.id -eq $areaId } | Select-Object -First 1)
                    if ($area.Count -eq 0) { Write-JsonResponse $context 404 @{ error = 'Workflow area not found.' }; continue }
                    if (@($area[0].roles) -notcontains $user.role) { Write-JsonResponse $context 403 @{ error = 'This role cannot act on the selected workflow area.' }; continue }
                    $validActions = @('record', 'validate', 'submit', 'approve', 'schedule', 'award', 'appeal', 'resolve', 'deposit', 'pay', 'take-possession', 'vest', 'divest', 'swap', 'retain', 'release', 'report', 'simulate', 'close')
                    if ($validActions -notcontains $action) { Write-JsonResponse $context 400 @{ error = 'Choose a supported workflow action.' }; continue }
                    $attachment = Get-FieldValue $body 'attachment'
                    if ($null -ne $attachment -and $areaId -ne 'LAM-025') {
                        Write-JsonResponse $context 400 @{ error = 'File attachments are supported only in the documents and evidence work area.' }; continue
                    }
                    $uploadedName = ''
                    $uploadedExtension = ''
                    $uploadedContentType = ''
                    $uploadedBytes = $null
                    if ($null -ne $attachment) {
                        $uploadedName = [System.IO.Path]::GetFileName([string](Get-FieldValue $attachment 'fileName'))
                        $uploadedExtension = [System.IO.Path]::GetExtension($uploadedName).ToLowerInvariant()
                        $contentTypes = @{
                            '.pdf' = 'application/pdf'
                            '.png' = 'image/png'
                            '.jpg' = 'image/jpeg'
                            '.jpeg' = 'image/jpeg'
                            '.txt' = 'text/plain'
                        }
                        if ([string]::IsNullOrWhiteSpace($uploadedName) -or -not $contentTypes.ContainsKey($uploadedExtension)) {
                            Write-JsonResponse $context 400 @{ error = 'Upload a PDF, PNG, JPEG or UTF-8 text document.' }; continue
                        }
                        $uploadedContentType = $contentTypes[$uploadedExtension]
                        $providedContentType = [string](Get-FieldValue $attachment 'contentType')
                        if (-not [string]::IsNullOrWhiteSpace($providedContentType) -and $providedContentType -ne $uploadedContentType) {
                            Write-JsonResponse $context 400 @{ error = 'The document type does not match its file extension.' }; continue
                        }
                        $encodedBytes = [string](Get-FieldValue $attachment 'data')
                        if ([string]::IsNullOrWhiteSpace($encodedBytes) -or $encodedBytes.Length -gt [math]::Ceiling($maximumDocumentBytes / 3) * 4) {
                            Write-JsonResponse $context 413 @{ error = 'Document must be non-empty and no larger than 5 MiB.' }; continue
                        }
                        try { $uploadedBytes = [Convert]::FromBase64String($encodedBytes) } catch {
                            Write-JsonResponse $context 400 @{ error = 'Document data is not valid base64.' }; continue
                        }
                        if ($uploadedBytes.Length -eq 0 -or $uploadedBytes.Length -gt $maximumDocumentBytes) {
                            Write-JsonResponse $context 413 @{ error = 'Document must be non-empty and no larger than 5 MiB.' }; continue
                        }
                        $signatureValid = switch ($uploadedExtension) {
                            '.pdf' { $uploadedBytes.Length -ge 5 -and [System.Text.Encoding]::ASCII.GetString($uploadedBytes, 0, 5) -eq '%PDF-' }
                            '.png' { $uploadedBytes.Length -ge 8 -and $uploadedBytes[0] -eq 137 -and $uploadedBytes[1] -eq 80 -and $uploadedBytes[2] -eq 78 -and $uploadedBytes[3] -eq 71 -and $uploadedBytes[4] -eq 13 -and $uploadedBytes[5] -eq 10 -and $uploadedBytes[6] -eq 26 -and $uploadedBytes[7] -eq 10 }
                            { $_ -in '.jpg', '.jpeg' } { $uploadedBytes.Length -ge 3 -and $uploadedBytes[0] -eq 255 -and $uploadedBytes[1] -eq 216 -and $uploadedBytes[2] -eq 255 }
                            '.txt' {
                                try {
                                    $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
                                    $null = $strictUtf8.GetString($uploadedBytes)
                                    $true
                                } catch { $false }
                            }
                        }
                        if (-not $signatureValid) {
                            Write-JsonResponse $context 400 @{ error = 'File contents do not match the selected document type.' }; continue
                        }
                    }
                    $fields = [ordered]@{}
                    foreach ($fieldName in @($area[0].fields)) {
                        $value = Get-FieldValue $body.fields ([string]$fieldName)
                        if ($null -ne $value) { $fields[[string]$fieldName] = [string]$value }
                    }
                    $lot = [string]$fields['lot']
                    $reference = [string]$fields['reference']
                    if ($null -ne $attachment) {
                        $claimantReference = [string]$fields['claimantReference']
                        $linkedClaimant = @($store.claimants | Where-Object { $_.id -eq $claimantReference } | Select-Object -First 1)
                        if ($linkedClaimant.Count -eq 0) {
                            Write-JsonResponse $context 404 @{ error = 'Uploaded evidence must reference a registered claimant.' }; continue
                        }
                        if ($linkedClaimant[0].lot -ne $lot) {
                            Write-JsonResponse $context 409 @{ error = 'The claimant and document must reference the same lot.' }; continue
                        }
                        $fields['claimantName'] = [string]$linkedClaimant[0].name
                    }
                    if ($areaId -ne 'LAM-004' -and -not [string]::IsNullOrWhiteSpace($lot) -and @($store.lots | Where-Object { $_.id -eq $lot }).Count -eq 0) {
                        Write-JsonResponse $context 404 @{ error = 'The lot reference is not present in this project.' }; continue
                    }
                    if ($action -eq 'approve' -and $areaId -eq 'LAM-003') {
                        if ($user.role -eq 'line-ministry') {
                            if ($fields['authorityOne'] -ne 'Approved') {
                                Write-JsonResponse $context 409 @{ error = 'The Line Ministry authority decision must be approved before routing.' }; continue
                            }
                            if ($fields['authorityTwo'] -ne 'Pending') {
                                Write-JsonResponse $context 403 @{ error = 'Line Ministry cannot record the Lands Division authority decision.' }; continue
                            }
                            if (($store.project.westernProvince -or $fields['dsDivision'] -eq 'Western Province') -and $fields['dsConsent'] -eq 'Granted') {
                                Write-JsonResponse $context 403 @{ error = 'Only Lands Division may record the received Divisional Secretary consent.' }; continue
                            }
                        } else {
                            $priorAuthority = @($store.workItems | Where-Object {
                                $_.areaId -eq 'LAM-003' -and $_.status -eq 'Pending Lands Division approval' -and
                                $_.actorRole -eq 'line-ministry' -and $_.fields.authorityOne -eq 'Approved'
                            } | Select-Object -First 1)
                            if ($priorAuthority.Count -eq 0) {
                                Write-JsonResponse $context 409 @{ error = 'A recorded Line Ministry approval is required before the distinct Lands Division decision.' }; continue
                            }
                            $applicationDsDivision = [string]$priorAuthority[0].fields.dsDivision
                            if (-not [string]::IsNullOrWhiteSpace($applicationDsDivision)) {
                                if (-not [string]::IsNullOrWhiteSpace([string]$fields['dsDivision']) -and $fields['dsDivision'] -ne $applicationDsDivision) {
                                    Write-JsonResponse $context 409 @{ error = 'The Lands Division decision must use the DS division recorded on the Section 2 application.' }; continue
                                }
                                $fields['dsDivision'] = $applicationDsDivision
                            }
                            if ($fields['authorityTwo'] -ne 'Approved') {
                                Write-JsonResponse $context 409 @{ error = 'The Lands Division authority decision must be approved before routing.' }; continue
                            }
                            $fields['authorityOne'] = 'Approved'
                        }
                        if (($store.project.westernProvince -or $fields['dsDivision'] -eq 'Western Province') -and $fields['dsConsent'] -ne 'Granted') {
                            if ($user.role -eq 'lands-division') {
                                Write-JsonResponse $context 409 @{ error = 'Western Province Divisional Secretary consent is required before approval.' }; continue
                            }
                        }
                    }
                    if ($action -eq 'approve' -and $areaId -eq 'LAM-006') {
                        $selectedRoute = [string]$fields['route']
                        if (@('normal', 'expedited') -notcontains $selectedRoute) {
                            Write-JsonResponse $context 400 @{ error = 'Choose either the normal or expedited acquisition route.' }; continue
                        }
                        if ($selectedRoute -ne $store.project.route) {
                            $urgentStage = @($store.stages | Where-Object { $_.id -eq 's38a' } | Select-Object -First 1)
                            $vestingStage = @($store.stages | Where-Object { $_.id -eq 's38' } | Select-Object -First 1)
                            $expeditedPossession = @($store.possessionRecords | Where-Object { $_.route -eq 'expedited' })
                            $normalPossession = @($store.possessionRecords | Where-Object { $_.route -eq 'normal' })
                            if ($selectedRoute -eq 'normal' -and (($urgentStage.Count -gt 0 -and $urgentStage[0].status -in @('in_progress', 'complete')) -or $expeditedPossession.Count -gt 0)) {
                                Write-JsonResponse $context 409 @{ error = 'The route cannot change after Section 38A authority or expedited possession has started.' }; continue
                            }
                            if ($selectedRoute -eq 'expedited' -and (($vestingStage.Count -gt 0 -and $vestingStage[0].status -in @('in_progress', 'complete')) -or $normalPossession.Count -gt 0)) {
                                Write-JsonResponse $context 409 @{ error = 'The route cannot change after normal-route vesting or possession has started.' }; continue
                            }
                        }
                    }
                    if ($action -eq 'validate' -and $areaId -eq 'LAM-002') {
                        if ($fields['slramsId'] -ne $store.project.slramsId -or $fields['roadCode'] -ne $store.project.roadCode -or $fields['dsDivision'] -ne $store.project.dsDivision -or [string]::IsNullOrWhiteSpace([string]$fields['chainageStart']) -or [string]::IsNullOrWhiteSpace([string]$fields['chainageEnd'])) {
                            Write-JsonResponse $context 409 @{ error = 'SLRAMS validation failed. Confirm the project, road code, chainage and DS division against the seeded register.' }; continue
                        }
                    }
                    if ($action -eq 'schedule' -and $areaId -eq 'LAM-010') {
                        $noticeDate = [datetime]::MinValue
                        $hearingDate = [datetime]::MinValue
                        $noticeOk = [datetime]::TryParse([string]$fields['noticeDate'], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$noticeDate)
                        $hearingOk = [datetime]::TryParse([string]$fields['hearingDate'], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$hearingDate)
                        if (-not $noticeOk -or -not $hearingOk -or ($hearingDate.Date - $noticeDate.Date).Days -lt [int]$store.policy.minimumInquiryNoticeDays) {
                            Write-JsonResponse $context 409 @{ error = "Inquiry scheduling requires at least $($store.policy.minimumInquiryNoticeDays) days between notice and hearing in this demo policy." }; continue
                        }
                    }
                    if ($areaId -eq 'LAM-009' -and $fields['lateClaim'] -eq 'Yes' -and [string]::IsNullOrWhiteSpace([string]$fields['lateClaimReason'])) {
                        Write-JsonResponse $context 400 @{ error = 'A reason is required when registering a late claim.' }; continue
                    }
                    if ($action -eq 'award' -and $areaId -eq 'LAM-014' -and -not (Test-WorkItemExists $store 'LAM-013' 'approve' $lot)) {
                        Write-JsonResponse $context 409 @{ error = 'An approved valuation report for this lot is required before an award can be recorded.' }; continue
                    }
                    if ($action -eq 'resolve' -and $areaId -eq 'LAM-015') {
                        $recordId = [string]$fields['recordId']
                        $appeal = @($store.workItems | Where-Object { $_.id -eq $recordId -and $_.areaId -eq 'LAM-015' -and $_.action -eq 'appeal' -and $_.status -eq 'Open' } | Select-Object -First 1)
                        if ($appeal.Count -eq 0) { Write-JsonResponse $context 404 @{ error = 'Open appeal record not found.' }; continue }
                        $appeal[0].status = 'Resolved'
                        $appeal[0] | Add-Member -NotePropertyName resolvedAt -NotePropertyValue (Get-Date).ToString('o') -Force
                    }
                    $openAppeals = @($store.workItems | Where-Object { $_.areaId -eq 'LAM-015' -and $_.action -eq 'appeal' -and $_.status -eq 'Open' })
                    if ($action -eq 'close' -and $areaId -eq 'LAM-015' -and $openAppeals.Count -gt 0) {
                        Write-JsonResponse $context 409 @{ error = 'Open appeals must be resolved before the appeal process can be finalized.' }; continue
                    }
                    if ($action -eq 'deposit' -and $areaId -eq 'LAM-016') {
                        $depositAmount = [decimal]0
                        $amountValid = [decimal]::TryParse([string]$fields['amount'], [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$depositAmount)
                        if ([string]::IsNullOrWhiteSpace([string]$fields['caseReference']) -or -not $amountValid -or $depositAmount -le 0) {
                            Write-JsonResponse $context 400 @{ error = 'A court case reference and positive deposit amount are required.' }; continue
                        }
                    }
                    $paymentAmount = [decimal]0
                    if ($areaId -eq 'LAM-017' -and $action -in @('record', 'pay')) {
                        if (-not [decimal]::TryParse([string]$fields['amount'], [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$paymentAmount) -or $paymentAmount -le 0) {
                            Write-JsonResponse $context 400 @{ error = 'A positive compensation amount is required.' }; continue
                        }
                        if (-not (Test-WorkItemExists $store 'LAM-014' 'award' $lot)) {
                            Write-JsonResponse $context 409 @{ error = 'An awarded lot is required before a voucher or payment can be recorded.' }; continue
                        }
                        $paymentAward = @($store.awardRecords | Where-Object { $_.lot -eq $lot -and $_.status -eq 'Awarded' } | Select-Object -First 1)
                        if ($paymentAward.Count -eq 0 -or [string]::IsNullOrWhiteSpace([string]$fields['claimantName']) -or $fields['claimantName'] -ne $paymentAward[0].claimant) {
                            Write-JsonResponse $context 409 @{ error = 'The payment claimant must match the awarded claimant for this lot.' }; continue
                        }
                    }
                    if ($action -eq 'pay' -and $areaId -eq 'LAM-017' -and ($fields['acceptance'] -ne 'Accepted' -or [string]::IsNullOrWhiteSpace([string]$fields['voucherReference']))) {
                        Write-JsonResponse $context 409 @{ error = 'Claimant acceptance and a voucher reference are required before payment.' }; continue
                    }
                    if ($action -eq 'take-possession' -and $areaId -eq 'LAM-018') {
                        if ([string]::IsNullOrWhiteSpace($lot) -or [string]::IsNullOrWhiteSpace([string]$fields['possessionDate'])) { Write-JsonResponse $context 400 @{ error = 'Lot and possession date are required.' }; continue }
                        if ($store.project.route -eq 'expedited') {
                            $urgentStage = @($store.stages | Where-Object { $_.id -eq 's38a' -and $_.status -eq 'complete' })
                            if ($urgentStage.Count -eq 0) { Write-JsonResponse $context 409 @{ error = 'Section 38A authority must be complete before early possession on the expedited route.' }; continue }
                        } else {
                            $paid = @($store.payments | Where-Object { $_.lot -eq $lot -and $_.status -eq 'Paid' })
                            $workItemPaid = Test-WorkItemExists $store 'LAM-017' 'pay' $lot
                            $deposited = Test-WorkItemExists $store 'LAM-016' 'deposit' $lot
                            if ($paid.Count -eq 0 -and -not $workItemPaid -and -not $deposited) { Write-JsonResponse $context 409 @{ error = 'Normal-route possession requires compensation payment or a recorded court deposit for this lot.' }; continue }
                        }
                        if ($store.project.route -eq 'expedited' -and -not [string]::IsNullOrWhiteSpace([string]$fields['compensationDueDate'])) {
                            $possessionDate = [datetime]::MinValue
                            $dueDate = [datetime]::MinValue
                            if ([datetime]::TryParse([string]$fields['possessionDate'], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$possessionDate) -and [datetime]::TryParse([string]$fields['compensationDueDate'], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$dueDate) -and $dueDate.Date -gt $possessionDate.Date) {
                                $days = ($dueDate.Date - $possessionDate.Date).Days
                                $principal = [decimal]0
                                $rate = [decimal]0
                                if (-not [decimal]::TryParse([string]$fields['principalAmount'], [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$principal) -or -not [decimal]::TryParse([string]$fields['interestRate'], [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$rate) -or $principal -lt 0 -or $rate -lt 0) {
                                    Write-JsonResponse $context 400 @{ error = 'Valid compensation principal and interest rate are required to calculate demo interest.' }; continue
                                }
                                $fields['interestDays'] = [string]$days
                                $fields['interestLkr'] = [string][Math]::Round(($principal * $rate / 100 * $days / 365), 2)
                            }
                        }
                    }
                    if ($action -eq 'vest' -and $areaId -eq 'LAM-020') {
                        $openAppeals = @($store.workItems | Where-Object { $_.areaId -eq 'LAM-015' -and $_.action -eq 'appeal' -and $_.status -eq 'Open' })
                        if ($openAppeals.Count -gt 0) { Write-JsonResponse $context 409 @{ error = 'Open appeals block vesting finality.' }; continue }
                        if (-not (Test-WorkItemExists $store 'LAM-018' 'take-possession' $lot)) { Write-JsonResponse $context 409 @{ error = 'A possession record is required before vesting can be completed.' }; continue }
                    }
                    if ($action -eq 'divest' -and $areaId -eq 'LAM-021' -and -not (Test-WorkItemExists $store 'LAM-020' 'vest' $lot)) {
                        Write-JsonResponse $context 409 @{ error = 'A vested lot is required before a Section 39A divesting record can be entered.' }; continue
                    }
                    if ($action -eq 'swap' -and $areaId -eq 'LAM-019' -and ([string]::IsNullOrWhiteSpace([string]$fields['sourceLot']) -or [string]::IsNullOrWhiteSpace([string]$fields['destinationLot']) -or $fields['sourceLot'] -eq $fields['destinationLot'])) {
                        Write-JsonResponse $context 400 @{ error = 'A resettlement swap needs distinct source and destination lot references.' }; continue
                    }
                    if ($action -eq 'swap' -and $areaId -eq 'LAM-019' -and (@($store.lots | Where-Object { $_.id -eq [string]$fields['sourceLot'] }).Count -eq 0 -or @($store.lots | Where-Object { $_.id -eq [string]$fields['destinationLot'] }).Count -eq 0)) {
                        Write-JsonResponse $context 404 @{ error = 'Both resettlement lot references must exist in this project.' }; continue
                    }
                    if ($action -eq 'release' -and $areaId -eq 'LAM-022' -and $fields['approval'] -ne 'Approved') {
                        Write-JsonResponse $context 409 @{ error = 'Records can be released only after an authorized approval is recorded.' }; continue
                    }
                    $lotArea = [decimal]0
                    if ($areaId -eq 'LAM-004') {
                        if ([string]::IsNullOrWhiteSpace($lot) -or [string]::IsNullOrWhiteSpace([string]$fields['plan']) -or [string]::IsNullOrWhiteSpace([string]$fields['owner'])) {
                            Write-JsonResponse $context 400 @{ error = 'Lot reference, survey plan and claimant / owner label are required.' }; continue
                        }
                        if (@($store.lots | Where-Object { $_.id -eq $lot }).Count -gt 0) { Write-JsonResponse $context 409 @{ error = 'That lot reference already exists in this project.' }; continue }
                        if (-not [decimal]::TryParse([string]$fields['area'], [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$lotArea) -or $lotArea -le 0) {
                            Write-JsonResponse $context 400 @{ error = 'Enter a positive lot area in hectares.' }; continue
                        }
                    }
                    if ($areaId -eq 'LAM-009' -and ([string]::IsNullOrWhiteSpace([string]$fields['claimantName']) -or [string]::IsNullOrWhiteSpace($lot) -or [string]::IsNullOrWhiteSpace([string]$fields['claimType']))) {
                        Write-JsonResponse $context 400 @{ error = 'Claimant name, lot and claim type are required.' }; continue
                    }
                    $valuationAmount = [decimal]0
                    if ($action -eq 'approve' -and $areaId -eq 'LAM-013') {
                        if (-not [decimal]::TryParse([string]$fields['valuationAmount'], [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$valuationAmount) -or $valuationAmount -le 0 -or [string]::IsNullOrWhiteSpace([string]$fields['reportReference'])) {
                            Write-JsonResponse $context 400 @{ error = 'An approved valuation requires a positive amount and report reference.' }; continue
                        }
                    }
                    $awardAmount = [decimal]0
                    if ($action -eq 'award' -and $areaId -eq 'LAM-014') {
                        if (-not [decimal]::TryParse([string]$fields['amount'], [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$awardAmount) -or $awardAmount -le 0 -or [string]::IsNullOrWhiteSpace([string]$fields['claimantName'])) {
                            Write-JsonResponse $context 400 @{ error = 'A positive award amount and claimant name are required.' }; continue
                        }
                    }
                    if ($action -eq 'approve' -and $areaId -eq 'LAM-006') { $store.project.route = [string]$fields['route'] }
                    $status = Get-WorkItemStatus $action
                    if ($action -eq 'approve' -and $areaId -eq 'LAM-003' -and $user.role -eq 'line-ministry') {
                        $status = 'Pending Lands Division approval'
                    }
                    $summary = [string]$fields['summary']
                    if ([string]::IsNullOrWhiteSpace($summary)) { $summary = [string]$fields['reference'] }
                    if ([string]::IsNullOrWhiteSpace($summary)) { $summary = "$action · $lot" }
                    $workItem = @{
                        id = 'WI-' + [Guid]::NewGuid().ToString('N').Substring(0, 10).ToUpperInvariant()
                        areaId = $areaId
                        areaTitle = $area[0].title
                        action = $action
                        status = $status
                        lot = $lot
                        reference = $reference
                        summary = $summary
                        fields = $fields
                        actor = $user.roleLabel
                        actorRole = $user.role
                        createdAt = (Get-Date).ToString('o')
                    }
                    $attachmentRecord = $null
                    if ($null -ne $attachment) {
                        $attachmentId = 'DOC-' + [Guid]::NewGuid().ToString('N').ToUpperInvariant()
                        $storedDocument = Join-Path $documentDirectory ($attachmentId + $uploadedExtension)
                        [System.IO.File]::WriteAllBytes($storedDocument, $uploadedBytes)
                        $attachmentRecord = @{
                            id = $attachmentId; claimantReference = [string]$fields['claimantReference']
                            claimant = [string]$fields['claimantName']; lot = $lot
                            language = [string]$fields['language']; documentType = [string]$fields['documentType']
                            documentReference = [string]$fields['documentReference']; deliveryDate = [string]$fields['deliveryDate']
                            fileName = $uploadedName; contentType = $uploadedContentType; sizeBytes = $uploadedBytes.Length
                            metadataOnly = $false; status = 'Uploaded locally'; actor = $user.roleLabel
                            createdAt = (Get-Date).ToString('o')
                        }
                        $workItem.attachmentId = $attachmentId
                    }
                    if ($fields.Contains('interestLkr')) {
                        $workItem.interestLkr = [decimal]$fields['interestLkr']
                        $workItem.interestDays = [int]$fields['interestDays']
                    }
                    switch ($areaId) {
                        'LAM-001' {
                            Add-StoreRecord $store 'acquisitionRequests' @{
                                id = $workItem.id; reference = $reference; summary = $summary; status = $status
                                dueDate = [string]$fields['dueDate']; actor = $user.roleLabel; createdAt = $workItem.createdAt
                            }
                        }
                        'LAM-004' {
                            $newLot = @{
                                id = $lot; plan = [string]$fields['plan']; owner = [string]$fields['owner']; area = $lotArea
                                landUse = [string]$fields['landUse']; status = 'Tracing started'; stage = 'Tracing'
                                risk = 'Medium'; coordinates = @(48, 48)
                            }
                            Add-StoreRecord $store 'lots' $newLot
                            $store.project.lotsTotal = [int]$store.project.lotsTotal + 1
                        }
                        'LAM-009' {
                            $claimStatus = if ($fields['lateClaim'] -eq 'Yes') { 'Late claim received' } else { 'Claim registered' }
                            $newClaim = @{
                                id = 'CLM-' + [Guid]::NewGuid().ToString('N').Substring(0, 8).ToUpperInvariant()
                                name = [string]$fields['claimantName']; lot = $lot; claim = [string]$fields['claimType']
                                status = $claimStatus; language = [string]$fields['language']; nominee = [string]$fields['nominee']
                                documents = if ([string]::IsNullOrWhiteSpace([string]$fields['evidence'])) { 0 } else { 1 }
                                updated = (Get-Date).ToString('yyyy-MM-dd'); demoIdentityAvailable = $false
                            }
                            Add-StoreRecord $store 'claimants' $newClaim
                        }
                        'LAM-011' {
                            $objection = @{
                                id = if ([string]::IsNullOrWhiteSpace($reference)) { 'OBJ-' + (Get-Date -Format 'yyyyMMdd') + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 4).ToUpperInvariant() } else { $reference }
                                lot = $lot; claimant = [string]$fields['claimantName']; type = [string]$fields['issueType']
                                filed = [string]$fields['filedDate']; hearing = [string]$fields['hearingDate']
                                status = if ([string]::IsNullOrWhiteSpace([string]$fields['hearingDate'])) { 'Inquiry record' } else { 'Hearing scheduled' }
                                owner = $user.roleLabel; evidence = [string]$fields['evidence']; outcome = [string]$fields['outcome']
                            }
                            Add-StoreRecord $store 'objections' $objection
                        }
                        'LAM-012' {
                            Add-StoreRecord $store 'legalCases' @{
                                id = if ([string]::IsNullOrWhiteSpace([string]$fields['caseNumber'])) { $workItem.id } else { [string]$fields['caseNumber'] }
                                lot = $lot; claimant = [string]$fields['claimantName']; noticeReference = [string]$fields['noticeReference']
                                matter = [string]$fields['matter']; nextDate = [string]$fields['nextDate']; status = $status
                                outcome = [string]$fields['outcome']; owner = $user.roleLabel
                            }
                        }
                        'LAM-013' {
                            $valuationStatus = if ($action -eq 'approve') { 'Approved' } else { $status }
                            Add-StoreRecord $store 'valuations' @{
                                id = if ([string]::IsNullOrWhiteSpace([string]$fields['valuationReference'])) { $workItem.id } else { [string]$fields['valuationReference'] }
                                lot = $lot; amount = [string]$fields['valuationAmount']; reportReference = [string]$fields['reportReference']
                                status = $valuationStatus; actor = $user.roleLabel; createdAt = $workItem.createdAt
                            }
                        }
                        'LAM-014' {
                            Add-StoreRecord $store 'awardRecords' @{
                                id = if ([string]::IsNullOrWhiteSpace([string]$fields['awardReference'])) { $workItem.id } else { [string]$fields['awardReference'] }
                                claimant = [string]$fields['claimantName']; lot = $lot; amount = $awardAmount
                                noticeDate = [string]$fields['noticeDate']; status = $status; actor = $user.roleLabel
                            }
                        }
                        'LAM-016' {
                            if ($action -eq 'deposit') {
                                Add-StoreRecord $store 'courtDeposits' @{
                                    id = $workItem.id; caseReference = [string]$fields['caseReference']; lot = $lot
                                    court = [string]$fields['court']; amount = $depositAmount; date = [string]$fields['depositDate']
                                    status = 'Deposited'; actor = $user.roleLabel
                                }
                            }
                        }
                        'LAM-017' {
                            if ($action -eq 'record' -or $action -eq 'pay') {
                                $paymentStatus = if ($action -eq 'pay') { 'Paid' } else { 'Draft' }
                                Add-StoreRecord $store 'payments' @{
                                    voucher = [string]$fields['voucherReference']; lot = $lot; claimant = [string]$fields['claimantName']
                                    amount = $paymentAmount; type = 'Compensation'; status = $paymentStatus; date = [string]$fields['paymentDate']
                                }
                            }
                        }
                        'LAM-018' {
                            if ($action -eq 'take-possession') {
                                Add-StoreRecord $store 'possessionRecords' @{
                                    id = $workItem.id; lot = $lot; date = [string]$fields['possessionDate']
                                    route = $store.project.route; status = 'Possession recorded'
                                    interestLkr = $workItem.interestLkr; interestDays = $workItem.interestDays; actor = $user.roleLabel
                                }
                            }
                        }
                        'LAM-019' {
                            Add-StoreRecord $store 'resettlements' @{
                                id = $workItem.id; lot = $lot; household = [string]$fields['household']
                                assignment = [string]$fields['assignment']; sourceLot = [string]$fields['sourceLot']
                                destinationLot = [string]$fields['destinationLot']; reason = [string]$fields['reason']; status = $status
                            }
                        }
                        'LAM-020' {
                            if ($action -eq 'vest') {
                                Add-StoreRecord $store 'vestingRecords' @{
                                    id = $workItem.id; lot = $lot; vestingReference = [string]$fields['vestingReference']
                                    gazetteReference = [string]$fields['gazetteReference']; assetReference = [string]$fields['assetReference']
                                    completionDate = [string]$fields['completionDate']; status = 'Vested'; actor = $user.roleLabel
                                }
                            }
                        }
                        'LAM-021' {
                            if ($action -eq 'divest') {
                                Add-StoreRecord $store 'divestitures' @{
                                    id = $workItem.id; lot = $lot; courtReference = [string]$fields['courtReference']
                                    reason = [string]$fields['divestingReason']; decisionDate = [string]$fields['decisionDate']; status = 'Recorded'
                                }
                            }
                        }
                        'LAM-025' {
                            if ($null -ne $attachmentRecord) {
                                Add-StoreRecord $store 'documentRecords' $attachmentRecord
                            } else {
                                Add-StoreRecord $store 'documentRecords' @{
                                    id = $workItem.id; claimantReference = [string]$fields['claimantReference']; claimant = [string]$fields['claimantName']
                                    lot = $lot; language = [string]$fields['language']; documentType = [string]$fields['documentType']
                                    documentReference = [string]$fields['documentReference']; deliveryDate = [string]$fields['deliveryDate']
                                    metadataOnly = $true; status = 'Registered'
                                }
                            }
                        }
                        'LAM-026' {
                            Add-StoreRecord $store 'notifications' @{
                                id = $workItem.id; title = [string]$fields['notificationType']; reference = $reference
                                dueDate = [string]$fields['dueDate']; recipientRole = [string]$fields['recipientRole']
                                status = 'Pending'; message = [string]$fields['message']
                            }
                        }
                        'LAM-027' {
                            Add-StoreRecord $store 'issueRecords' @{
                                id = $workItem.id; lot = $lot; issueType = [string]$fields['issueType']
                                priority = [string]$fields['priority']; owner = [string]$fields['owner']; summary = $summary; status = 'Open'
                            }
                        }
                    }
                    $lotState = $null
                    switch ($areaId) {
                        'LAM-005' { $lotState = @{ status = 'Investigation recorded'; stage = 'Section 3'; order = 30 } }
                        'LAM-006' { if ($action -eq 'approve') { $lotState = @{ status = 'Intention route approved'; stage = 'Section 4'; order = 40 } } }
                        'LAM-007' { $lotState = @{ status = 'Preliminary plan recorded'; stage = 'Section 5'; order = 50 } }
                        'LAM-008' { $lotState = @{ status = 'Publication recorded'; stage = 'Section 7'; order = 70 } }
                        'LAM-009' {
                            $claimStatus = if ($fields['lateClaim'] -eq 'Yes') { 'Late claim received' } else { 'Claim registered' }
                            $lotState = @{ status = $claimStatus; stage = 'Section 7'; order = 70 }
                        }
                        'LAM-010' { if ($action -eq 'schedule') { $lotState = @{ status = 'Inquiry scheduled'; stage = 'Section 9'; order = 90 } } }
                        'LAM-011' { $lotState = @{ status = 'Inquiry recorded'; stage = 'Section 9'; order = 90 } }
                        'LAM-012' { $lotState = @{ status = 'Legal notice recorded'; stage = 'Section 10'; order = 100 } }
                        'LAM-013' {
                            if ($action -eq 'approve') { $lotState = @{ status = 'Valuation approved'; stage = 'Section 17'; order = 170 } }
                            else { $lotState = @{ status = 'Valuation requested'; stage = 'Valuation'; order = 160 } }
                        }
                        'LAM-014' { if ($action -eq 'award') { $lotState = @{ status = 'Award approved'; stage = 'Section 17'; order = 170 } } }
                        'LAM-015' {
                            if ($action -eq 'appeal') { $lotState = @{ status = 'Appeal in progress'; stage = 'Section 40'; order = 400 } }
                            elseif ($action -eq 'resolve') { $lotState = @{ status = 'Appeal resolved'; stage = 'Section 40'; order = 400 } }
                            elseif ($action -eq 'close') { $lotState = @{ status = 'Appeal process closed'; stage = 'Section 40'; order = 400 } }
                        }
                        'LAM-016' { if ($action -eq 'deposit') { $lotState = @{ status = 'Court deposit recorded'; stage = 'Section 33'; order = 330 } } }
                        'LAM-017' {
                            if ($action -eq 'pay') { $lotState = @{ status = 'Compensation paid'; stage = 'Section 23'; order = 230 } }
                            elseif ($action -eq 'record') { $lotState = @{ status = 'Compensation prepared'; stage = 'Section 22'; order = 220 } }
                        }
                        'LAM-018' {
                            if ($action -eq 'take-possession' -and $store.project.route -eq 'expedited') {
                                $lotState = @{ status = 'Possession recorded'; stage = 'Section 38A'; order = 381 }
                            } elseif ($action -eq 'take-possession') {
                                $lotState = @{ status = 'Possession recorded'; stage = 'Possession'; order = 340 }
                            }
                        }
                        'LAM-019' { if ($action -eq 'swap' -or $action -eq 'record') { $lotState = @{ status = 'Resettlement recorded'; stage = 'Section 43'; order = 430 } } }
                        'LAM-020' { if ($action -eq 'vest') { $lotState = @{ status = 'Vested'; stage = 'Section 44'; order = 440 } } }
                        'LAM-021' { if ($action -eq 'divest') { $lotState = @{ status = 'Divested'; stage = 'Section 39A'; order = 450 } } }
                        'LAM-022' {
                            if ($action -eq 'retain') { $lotState = @{ status = 'Retained'; stage = 'Retention'; order = 460 } }
                            elseif ($action -eq 'release') { $lotState = @{ status = 'Released'; stage = 'Retention'; order = 460 } }
                        }
                    }
                    if ($null -ne $lotState) { Set-LotWorkflowState $store $lot $lotState.status $lotState.stage $lotState.order }
                    $store.workItems = @($workItem) + @($store.workItems)
                    if ($action -eq 'simulate' -or ($areaId -eq 'LAM-017' -and $action -eq 'pay')) {
                        $provider = [string]$fields['integration']
                        if ([string]::IsNullOrWhiteSpace($provider)) {
                            $provider = [string]$area[0].integration
                            if ($areaId -eq 'LAM-017') { $provider = 'AP finance' }
                        }
                        $providerEvent = Add-IntegrationEvent $store $user $provider $reference 'Local demo simulation only; no external system was contacted.'
                        $workItem.integrationEventId = $providerEvent.id
                    }
                    Add-AuditEvent $store $user.roleLabel "$($area[0].id) $action" $reference 'workflow'
                    if ($null -ne $attachmentRecord) { Add-AuditEvent $store $user.roleLabel "Document uploaded: $uploadedName" $attachmentRecord.id 'document' }
                    Save-Store $store
                    Write-JsonResponse $context 200 @{ data = (Get-RedactedStore $store); item = $workItem; message = "$($area[0].id) activity saved to the local demo register." }
                    continue
                }
                if ($path -match '^/api/workflow/([a-z0-9]+)/(complete|start)$' -and $method -eq 'POST') {
                    $stageId = $Matches[1]
                    $action = $Matches[2]
                    $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
                    $stage = @($store.stages | Where-Object { $_.id -eq $stageId } | Select-Object -First 1)
                    if ($stage.Count -eq 0 -or ($stage[0].branch -eq 'expedited' -and $store.project.route -ne 'expedited')) {
                        Write-JsonResponse $context 404 @{ error = 'Workflow stage not found for this acquisition route.' }; continue
                    }
                    if (@($stage[0].roles) -notcontains $user.role) { Write-JsonResponse $context 403 @{ error = 'This role cannot act on the selected statutory stage.' }; continue }
                    $next = Get-NextStage $store
                    if ($null -eq $next -or $next.id -ne $stageId) { Write-JsonResponse $context 409 @{ error = 'Earlier statutory stages must be completed first.' }; continue }
                    $body = Read-JsonBody $request
                    if ($action -eq 'start' -and $stage[0].status -eq 'pending') {
                        $stage[0].status = 'in_progress'
                        $actionText = 'started'
                    } elseif ($action -eq 'complete' -and $stage[0].status -eq 'in_progress') {
                        if ([string]::IsNullOrWhiteSpace([string]$body.note)) { Write-JsonResponse $context 400 @{ error = 'A completion note is required for the audit trail.' }; continue }
                        $stage[0].status = 'complete'
                        $stage[0].date = (Get-Date).ToString('yyyy-MM-dd')
                        $actionText = 'completed'
                    } else {
                        Write-JsonResponse $context 409 @{ error = 'Only the current stage can be started or completed.' }; continue
                    }
                    Add-AuditEvent $store $user.roleLabel "Section $($stageId.ToUpperInvariant()) $actionText" $store.project.id 'workflow'
                    if ($action -eq 'complete') {
                        $next = Get-NextStage $store
                        if ($null -ne $next -and $next.status -eq 'pending') { $next.status = 'in_progress' }
                    }
                    $store.project.phase = $stage[0].label
                    $store.project.updatedAt = (Get-Date).ToString('o')
                    Save-Store $store
                    Write-JsonResponse $context 200 @{ data = (Get-RedactedStore $store); message = "Stage $actionText and recorded in the audit trail." }
                    continue
                }
                Write-JsonResponse $context 404 @{ error = 'API endpoint not found' }
                continue
            }
            Serve-StaticFile $context $path
        } catch {
            Write-Host "Request failed: $($_.Exception.Message)"
            if (-not $context.Response.OutputStream.CanWrite) { continue }
            try { Write-JsonResponse $context 500 @{ error = 'The request could not be completed.' } } catch { }
        }
    }
} finally {
    $listener.Stop()
    $listener.Close()
}
