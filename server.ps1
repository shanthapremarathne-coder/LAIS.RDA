param(
    [int]$Port = 5080,
    [string]$DataDirectory = (Join-Path $PSScriptRoot '.data')
)

$ErrorActionPreference = 'Stop'
$dataFile = Join-Path $DataDirectory 'acquisitions.json'
$seedFile = Join-Path $PSScriptRoot 'data\demo-data.json'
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
    @{ id = 'accounts'; label = 'Accounts'; person = 'Sajith Wickrama'; initials = 'SW' },
    @{ id = 'public'; label = 'Public / Claimant'; person = 'Demo claimant'; initials = 'DC' }
)
$sessions = @{}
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
    return $sessions[$cookie.Value]
}

function Save-Store {
    param($Store)
    $json = ConvertTo-Json -InputObject $Store -Depth 20
    $temporary = "$dataFile.tmp"
    [System.IO.File]::WriteAllText($temporary, $json, [System.Text.Encoding]::UTF8)
    Move-Item -LiteralPath $temporary -Destination $dataFile -Force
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
if (-not (Test-Path -LiteralPath $dataFile)) {
    Copy-Item -LiteralPath $seedFile -Destination $dataFile
}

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
            if ($path -eq '/api/session' -and $method -eq 'GET') {
                if ($null -eq $user) { Write-JsonResponse $context 401 @{ error = 'Sign in required' } }
                else { Write-JsonResponse $context 200 @{ user = $user } }
                continue
            }
            if ($path -eq '/api/login' -and $method -eq 'POST') {
                $body = Read-JsonBody $request
                $role = @($roleDirectory | Where-Object { $_.id -eq [string]$body.role } | Select-Object -First 1)
                if ($role.Count -eq 0) { Write-JsonResponse $context 400 @{ error = 'Choose a supported demo role.' }; continue }
                $token = [Guid]::NewGuid().ToString('N')
                $identity = $role[0]
                $sessionUser = @{ id = $identity.id; role = $identity.id; roleLabel = $identity.label; name = $identity.person; initials = $identity.initials }
                $sessions[$token] = $sessionUser
                $context.Response.Headers.Add('Set-Cookie', "lais_session=$token; Path=/; HttpOnly; SameSite=Lax")
                Write-JsonResponse $context 200 @{ user = $sessionUser; mode = 'demo' }
                continue
            }
            if ($path -eq '/api/logout' -and $method -eq 'POST') {
                $cookie = $request.Cookies['lais_session']
                if ($null -ne $cookie) { $sessions.Remove($cookie.Value) }
                $context.Response.Headers.Add('Set-Cookie', 'lais_session=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0')
                Write-JsonResponse $context 200 @{ ok = $true }
                continue
            }
            if ($path -eq '/api/claimant-lookup' -and $method -eq 'POST') {
                $body = Read-JsonBody $request
                $nic = ([string]$body.nic).Trim().ToUpperInvariant()
                if ($nic -notmatch '^\d{9}[VX]$|^\d{12}$') { Write-JsonResponse $context 400 @{ error = 'Enter a valid NIC format.' }; continue }
                $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
                $claimant = @($store.claimants | Where-Object { $_.nic.ToUpperInvariant() -eq $nic } | Select-Object -First 1)
                if ($claimant.Count -eq 0) { Write-JsonResponse $context 404 @{ error = 'No demonstration claim was found. Confirm the NIC or contact the local acquisition office.' }; continue }
                Write-JsonResponse $context 200 @{
                    claimReference = $claimant[0].id
                    status = $claimant[0].status
                    lotReference = $claimant[0].lot
                    preferredLanguage = $claimant[0].language
                    lastUpdated = $claimant[0].updated
                    message = 'This demonstration lookup does not display identity documents, contact details, bank information or compensation amounts.'
                }
                continue
            }
            if ($path -like '/api/*') {
                if ($null -eq $user) { Write-JsonResponse $context 401 @{ error = 'Sign in required' }; continue }
                if ($user.role -eq 'public') { Write-JsonResponse $context 403 @{ error = 'Public claimant access is limited to the status lookup.' }; continue }
                if ($path -eq '/api/app-data' -and $method -eq 'GET') {
                    $store = Get-Content -LiteralPath $dataFile -Raw -Encoding UTF8 | ConvertFrom-Json
                    $store.claimants = @($store.claimants | Select-Object id, name, lot, claim, status, language, nominee, documents, updated)
                    Write-JsonResponse $context 200 @{ user = $user; roles = $roleDirectory; data = $store }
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
                    Write-JsonResponse $context 200 @{ data = $store; message = "Stage $actionText and recorded in the audit trail." }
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
